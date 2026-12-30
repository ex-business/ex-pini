#include "runtime/workflow/team_ledger_budget.h"
#include "runtime/workflow/manager_capacity.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "parallel_record.h"
#include "plugins/team_directory/orchestration/delivery/delivery_evidence.h"
#include "runtime_repository.h"
#include "plugins/team_directory/orchestration/flow_recovery.h"
#include "plugins/team_directory/employees/employee_configuration_store.h"
#include "runtime/workflow/graph_execution.h"
#include "runtime/workflow/graph_history.h"
#include "runtime/workflow/plan_contract.h"
#include "plugins/team_directory/orchestration/requirements/project_task.h"
#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "plugins/team_directory/orchestration/participation/human_participation.h"
#include "runtime/workflow/replan_contract.h"
#include "plugins/team_directory/orchestration/workflow_control.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#ifdef Q_OS_UNIX
#include <sys/stat.h>
#endif
#include <QJsonArray>
#include <QJsonDocument>
#include <QLockFile>
#include <QMap>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QUuid>
#include <utility>
namespace exagent::teams {
namespace {
using ledger::MaxBytes;
using ledger::StagedBytes;
using ledger::withinLedgerBudget;
bool integer(const QJsonValue &v, int minimum, int maximum) {
    return v.isDouble() && v.toDouble() == v.toInt(-1) && v.toInt() >= minimum && v.toInt() <= maximum;
}
bool uuid(const QJsonValue &v) {
    return v.isString() && !QUuid(v.toString()).isNull() &&
           QUuid(v.toString()).toString(QUuid::WithoutBraces) == v.toString();
}
bool string(const QJsonValue &v, int max, bool empty = false) {
    return v.isString() && (empty || !v.toString().trimmed().isEmpty()) && v.toString().size() <= max &&
           !v.toString().contains(QChar::Null);
}
bool fields(const QJsonObject &r, const QStringList &names) {
    if (r.size() != names.size())
        return false;
    for (const auto &key : names)
        if (!r.contains(key))
            return false;
    return true;
}
QByteArray fileStamp(QFile &file,const QString &path,bool *ok) {
#ifdef Q_OS_UNIX
    struct stat opened{},current{};
    *ok=::fstat(file.handle(),&opened)==0 && ::lstat(QFile::encodeName(path).constData(),&current)==0 &&
        S_ISREG(opened.st_mode) && S_ISREG(current.st_mode) && opened.st_ino==current.st_ino && opened.st_dev==current.st_dev;
    if(!*ok)return {};
    const auto signature=[](const struct stat &entry) {
#if defined(Q_OS_DARWIN)
        const auto modified=entry.st_mtimespec,changed=entry.st_ctimespec;
#else
        const auto modified=entry.st_mtim,changed=entry.st_ctim;
#endif
        const qint64 values[]{qint64(entry.st_dev),qint64(entry.st_ino),qint64(entry.st_size),qint64(entry.st_mode),qint64(entry.st_uid),qint64(entry.st_gid),qint64(modified.tv_sec),qint64(modified.tv_nsec),qint64(changed.tv_sec),qint64(changed.tv_nsec)};
        return QByteArray(reinterpret_cast<const char*>(values),sizeof(values));
    };
    const auto stamp=signature(opened);
    *ok=stamp==signature(current);
    return *ok?stamp:QByteArray{};
#else
    Q_UNUSED(file);Q_UNUSED(path);*ok=true;return {};
#endif
}
bool valid(const QJsonObject &root) {
    const QSet<QString> allowed{"version","revision","bindings","tasks","messages","replanning","workflowControls","projectTasks","requirements","requirementFlows","graphRuns","participations","experienceLinks"};
    for(auto it=root.begin();it!=root.end();++it) if(!allowed.contains(it.key())) return false;
    if (root.size() < 5 || root.size() > 13 || (root["version"] != 1 && root["version"] != 2 && root["version"] != 3 && root["version"] != 4 && root["version"] != 5) || !root["revision"].isDouble() ||
        root["revision"].toDouble() != root["revision"].toInt(-1) || root["revision"].toInt() < 0)
        return false;
    // 新版读取旧账本；任务归属写入后显式升级格式，旧程序拒绝读取而非丢弃新字段。
    if (root.contains("projectTasks") && root["version"] != 2 && root["version"] != 3 && root["version"] != 4 && root["version"] != 5) return false;
    for (const auto &collection : {"bindings", "tasks", "messages"}) {
        if (!root[collection].isArray() ||
            (root[collection].toArray().size() > 2048 && (QLatin1StringView(collection) != "tasks" ||
             orchestration::activeRecordCount(root, "tasks", "workflow") > orchestration::ActiveTaskLimit)))
            return false;
        QSet<QString> ids;
        for (const auto &value : root[collection].toArray()) {
            if (!value.isObject())
                return false;
            const auto id = value.toObject()["id"].toString();
            if (QUuid(id).isNull() || ids.contains(id))
                return false;
            ids.insert(id);
        }
    }
    if (root.contains("experienceLinks")) {
        const auto links=root["experienceLinks"].toArray();
        if (!root["experienceLinks"].isArray() || links.size()>512) return false;
        QSet<QString> seen;
        for (const auto &item:links) {
            const auto link=item.toObject();
            if (link.size()!=8 || seen.contains(link["id"].toString()) ||
                !integer(link["state"],1,2) || !QDateTime::fromString(link["expiresAt"].toString(),Qt::ISODateWithMs).isValid() ||
                link["topic"].toString().trimmed().size()<3 || link["topic"].toString().size()>64 ||
                !QRegularExpression("^[0-9a-f]{64}$").match(link["digest"].toString()).hasMatch()) return false;
            for (auto key:{"id","source","review","target"}) if (QUuid(link[key].toString()).isNull()) return false;
            seen.insert(link["id"].toString());
        }
    }
    if (!orchestration::validParticipations(root)) return false;
    // 运行账本能触发真实执行，必须完整验证白名单、状态与引用，合法 JSON 不等于合法任务。
    QMap<QString, QJsonObject> bindings, tasks;
    static const QRegularExpression hash("^[0-9a-f]{64}$");
    for (const auto &v : root["bindings"].toArray()) {
        const auto r = v.toObject();
        if (!fields(r, {"id", "assignment", "grant", "project", "workspace", "session", "settingsDigest",
                        "identityDigest", "state"}) ||
            !uuid(r["id"]) || !uuid(r["assignment"]) || !uuid(r["grant"]) || !uuid(r["session"]) ||
            !string(r["project"], 128) || !string(r["workspace"], 128) ||
            !hash.match(r["identityDigest"].toString()).hasMatch() ||
            !hash.match(r["settingsDigest"].toString()).hasMatch() || !integer(r["state"], 0, 1))
            return false;
        bindings.insert(r["id"].toString(), r);
    }
    QSet<QString> sessions, acceptanceWorkflows;
    for (const auto &entry : std::as_const(bindings)) sessions.insert(entry["session"].toString());
    for (const auto &flow : root["requirementFlows"].toArray())
        for (const auto &round : flow.toObject()["acceptance"].toArray())
            acceptanceWorkflows.insert(round.toObject()["workflow"].toString());
    QSet<QString> dispatches;
    QMap<QString, QString> workflows;
    QMap<QString, QString> planGoals;
    // 只给确属流程员工节点的任务开放图恢复断点，普通依赖任务可能共享批次号。
    QHash<QString, QString> dispatchedInGraph;
    // 按冻结批次一次建立容量索引，普通团队任务沿用原上限。
    QHash<QString,int> capacities;
    QHash<QString, QJsonObject> frozenTasks;
    QHash<QString, QJsonArray> requiredPins, optionalPins;
    for (const auto &entry : root["graphRuns"].toArray()) {
        const auto graph = entry.toObject();
        capacities.insert(graph["id"].toString(),orchestration::taskCapacity(graph));
        const auto snapshots = graph["snapshots"].toObject();
        for (const auto &event : graph["history"].toArray()) {
            const auto row = event.toObject();
            if (row["state"] != 1) continue;
            const auto id = row["task"].toString();
            dispatchedInGraph.insert(id, graph["id"].toString());
            const auto snapshot = snapshots[row["node"].toString()].toObject();
            if (snapshot.contains("batch")) {
                const auto node = row["node"].toString();
                frozenTasks.insert(id, snapshot);
                requiredPins.insert(id,graph["scopeSkills"].toObject()[node].toArray());
                optionalPins.insert(id,graph["optionalSkills"].toObject()[node].toArray());
            }
        }
    }
    QMap<QString, int> workflowKinds;
    for (const auto &v : root["tasks"].toArray()) {
        const auto r = v.toObject();
        auto legacy=r;legacy.remove("executionSnapshot");
        if (r.contains("experienceRef")) {
            if (!hash.match(r["experienceRef"].toString()).hasMatch()) return false;
            legacy.remove("experienceRef");
        }
        if (r.contains("scheduling")) {
            const auto rank=r["scheduling"].toObject();
            if(rank.size()!=4 || r["startedAt"].toString().isEmpty() ||
               !integer(rank["round"],0,1000000) || !integer(rank["load"],0,1000000) ||
               !integer(rank["unlocks"],0,1000000) || rank["waitMs"].toInteger(-1)<0) return false;
            legacy.remove("scheduling");
        }
        if (r.contains("deliveryFiles")) {
            const auto files = r["deliveryFiles"].toObject();
            if (files.isEmpty() || files.size()>orchestration::graphFileLimit || r.contains("parallel") ||
                dispatchedInGraph.value(r["id"].toString()) != r["workflow"]) return false;
            for (auto it=files.begin(); it!=files.end(); ++it)
                if (it.key().size()>512 || !hash.match(it.value().toString()).hasMatch()) return false;
            legacy.remove("deliveryFiles");
        }
        if (r.contains("parallel")) {
            if (!validParallelRecord(r)) return false;
            legacy.remove("parallel");
        }
        if (r.contains("acceptanceSession")) {
            const auto session = r["acceptanceSession"].toString();
            if (!uuid(session) || sessions.contains(session) || !acceptanceWorkflows.contains(r["workflow"].toString()) ||
                r["plan"].toObject()["key"] != "acceptance") return false;
            sessions.insert(session);
            legacy.remove("acceptanceSession");
        }
        if (r.contains("receiptDigest")) {
            if (r["evidencePolicy"] != 1 || !hash.match(r["receiptDigest"].toString()).hasMatch()) return false;
            legacy.remove("receiptDigest");
        }
        if (r.contains("evidencePolicy")) {
            const auto key = r["plan"].toObject().value("key").toString();
            if (r["evidencePolicy"] != 1 || (key != "validation" && key != "acceptance")) return false;
            legacy.remove("evidencePolicy");
        }
        if(r.contains("checkpoints")) {
            const bool graphTask = !r.contains("plan") && !r["workflow"].toString().isEmpty() &&
                dispatchedInGraph.value(r["id"].toString()) == r["workflow"];
            if ((!r.contains("plan") && !r.contains("parallel") && !graphTask) ||
                !orchestration::validCheckpoints(r, dispatches, graphTask)) return false;
            legacy.remove("checkpoints");
        }
        if(r.contains("scopeSkills")){
            if(!r["scopeSkills"].isArray() || !skills::validPins(r["scopeSkills"].toArray()))return false;
            legacy.remove("scopeSkills");
        }
        if(r.contains("employeeConfiguration")) {
            const auto configuration=r["employeeConfiguration"].toObject();
            // 这里只校验历史快照的结构和归属，执行时必须以实时授权再次过滤。
            const memory::Access snapshot{r["executionSnapshot"].toObject()["member"].toString(),
                                          r["team"].toString(), r["project"].toString(), {}, true, false};
            if (!EmployeeConfigurationStore::valid(configuration)
                || EmployeeConfigurationStore::visible(configuration, snapshot) != configuration) return false;
            legacy.remove("employeeConfiguration");
        }
        if(r.contains("reviewFeedback")){if(r["kind"]!=2||r["state"]!=4||r["reviewDecision"]!=2||!string(r["reviewFeedback"],4096))return false;legacy.remove("reviewFeedback");}
        if(r.contains("plan")){
            const auto plan=r["plan"].toObject();
            static const QRegularExpression keyPattern("^[A-Za-z][A-Za-z0-9_-]{0,31}$");
            if(!fields(plan,{"version","goal","key"}) || plan["version"]!=1 || !string(plan["goal"],4096)
                || !plan["key"].isString() || !keyPattern.match(plan["key"].toString()).hasMatch())return false;
            const auto workflow=r["workflow"].toString();
            if(QUuid::createUuidV5(QUuid(workflow),plan["key"].toString().toUtf8()).toString(QUuid::WithoutBraces)!=r["id"]
                ||(planGoals.contains(workflow) && planGoals[workflow]!=plan["goal"].toString()))return false;
            planGoals[workflow]=plan["goal"].toString();
            legacy.remove("plan");
        }
        if(r.contains("purpose")){if(!integer(r["purpose"],int(orchestration::TaskPurpose::Work),int(orchestration::TaskPurpose::Planning)) || (r["purpose"]==int(orchestration::TaskPurpose::Planning) && r["kind"]!=1))return false;legacy.remove("purpose");}
        // 仅实际派发的流程任务可带冻结配置，拒绝从普通任务伪造或丢弃批次快照。
        const auto frozen = frozenTasks.value(r["id"].toString());
        if (!frozen.isEmpty()) {
            if (r["executionSnapshot"] != frozen) return false;
            // 派发可因预算跳过可选技能，但不得漏掉必需项或追加批次之外的引用。
            const auto required = requiredPins.value(r["id"].toString());
            const auto optional = optionalPins.value(r["id"].toString());
            const auto actual = r["scopeSkills"].toArray();
            for (const auto &pin : required) if (!actual.contains(pin)) return false;
            for (const auto &pin : actual) if (!required.contains(pin) && !optional.contains(pin)) return false;
        }
        if(r.contains("executionSnapshot")){
            auto s=r["executionSnapshot"].toObject();
            if (s.contains("batch")) {
                const auto batch = s.take("batch").toObject();
                if (frozen.isEmpty() || dispatchedInGraph.value(r["id"].toString()) != r["workflow"] ||
                    batch["binding"] != r["binding"] ||
                    batch["personal"].toArray() != r["employeeConfiguration"].toObject()["skills"].toArray())
                    return false;
            }
            if(!fields(s,{"member","team","position","grade","adapter","model","revision","skills"})
                ||!uuid(s["member"])||!uuid(s["team"])||!uuid(s["position"])||!uuid(s["grade"])
                ||!string(s["adapter"],128)||!string(s["model"],128)||!integer(s["revision"],1,1000000000)
                ||s["revision"]!=r["configurationRevision"]||s["team"]!=r["team"]||!s["skills"].isArray()||s["skills"].toArray().size()>128)return false;
            QSet<QString> skills;
            for(const auto &value:s["skills"].toArray()){
                const auto skill=value.toObject();
                if(!fields(skill,{"id","version","digest"})||!string(skill["id"],256)||!string(skill["version"],256)||!string(skill["digest"],256)||skills.contains(skill["id"].toString()))return false;
                skills.insert(skill["id"].toString());
            }
        }
        const auto workflowId=r["workflow"].toString();const int workflowKind=r.contains("plan")?1:0;
        if(workflowKinds.contains(workflowId) && workflowKinds[workflowId]!=workflowKind)return false;
        workflowKinds[workflowId]=workflowKind;
        const auto b = bindings.value(r["binding"].toString());
        if (!fields(legacy, {"id",
                        "workflow",
                        "dispatch",
                        "binding",
                        "assignment",
                        "team",
                        "project",
                        "workspace",
                        "title",
                        "prompt",
                        "dependencies",
                        "state",
                        "configurationRevision",
                        "createdAt",
                        "updatedAt",
                        "run",
                        "result",
                        "kind",
                        "reviewDecision",
                        "timeoutSeconds",
                        "startedAt"}) ||
            !uuid(r["id"]) || !uuid(r["workflow"]) || !uuid(r["dispatch"]) || !uuid(r["binding"]) ||
            !uuid(r["assignment"]) || !uuid(r["team"]) || !string(r["project"], 128) ||
            !string(r["workspace"], 128) || !string(r["title"], 120) || !string(r["prompt"], 8192) ||
            !string(r["result"], 65536, true) || !string(r["run"], 128, true) ||
            (!r["run"].toString().isEmpty() && !uuid(r["run"])) || !integer(r["state"], 0, 8) ||
            !integer(r["kind"], 1, 3) || !integer(r["reviewDecision"], 0, 2) ||
            !integer(r["configurationRevision"], 1, 1000000000) || !integer(r["timeoutSeconds"], 30, 86400) ||
            !string(r["startedAt"], 64, true) || !string(r["createdAt"], 64) || !string(r["updatedAt"], 64) ||
            !QDateTime::fromString(r["createdAt"].toString(), Qt::ISODateWithMs).isValid() ||
            !QDateTime::fromString(r["updatedAt"].toString(), Qt::ISODateWithMs).isValid() || b.isEmpty() ||
            r["assignment"] != b["assignment"] || r["project"] != b["project"] ||
            r["workspace"] != b["workspace"] || !r["dependencies"].isArray() ||
            r["dependencies"].toArray().size() > capacities.value(dispatchedInGraph.value(r["id"].toString()),64) || dispatches.contains(r["dispatch"].toString()))
            return false;
        if ((r["state"] == 3 || r["state"] == 4) && !uuid(r["run"]))
            return false;
        if ((r["state"] == 2 || r["state"] == 3 || r["state"] == 4) &&
            !QDateTime::fromString(r["startedAt"].toString(), Qt::ISODateWithMs).isValid())
            return false;
        QSet<QString> dependencies;
        bool reviewDependency = false;
        for (const auto &dep : r["dependencies"].toArray()) {
            const auto prior = tasks.value(dep.toString());
            if (!uuid(dep) || dependencies.contains(dep.toString()) || prior.isEmpty() ||
                prior["team"] != r["team"] || prior["project"] != r["project"] ||
                prior["workflow"] != r["workflow"])
                return false;
            dependencies.insert(dep.toString());
            if (r["kind"] == 2 && prior["assignment"] == r["assignment"])
                return false;
            if (prior["kind"] == 2)
                reviewDependency = true;
        }
        if ((r["kind"] == 2 && dependencies.isEmpty()) || (r["kind"] == 3 && !reviewDependency) ||
            (r["reviewDecision"] != 0 && (r["kind"] != 2 || r["state"] != 4)))
            return false;
        const auto scope = r["team"].toString() + ":" + r["project"].toString();
        const auto workflow = r["workflow"].toString();
        if (workflows.contains(workflow) && workflows[workflow] != scope)
            return false;
        workflows[workflow] = scope;
        tasks.insert(r["id"].toString(), r);
        dispatches.insert(r["dispatch"].toString());
    }
    for (const auto &v : root["messages"].toArray()) {
        const auto r = v.toObject();
        const auto a = bindings.value(r["sender"].toString()), b = bindings.value(r["recipient"].toString());
        if (!fields(r, {"id", "sender", "recipient", "team", "project", "text", "state", "createdAt"}) ||
            !uuid(r["id"]) || !uuid(r["sender"]) || !uuid(r["recipient"]) || !uuid(r["team"]) ||
            !string(r["project"], 128) || !string(r["text"], 8192) || !integer(r["state"], 0, 1) ||
            !string(r["createdAt"], 64) ||
            !QDateTime::fromString(r["createdAt"].toString(), Qt::ISODateWithMs).isValid() || a.isEmpty() ||
            b.isEmpty() || a["project"] != r["project"] || b["project"] != r["project"])
            return false;
    }
    return orchestration::validGraphRuns(root) && orchestration::validRequirementFlows(root) && orchestration::validRequirements(root) && orchestration::validReplanning(root) && orchestration::validWorkflowControls(root) && orchestration::validProjectTasks(root);
}
} // namespace
namespace {
// 历史项独立保存，主账本只保留原有顺序及引用。限制单份、总字节与文件数，避免不可信索引造成无界读取。
constexpr qint64 MaxArchiveBytes = 64 * 1024 * 1024;
constexpr int MaxArchives = 512;
QString archivePath(const QString &directory, const QString &digest) {
    return QDir(directory).filePath("history-" + digest + ".json");
}
QString historyDigest(const QByteArray &bytes) {
    return QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
}
bool openHistory(QFile &file, QByteArray &stamp) {
    const QFileInfo info(file.fileName());
    if (info.isSymLink() || !info.isFile() || !file.open(QIODevice::ReadOnly)) return false;
    bool stable = false;
    stamp = fileStamp(file, file.fileName(), &stable);
    return stable && file.size() > 0 && file.size() <= StagedBytes;
}
} // namespace

bool RuntimeRepository::unchanged() const {
    // 即使主账本没变，也不能让缓存掩盖历史文件丢失、权限撤销或原地改写。
    for (const auto &entry : std::as_const(m_archives)) {
        QFile file(archivePath(m_directory, entry.digest));
        QByteArray stamp;
        if (!openHistory(file, stamp) || stamp.isEmpty() || stamp != entry.stamp) return false;
    }
    return true;
}

bool RuntimeRepository::restore(QJsonObject &root) const {
    if (!root.value("tasks").isArray()) return false;
    auto runs = root.value("graphRuns").toArray();
    auto tasks = root.value("tasks").toArray();
    QHash<QString,Archive> restored;
    qint64 total = 0;
    static const QRegularExpression hash(QStringLiteral(R"(\A[a-f0-9]{64}\z)"));
    if (runs.size() > MaxArchives + orchestration::StoredGraphLimit) return false;
    for (qsizetype i = 0; i < runs.size(); ++i) {
        const auto ref = runs.at(i).toObject();
        if (!ref.contains("archive")) continue;
        const auto id = ref["id"].toString(), digest = ref["archive"].toString();
        if (ref.size() != 2 || QUuid(id).isNull() || !hash.match(digest).hasMatch() ||
            restored.contains(id) || restored.size() >= MaxArchives) return false;
        QFile file(archivePath(m_directory, digest));
        QByteArray stamp;
        if (!openHistory(file, stamp) || (total += file.size()) > MaxArchiveBytes) return false;
        auto entry = m_archives.value(id);
        if (stamp.isEmpty() || entry.stamp != stamp || entry.digest != digest) {
            const auto bytes = file.read(StagedBytes + 1);
            bool stable = false;
            if (file.error() != QFileDevice::NoError || bytes.size() > StagedBytes || fileStamp(file, file.fileName(), &stable) != stamp ||
                !stable || historyDigest(bytes) != digest) return false;
            const auto body = QJsonDocument::fromJson(bytes).object();
            if ((bytes.size()>MaxBytes && body["run"].toObject()["stagePolicy"]!=1) || body.size() != 2 || body["run"].toObject()["id"] != id || !body["tasks"].isArray()) return false;
            entry = Archive{digest, stamp, bytes.size(), body["run"].toObject(), body["tasks"].toArray()};
        }
        runs[i] = entry.run;
        restored.insert(id, entry);
    }
    // 归档饱和时可能有已经结束但尚未移出的历史，活动上限按还原后的真实状态校验。
    if (restored.isEmpty() && runs.size() > orchestration::StoredGraphLimit) return false;
    if (!restored.isEmpty()) {
        // 依赖要求先有上游，不能按批次拼接重排。逐位置核对，禁止漏项、混版及对归档注入新任务。
        QHash<QString,qsizetype> offsets;
        for (qsizetype i = 0; i < tasks.size(); ++i) {
            const auto ref = tasks.at(i).toObject();
            const auto id = ref["workflow"].toString();
            const auto entry = restored.constFind(id);
            if (entry == restored.cend()) continue;
            auto &offset = offsets[id];
            if (ref.size() != 2 || offset >= entry->tasks.size()) return false;
            const auto task = entry->tasks.at(offset++).toObject();
            if (task["workflow"] != id || task["id"] != ref["id"]) return false;
            tasks[i] = task;
        }
        root["graphRuns"] = runs;
        root["tasks"] = tasks;
        const auto closed = orchestration::closedGraphIds(root);
        for (auto it = restored.cbegin(); it != restored.cend(); ++it)
            if (!closed.contains(it.key()) || offsets.value(it.key()) != it->tasks.size()) return false;
    }
    if (!valid(root)) return false;
    m_archives = std::move(restored);
    return true;
}

bool RuntimeRepository::archive(QJsonObject &root, QString *error,bool adaptiveOnly) const {
    const auto closed = orchestration::closedGraphIds(root);
    if (closed.isEmpty()) return true;
    auto runs = root.value("graphRuns").toArray();
    auto tasks = root.value("tasks").toArray();
    QHash<QString,QJsonArray> grouped;
    for (qsizetype i = 0; i < tasks.size(); ++i) {
        const auto task = tasks.at(i).toObject();
        const auto id = task["workflow"].toString();
        if (!closed.contains(id)) continue;
        grouped[id].append(task);
    }
    auto fail = [error](const QString &message) {
        if (error) *error = message;
        return false;
    };
    // 先为已落盘的索引预留空间，不用新归档挤出旧记录。仅替换实际落盘成功的批次。
    qint64 total = 0;
    for (const auto &archive : std::as_const(m_archives)) total += archive.size;
    qsizetype available = MaxArchives - m_archives.size();
    QSet<QString> indexed;
    for (qsizetype i = 0; i < runs.size(); ++i) {
        const auto run = runs.at(i).toObject();
        const auto id = run["id"].toString();
        if (!closed.contains(id)) continue;
        // 低容量时主动分区只覆盖新版自主批次，保留旧批原记录与已归档索引。
        if (adaptiveOnly && !run.contains("phases") && !m_archives.contains(id)) continue;
        const auto rows = grouped.value(id);
        const auto stored = m_archives.constFind(id);
        QString digest;
        if (stored != m_archives.cend() && stored->run == run && stored->tasks == rows) {
            digest = stored->digest;
        } else {
            const auto bytes = QJsonDocument(QJsonObject{{"run",run},{"tasks",rows}}).toJson(QJsonDocument::Compact);
            // 收尾优先。归档空间不足时完整保留在主账本，不以归档失败为由丢掉终态或重派。
            const auto extra = bytes.size() - (stored == m_archives.cend() ? 0 : stored->size);
            if (bytes.size() > (run["stagePolicy"]==1?StagedBytes:MaxBytes) || total + extra > MaxArchiveBytes ||
                (available == 0 && stored == m_archives.cend())) continue;
            if (stored == m_archives.cend()) --available;
            total += extra;
            digest = historyDigest(bytes);
            // 先写不可变内容，最后原子替换主账本。中途退出仍可用旧账本，重试只认相同内容。
            const auto path = archivePath(m_directory, digest);
            const QFileInfo info(path);
            if (info.isSymLink()) return fail(QStringLiteral("流程归档不能使用符号链接。"));
            if (info.exists()) {
                QFile prior(path);
                QByteArray stamp;
                if (!openHistory(prior, stamp) || prior.read(StagedBytes + 1) != bytes || prior.error() != QFileDevice::NoError)
                    return fail(QStringLiteral("已有流程归档内容不一致，未覆盖原文件。"));
            } else {
                QSaveFile file(path);
                file.setDirectWriteFallback(false);
                if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) ||
                    file.write(bytes) != bytes.size() || !file.commit()) {
                    // 新增的主动归档写入失败时保留完整正文，已有历史索引仍严格核验。
                    if (adaptiveOnly && stored==m_archives.cend()) {
                        ++available;
                        total-=extra;
                        continue;
                    }
                    return fail(QStringLiteral("流程归档写入失败，未替换原账本。"));
                }
            }
        }
        indexed.insert(id);
        runs[i] = QJsonObject{{"id",id},{"archive",digest}};
    }
    for (qsizetype i = 0; i < tasks.size(); ++i) {
        const auto task = tasks.at(i).toObject();
        if (indexed.contains(task["workflow"].toString()))
            tasks[i] = QJsonObject{{"id",task["id"]},{"workflow",task["workflow"]}};
    }
    root["graphRuns"] = runs;
    root["tasks"] = tasks;
    return true;
}

RuntimeRepository::RuntimeRepository(QString directory) : m_directory(std::move(directory)) {}
QJsonObject RuntimeRepository::read(QString *error) const {
    if (error)
        error->clear();
    auto fail = [error](const QString &why) {
        if (error)
            *error = why;
        return QJsonObject{};
    };
    const auto writtenBytes = std::exchange(m_writtenBytes, QByteArray{});
    const auto writtenRoot = std::exchange(m_writtenRoot, QJsonObject{});
    if (!QDir::isAbsolutePath(m_directory) || QFileInfo(m_directory).isSymLink())
        return fail(QStringLiteral("团队运行存储目录无效。"));
    const auto path = QDir(m_directory).filePath("runtime.json");
    if (QFileInfo(path).isSymLink())
        return fail(QStringLiteral("运行账本不能使用符号链接。"));
    if (!QFileInfo::exists(path)) {
        m_archives.clear();
        m_cached = {};
        m_stamp.clear();
        return {{"version", 1},
                {"revision", 0},
                {"bindings", QJsonArray{}},
                {"tasks", QJsonArray{}},
                {"messages", QJsonArray{}}};
    }
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return fail(QStringLiteral("运行账本不可读取。"));
    bool stable=false;
    const auto stamp=fileStamp(file,path,&stable);
    if(!stable)return fail(QStringLiteral("运行账本文件已变化，请重新读取。"));
    // 每次仍打开文件并检查文件身份、纳秒修改/变更时间及权限；原子替换或同大小写入均失效。
    // Windows等没有此处可靠文件身份实现的平台保持完整读取，不按低精度时间猜测。
    if(!stamp.isEmpty() && stamp==m_stamp && !m_cached.isEmpty() && unchanged()) {
        const auto after=fileStamp(file,path,&stable);
        if(!stable || after!=stamp)return fail(QStringLiteral("运行账本读取期间已变化，请重新读取。"));
        return m_cached;
    }
    const auto bytes = file.read(StagedBytes + 1);
    // 本进程刚校验过的逻辑账本仅在实际落盘字节完全相同且所有归档仍可读、未变化时复用。
    if (!stamp.isEmpty() && !writtenRoot.isEmpty() && bytes == writtenBytes &&
        file.error() == QFileDevice::NoError && unchanged()) {
        if (fileStamp(file,path,&stable) != stamp || !stable)
            return fail(QStringLiteral("运行账本读取期间已变化，请重新读取。"));
        m_stamp = stamp;
        m_cached = writtenRoot;
        return m_cached;
    }
    QJsonParseError parse;
    const auto doc = QJsonDocument::fromJson(bytes, &parse);
    auto root = doc.object();
    if (!withinLedgerBudget(root,bytes.size()) || file.error() != QFileDevice::NoError ||
        parse.error != QJsonParseError::NoError || !doc.isObject())
        return fail(QStringLiteral("运行账本损坏，已暂停自动派发，保留原文件。"));
    // restore 会更新归档索引，身份复核失败时不能再以旧快照命中新索引。
    m_stamp.clear();
    m_cached = {};
    if (!restore(root)) return fail(QStringLiteral("运行账本或归档校验失败，已暂停自动派发，保留原文件。"));
    const auto after=fileStamp(file,path,&stable);
    if(!stable || after!=stamp)return fail(QStringLiteral("运行账本读取期间已变化，请重新读取。"));
    m_stamp=stamp;m_cached=root;
    return m_cached;
}
QString RuntimeRepository::historyCapacityIssue(qsizetype runCount) const {
    qint64 used = 0;
    for (const auto &entry : std::as_const(m_archives)) used += entry.size;
    if (runCount >= MaxArchives || used >= MaxArchiveBytes - MaxBytes)
        return QStringLiteral("历史归档容量不足，已保留在途批次的收尾空间，未启动新流程。");
    return {};
}

bool RuntimeRepository::update(const std::function<bool(QJsonObject &, QString *)> &change, QString *error) {
    if (error)
        error->clear();
    auto fail = [error](const QString &why) {
        if (error)
            *error = why;
        return false;
    };
    if (!QDir::isAbsolutePath(m_directory) || QFileInfo(m_directory).isSymLink() ||
        !QDir().mkpath(m_directory))
        return fail(QStringLiteral("无法准备运行账本目录。"));
    QLockFile lock(QDir(m_directory).filePath("runtime.lock"));
    if (!lock.tryLock(0))
        return fail(QStringLiteral("运行账本正在更新，请稍后重试。"));
    auto root = read(error);
    const auto count = root.value("graphRuns").toArray().size();
    if (root.isEmpty() || !change(root, error))
        return false;
    // 仅对新增流程做准入控制。提前为所有在途批次预留归档项和至少一个主账本的收尾空间。
    if (root.value("graphRuns").toArray().size() > count) {
        const auto issue = historyCapacityIssue(count);
        if (!issue.isEmpty()) return fail(issue);
    }
    if (root["revision"].toInt() >= 1000000000)
        return fail(QStringLiteral("运行账本修订已达上限。"));
    root["revision"] = root["revision"].toInt() + 1;
    if (!valid(root)) return fail(QStringLiteral("运行账本格式无效或超过活动记录容量。"));
    // 未接近容量的旧账本保持原格式。归档后每次只序列化活动记录和引用，历史详情仍可按原 ID 读取。
    // 新自主批次收尾即进入现有按摘要归档路径，活动或仍需核对的任务由 closedGraphIds 排除。
    bool completedProject=false;
    if (m_archives.isEmpty()) {
        for (const auto &value:root.value("graphRuns").toArray()) {
            const auto run=value.toObject();
            if (run.contains("phases") && run["state"]==int(orchestration::GraphRunState::Complete)) {
                completedProject=true;
                break;
            }
        }
    }
    const bool partition = !m_archives.isEmpty() || root.value("graphRuns").toArray().size() >= orchestration::ActiveGraphLimit ||
                           root.value("tasks").toArray().size() >= orchestration::ActiveTaskLimit || root.value("workflowControls").toArray().size() >= 256;
    const auto expanded = root;
    auto bytes = partition ? QByteArray{} : QJsonDocument(root).toJson(QJsonDocument::Compact);
    if (completedProject || partition || bytes.size() > MaxBytes * 7 / 8) {
        const bool adaptiveOnly=root.value("graphRuns").toArray().size()<orchestration::ActiveGraphLimit &&
            root.value("tasks").toArray().size()<orchestration::ActiveTaskLimit && root.value("workflowControls").toArray().size()<256 &&
            bytes.size()<=MaxBytes*7/8;
        if (!archive(root, error,adaptiveOnly)) return false;
        bytes = QJsonDocument(root).toJson(QJsonDocument::Compact);
        // 有历史索引时只衡量压缩后的活动账本，逼近上限再扩大归档范围。
        if (adaptiveOnly && bytes.size()>MaxBytes*7/8) {
            root=expanded;
            if (!archive(root,error,false)) return false;
            bytes=QJsonDocument(root).toJson(QJsonDocument::Compact);
        }
    }
    if (!withinLedgerBudget(root,bytes.size())) return fail(QStringLiteral("活动运行账本超过容量限制，已保留原账本及历史。"));
    QSaveFile file(QDir(m_directory).filePath("runtime.json"));
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) ||
        file.write(bytes) != bytes.size() || !file.commit())
        return fail(QStringLiteral("运行账本保存失败，禁止继续派发。"));
    // 新归档、替换或移除引用均须走完整还原校验，不能沿用上次的授权与文件描述。
    qsizetype matched = 0;
    for (const auto &value : root.value("graphRuns").toArray()) {
        const auto run = value.toObject();
        if (!run.contains("archive")) continue;
        const auto it = m_archives.constFind(run["id"].toString());
        if (it == m_archives.cend() || it->digest != run["archive"].toString()) return true;
        ++matched;
    }
    if (matched == m_archives.size()) {
        m_writtenBytes = bytes;
        m_writtenRoot = expanded;
    }
    return true;
}
} // namespace exagent::teams
