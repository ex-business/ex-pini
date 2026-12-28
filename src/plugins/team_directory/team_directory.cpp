#include "team_directory.h"
#include "plugins/team_directory/projects/project_access.h"
#include <QJsonArray>
#include <QSet>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::teams {
TeamDirectory::TeamDirectory(QObject *parent)
    : QObject(parent),
      m_repository(std::make_unique<LocalTeamRepository>(
          QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + "/micro-teams")) {
    reload();
}
QString TeamDirectory::createId() const {
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}
void TeamDirectory::reload() {
    QString error;
    auto data = m_repository->read(&error);
    if (error.isEmpty() && !validate(data, &error))
        data = {};
    // 每次仍核对最新授权，但相同快照不重复刷新所有团队选择器。
    if (data == m_data && error == m_error)
        return;
    m_data = data;
    m_error = error;
    emit changed();
}
bool TeamDirectory::validate(const QJsonObject &data, QString *error) const {
    const QMap<QString, QStringList> fields{
        {"teams", {"id", "name", "organizationId"}},
        {"positions", {"id", "name", "teamId", "responsibility", "skills"}},
        {"grades", {"id", "name", "positionId", "adapter", "model", "skills", "state"}},
        {"members", {"id", "name", "teamId", "positionId", "gradeId"}},
        {"bindings", {"id", "name", "teamId", "projectId", "workspaces", "capabilities", "state"}},
        {"grants", {"id", "name", "bindingId", "gradeId", "workspaces", "capabilities", "state"}},
        {"endpoints", {"id", "name", "instanceId", "capacity", "state"}},
        {"assignments", {"id", "name", "endpointId", "memberId", "state"}}};
    auto reject = [error](const QString &reason) {
        if (error)
            *error = reason;
        return false;
    };
    QMap<QString, QMap<QString, QJsonObject>> rows;
    for (auto it = fields.cbegin(); it != fields.cend(); ++it) {
        for (const auto &value : data[it.key()].toArray()) {
            const auto row = value.toObject();
            for (auto f = row.begin(); f != row.end(); ++f) {
                if (!it.value().contains(f.key()))
                    return reject(QStringLiteral("团队配置包含未定义字段：%1").arg(f.key()));
                if (f.key() == "capacity") {
                    if (!f.value().isDouble() || f.value().toDouble() != f.value().toInt(-1) ||
                        f.value().toInt() < 1 || f.value().toInt() > 16)
                        return reject(QStringLiteral("执行节点并发额度必须是1到16的整数。"));
                } else if (f.key() == "state") {
                    const int maximum = it.key() == "grades" || it.key() == "endpoints" ? 2 : 1;
                    if (!f.value().isDouble() || f.value().toDouble() != f.value().toInt(-1) ||
                        f.value().toInt(-1) < 0 || f.value().toInt() > maximum)
                        return reject(QStringLiteral("团队配置状态无效。"));
                } else if (f.key() == "skills") {
                    if (!f.value().isArray() || f.value().toArray().size() > 128)
                        return reject(QStringLiteral("技能集合无效。"));
                    QMap<QString, QString> seen;
                    for (const auto &skill : f.value().toArray()) {
                        const auto ref = skill.toObject();
                        if (ref.size() != 3 || ref["id"].toString().isEmpty() ||
                            ref["version"].toString().isEmpty() || ref["digest"].toString().isEmpty() ||
                            seen.contains(ref["id"].toString()))
                            return reject(QStringLiteral("技能引用需要唯一标识、版本与摘要。"));
                        for (const auto &key : {"id", "version", "digest"})
                            if (!ref[key].isString() || ref[key].toString().trimmed().isEmpty() ||
                                ref[key].toString().size() > 256 || ref[key].toString().contains(QChar::Null))
                                return reject(QStringLiteral("技能引用字段类型或长度无效。"));
                        seen.insert(ref["id"].toString(), ref["version"].toString());
                    }
                } else if (f.key() == "workspaces" || f.key() == "capabilities") {
                    if (!f.value().isArray() || f.value().toArray().size() > 256)
                        return reject(QStringLiteral("项目授权集合无效。"));
                    for (const auto &v : f.value().toArray())
                        if (!v.isString() || v.toString().isEmpty() || v.toString().size() > 128 ||
                            (f.key() == "capabilities" && !projectCapabilities().contains(v.toString())))
                            return reject(QStringLiteral("项目授权包含无效范围或能力。"));
                } else if (!f.value().isString() || f.value().toString().size() > 8192 ||
                           f.value().toString().contains(QChar::Null))
                    return reject(QStringLiteral("团队配置字段类型或长度无效。"));
            }
            if (QUuid(row["id"].toString()).isNull() || row["name"].toString().trimmed().isEmpty() ||
                row["name"].toString().size() > 120 || rows[it.key()].contains(row["id"].toString()))
                return reject(QStringLiteral("团队配置标识或名称无效。"));
            rows[it.key()].insert(row["id"].toString(), row);
        }
    }
    for (const auto &team : rows["teams"])
        if (team["organizationId"] != "local")
            return reject(QStringLiteral("本地团队组织空间无效。"));
    for (const auto &position : rows["positions"])
        if (!rows["teams"].contains(position["teamId"].toString()))
            return reject(QStringLiteral("职位所属团队不存在。"));
    for (const auto &grade : rows["grades"])
        if (!rows["positions"].contains(grade["positionId"].toString()) ||
            grade["adapter"].toString().isEmpty() || grade["model"].toString().isEmpty())
            return reject(QStringLiteral("职级需要有效职位和模型配置。"));
    for (const auto &member : rows["members"]) {
        const auto grade = rows["grades"].value(member["gradeId"].toString());
        const auto position = rows["positions"].value(member["positionId"].toString());
        if (grade.isEmpty() || position.isEmpty() || grade["positionId"] != position["id"] ||
            member["teamId"] != position["teamId"])
            return reject(QStringLiteral("成员任职归属不一致。"));
    }
    for (const auto &binding : rows["bindings"])
        if (!rows["teams"].contains(binding["teamId"].toString()) ||
            binding["projectId"].toString().isEmpty())
            return reject(QStringLiteral("团队项目绑定无效。"));
    for (const auto &grant : rows["grants"]) {
        const auto binding = rows["bindings"].value(grant["bindingId"].toString());
        const auto grade = rows["grades"].value(grant["gradeId"].toString());
        const auto position = rows["positions"].value(grade["positionId"].toString());
        if (binding.isEmpty() || grade.isEmpty() || position.isEmpty() ||
            binding["teamId"] != position["teamId"])
            return reject(QStringLiteral("职级项目授权归属不一致。"));
        for (const auto &v : grant["capabilities"].toArray())
            if (!binding["capabilities"].toArray().contains(v))
                return reject(QStringLiteral("职级能力超出团队项目绑定。"));
        for (const auto &v : grant["workspaces"].toArray())
            if (!binding["workspaces"].toArray().contains(v))
                return reject(QStringLiteral("职级工作区超出团队项目绑定。"));
    }
    QSet<QString> instanceIds, assignmentPairs;
    for (const auto &endpoint : rows["endpoints"]) {
        const auto instance = endpoint["instanceId"].toString();
        if (instance != "local" || !endpoint["capacity"].isDouble() || instanceIds.contains(instance))
            return reject(QStringLiteral("本地执行实例无效或已登记，不要重复创建节点。"));
        instanceIds.insert(instance);
    }
    for (const auto &assignment : rows["assignments"]) {
        const auto endpoint = assignment["endpointId"].toString(), member = assignment["memberId"].toString();
        if (!rows["endpoints"].contains(endpoint) || !rows["members"].contains(member))
            return reject(QStringLiteral("节点任职引用的执行节点或成员不存在。"));
        const auto pair = endpoint + ":" + member;
        if (assignmentPairs.contains(pair))
            return reject(QStringLiteral("此执行节点已经绑定该任职成员。"));
        assignmentPairs.insert(pair);
    }
    return true;
}
bool TeamDirectory::installProjectTeam(QJsonObject next,const QString &project,const QString &workspace,QString *error) {
    // 仅供宿主已确认的空项目方案使用，整组写入前再次检查目录修订和工作区归属。
    const auto revision=m_data["revision"].toInt(-1);
    if(!m_projects || !m_projects->writable() || !m_projects->available(project,workspace) ||
       revision<0 || revision>=1000000000 || next["revision"]!=revision) {
        *error=QStringLiteral("项目或团队目录已变化，请重新核对。");
        return false;
    }
    next["revision"]=revision+1;
    if(!validate(next,error) || !m_repository->save(next,revision,error))return false;
    m_data=next;
    emit changed();
    return true;
}
bool TeamDirectory::put(const QString &collection, const QVariantMap &record, int expectedRevision) {
    if(!m_projects || !m_projects->writable()){
        m_error=QStringLiteral("当前项目宿主只读，不能修改团队配置。");emit changed();return false;
    }
    const QStringList allowed{"teams",    "positions", "grades",    "members",
                              "bindings", "grants",    "endpoints", "assignments"};
    if (m_data.isEmpty() || expectedRevision < 0 || expectedRevision >= 1000000000 ||
        !allowed.contains(collection) || m_data["revision"].toInt(-1) != expectedRevision) {
        m_error = QStringLiteral("配置不可写或版本已变化，请重新加载。");
        emit changed();
        return false;
    }
    // 启用授权须查询权威目录；停用不依赖目录可用性，保证失效项目仍能撤权。
    if ((collection == "bindings" || collection == "grants") && record.value("state").toInt() == 1) {
        auto scope = QJsonObject::fromVariantMap(record);
        if (collection == "grants") {
            for (const auto &v : m_data["bindings"].toArray())
                if (v.toObject()["id"] == scope["bindingId"]) {
                    scope["projectId"] = v.toObject()["projectId"];
                    break;
                }
        }
        const auto project = scope["projectId"].toString();
        if (!m_projects || !m_projects->catalog.find(project)) {
            m_error = QStringLiteral("项目不存在或项目目录不可用。");
            emit changed();
            return false;
        }
        for (const auto &v : scope["workspaces"].toArray()) {
            const auto *workspace = m_projects->catalog.workspace(project, v.toString());
            if (!workspace || workspace->state != WorkspaceState::Active) {
                m_error = QStringLiteral("授权工作区不存在或不在活动状态。");
                emit changed();
                return false;
            }
        }
    }
    auto next = m_data;
    auto list = next[collection].toArray();
    auto row = QJsonObject::fromVariantMap(record);
    if (row["id"].toString().isEmpty())
        row["id"] = createId();
    bool replaced = false;
    for (qsizetype i = 0; i < list.size(); ++i)
        if (list[i].toObject()["id"] == row["id"]) {
            list[i] = row;
            replaced = true;
            break;
        }
    if (!replaced)
        list.append(row);
    next[collection] = list;
    next["revision"] = expectedRevision + 1;
    if (!validate(next, &m_error) || !m_repository->save(next, expectedRevision, &m_error)) {
        emit changed();
        return false;
    }
    m_data = next;
    emit changed();
    return true;
}
QVariantMap TeamDirectory::previewExecution(const QString &memberId) const {
    // 预览读取最新磁盘版本；结果仅解释配置，不作为实际操作的授权令牌。
    QString error;
    const auto data = m_repository->read(&error);
    if (!error.isEmpty() || !validate(data, &error))
        return {{"ok", false}, {"error", error}};
    return previewExecutionSnapshot(data, memberId);
}
QVariantMap TeamDirectory::previewExecutionSnapshot(const QJsonObject &data, const QString &memberId) const {
    QString error;
    auto find = [&data](const QString &collection, const QString &id) {
        for (const auto &v : data[collection].toArray())
            if (v.toObject()["id"] == id)
                return v.toObject();
        return QJsonObject{};
    };
    const auto m = find("members", memberId);
    const auto p = find("positions", m["positionId"].toString());
    const auto g = find("grades", m["gradeId"].toString());
    auto refs = [](const QJsonArray &rows) {
        QList<SkillReference> result;
        for (const auto &v : rows) {
            const auto row = v.toObject();
            result.append({row["id"].toString(), row["version"].toString(), row["digest"].toString()});
        }
        return result;
    };
    Member member{m["id"].toString(), m["teamId"].toString(), m["name"].toString(),
                  m["positionId"].toString(), m["gradeId"].toString()};
    Position position{p["id"].toString(), p["teamId"].toString(), p["name"].toString(),
                      p["responsibility"].toString(), refs(p["skills"].toArray())};
    GradeProfile grade;
    grade.id = g["id"].toString();
    grade.positionId = g["positionId"].toString();
    grade.title = g["name"].toString();
    grade.revision = data["revision"].toInt();
    grade.state = ProfileState(g["state"].toInt());
    grade.model = {g["adapter"].toString(), g["model"].toString(), {}};
    grade.additionalSkills = refs(g["skills"].toArray());
    ExecutionSnapshot snapshot;
    if (!resolveExecution(member, position, grade, {}, {}, &snapshot, &error))
        return {{"ok", false}, {"error", error}};
    QVariantList skills;
    for (const auto &skill : snapshot.skills)
        skills.append(QVariantMap{{"id", skill.id}, {"version", skill.version}, {"digest", skill.digest}});
    return {{"ok", true},
            {"member", member.name},
            {"position", position.title},
            {"grade", grade.title},
            {"adapter", snapshot.model.adapter},
            {"model", snapshot.model.modelId},
            {"skills", skills},
            {"revision", data["revision"].toInt()}};
}

} // namespace exagent::teams
