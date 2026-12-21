#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/orchestration/documents/node_outputs.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "plugins/team_directory/orchestration/participation/human_participation.h"
#include <QMap>
#include <QFile>
#include <QFileInfo>
#include <QUrl>
#include <QScopeGuard>

namespace exagent::teams {
namespace {
using Objects = QHash<QString, QJsonObject>;

QHash<QString, QString> names(const QJsonArray &rows) {
    QHash<QString, QString> result;
    for (const auto &entry : rows) {
        const auto row = entry.toObject();
        result.insert(row["id"].toString(), row["name"].toString());
    }
    return result;
}

// 轮次沿用逻辑任务、计划与验收的显式顺序，不按同名任务或发布时间推算。
Objects workflowSources(const QJsonObject &data, const QString &project) {
    Objects result;
    const auto add = [&](const QJsonArray &rounds, const QJsonValue &revision, const QString &name) {
        int round = 0;
        for (const auto &entry : rounds) {
            const auto id = entry.isString() ? entry.toString() : entry.toObject()["workflow"].toString();
            result.insert(id, {{"round", ++round}, {"revision", revision}, {"name", name}});
        }
    };
    QSet<QString> requirements;
    for (const auto &entry : data["requirements"].toArray()) {
        const auto requirement = entry.toObject();
        if (requirement["project"] == project) requirements.insert(requirement["id"].toString());
    }
    for (const auto &entry : data["requirementFlows"].toArray()) {
        const auto flow = entry.toObject();
        if (!requirements.contains(flow["requirement"].toString())) continue;
        add(flow["planning"].toArray(), flow["revision"], {});
        for (const auto &job : flow["jobs"].toArray())
            add(job.toObject()["attempts"].toArray(), flow["revision"], {});
        add(flow["acceptance"].toArray(), flow["revision"], {});
    }
    for (const auto &entry : data["projectTasks"].toArray()) {
        const auto record = entry.toObject();
        if (record["project"] == project)
            add(record["workflows"].toArray(), record["requirementVersion"], record["name"].toString());
    }
    return result;
}

QString contentDigest(const QJsonObject &task) {
    return QString::fromLatin1(QCryptographicHash::hash(task["result"].toString().toUtf8(),
                                                        QCryptographicHash::Sha256).toHex());
}

QVariantMap verifiedOutput(const QJsonObject &data, const QString &version, const QString &digest,
                           const QString &file, const QString &sha256) {
    const auto task = runtime_detail::find(data, "tasks", version);
    if (task.isEmpty() || contentDigest(task) != digest) return {};
    const auto manifest = orchestration::nodeOutputs(runtime_detail::rootPath(), version, digest);
    for (const auto &entry : manifest["items"].toArray()) {
        const auto item = entry.toObject();
        if (item["file"] != file || item["sha256"] != sha256) continue;
        const QFileInfo info(QUrl(item["url"].toString()).toLocalFile());
        QFile input(info.absoluteFilePath());
        QCryptographicHash hash(QCryptographicHash::Sha256);
        if (!info.isFile() || info.isSymLink() || info.size() > 16 * 1024 * 1024 ||
            !input.open(QIODevice::ReadOnly) || !hash.addData(&input) ||
            QString::fromLatin1(hash.result().toHex()) != sha256) return {};
        return {{"directory", info.canonicalPath()}, {"file", info.fileName()}};
    }
    return {};
}
} // namespace

QVariantMap TeamRuntime::employeeThreadAccess(const QString &session, const QString &artifact) {
    const QVariantMap denied{{"readable", false}};
    // 独立窗口跟随原任务与原会话授权，不能在切换会话后借用新员工的读取权限。
    if (!artifact.isEmpty()) {
        const auto task = runtime_detail::find(m_data, "tasks", artifact);
        const auto member = task["executionSnapshot"].toObject()["member"].toString();
        // 窗口已固定具体交付任务，轮询只核对该任务，不枚举所有需求的历史版本。
        const auto binding = runtime_detail::find(m_data, "bindings", task["binding"].toString());
        LocalAssignmentContext owner;
        QString error;
        if (member.isEmpty() || task["state"] != int(TeamTaskState::Complete) || task["result"].toString().isEmpty() ||
            binding["state"] != 1 || binding["project"] != task["project"] ||
            binding["workspace"] != task["workspace"] ||
            !context(binding["assignment"].toString(), binding["grant"].toString(),
                     task["workspace"].toString(), "artifact.read", &owner, &error) ||
            owner.projectId != task["project"].toString() || owner.execution.memberId != member)
            return denied;
    }
    const auto allowed = [&] {
        return QVariantMap{{"readable", true}, {"revision", m_directory.data().value("revision")}};
    };
    if (session.isEmpty()) return artifact.isEmpty() ? QVariantMap{} : allowed();
    const auto agent = m_host.chat.agent();
    auto extension = agent->sessionExtension(session, "micro-team");
    const bool personal = extension.isEmpty();
    if (personal) extension = agent->sessionExtension(session, "employee-chat");
    if (extension.isEmpty()) return artifact.isEmpty() ? QVariantMap{} : allowed();

    // 普通对话不受影响。专属线程分别核对会话读取权与原始任职，不能由消息索引推断权限。
    const auto id = extension.value("binding").toString();
    const auto binding = runtime_detail::find(m_data, "bindings", id);
    const auto identity = agent->networkSessionIdentity(session);
    const auto project = binding["project"].toString();
    const auto workspace = binding["workspace"].toString();
    if (id.isEmpty() || binding["state"] != 1 || identity.value("project").toString() != project ||
        identity.value("workspace").toString() != workspace) return denied;
    LocalAssignmentContext access;
    QString error;
    if (personal) {
        // 快速跳转也按员工工作台的原会话归属和任职有效性检查。
        if (m_host.chat.employeeConversation(id) != session || !validateBinding(binding, &access, &error) ||
            access.execution.memberId != extension.value("member").toString()) return denied;
    } else if (extension.contains("acceptance")) {
        // 独立验收会话只能由原任务反查，不能视为一般任职会话。
        const auto task = runtime_detail::find(m_data, "tasks", extension.value("acceptance").toString());
        if (task["acceptanceSession"] != session || task["binding"] != id ||
            task["project"] != project || task["workspace"] != workspace) return denied;
    } else if (binding["session"] != session) {
        return denied;
    }
    if (!context(binding["assignment"].toString(), binding["grant"].toString(), workspace,
                 "conversation.read", &access, &error) || access.projectId != project ||
        runtime_detail::identityDigest(access.execution) != binding["identityDigest"].toString())
        return denied;
    return allowed();
}

bool TeamRuntime::taskMessageAccessCurrent(int directoryRevision) {
    // 授权修改会递增目录版本。遇到工作区失效或读取失败，让调用方按原权限链重新解析。
    const auto *workspace = m_host.chat.projects()->catalog.workspace(m_host.chat.currentProjectId(),
                                                                      m_host.chat.currentWorkspaceId());
    if (!workspace || workspace->state != WorkspaceState::Active || !QFileInfo(workspace->path).isDir())
        return false;
    m_directory.reload();
    return m_directory.error().isEmpty() && m_directory.data().value("revision").toInt() == directoryRevision;
}

QVariantMap TeamRuntime::taskMessageIndex() {
    const auto session = m_host.chat.currentSessionId();
    // 沿用任务归属和会话授权；即使目录读取失败或提前返回，也收回已失效的指令。
    QSet<QString> readableRuns;
    QHash<QString, QString> summaries;
    const auto updateAccess = qScopeGuard([&] {
        m_host.chat.messages()->setTeamPresentation(session, readableRuns, summaries);
    });
    const auto project = m_host.chat.currentProjectId();
    if (session.isEmpty() || project.isEmpty() || m_host.chat.previewMode()) return {};

    // 同一任职下的消息共用一次权限核对。列表不加载文档、文件或整段对话快照。
    QHash<QString, QString> readers;
    QSet<QString> artifactBindings;
    const auto extension = m_host.chat.agent()->sessionExtension(session, "micro-team");
    const auto owner = runtime_detail::find(m_data, "tasks", extension.value("acceptance").toString());
    for (const auto &entry : m_data["bindings"].toArray()) {
        const auto binding = entry.toObject();
        const bool acceptance = owner["binding"] == binding["id"] && owner["acceptanceSession"] == session;
        if ((!acceptance && binding["session"] != session) || binding["project"] != project || binding["state"] != 1 ||
            binding["workspace"] != m_host.chat.currentWorkspaceId()) continue;
        const auto authorizedMember = [&](const QString &capability) {
            LocalAssignmentContext access;
            QString error;
            if (!context(binding["assignment"].toString(), binding["grant"].toString(),
                         binding["workspace"].toString(), capability, &access, &error) ||
                access.projectId != project) return QString{};
            return access.execution.memberId;
        };
        const auto member = authorizedMember("conversation.read");
        if (member.isEmpty()) continue;
        const auto id = binding["id"].toString();
        readers.insert(id, member);
        if (authorizedMember("artifact.read") == member) artifactBindings.insert(id);
    }
    if (readers.isEmpty()) return {};

    Objects tasks;
    for (const auto &entry : m_data["tasks"].toArray()) {
        const auto task = entry.toObject();
        const auto run = task["run"].toString();
        const auto member = task["executionSnapshot"].toObject()["member"].toString();
        if (task.contains("acceptanceSession") ? task["acceptanceSession"] != session : owner["acceptanceSession"] == session) continue;
        if (run.isEmpty() || task["project"] != project || member.isEmpty() ||
            task["workspace"] != m_host.chat.currentWorkspaceId() ||
            readers.value(task["binding"].toString()) != member) continue;
        // 异常重复归属不选择其中任何一条，避免把别人的成果贴到当前消息。
        tasks.insert(run, tasks.contains(run) ? QJsonObject{} : task);
    }
    if (tasks.isEmpty() || !m_directory.error().isEmpty()) return {};

    const auto directory = QJsonObject::fromVariantMap(m_directory.data());
    const auto members = names(directory["members"].toArray());
    const auto positions = names(directory["positions"].toArray());
    const auto sources = workflowSources(m_data, project);
    QVariantMap index;
    QSet<QString> published;
    const auto &messages = m_host.chat.messages()->messages();
    // 反向扫描，每个运行只在最后一条助手回复显示交付卡。没有助手回复才使用运行通知。
    for (auto it = messages.crbegin(); it != messages.crend(); ++it) {
        const bool notice = it->role == MessageRole::Notice;
        if ((!notice && it->role != MessageRole::Assistant) || !it->originSession.isEmpty() ||
            it->activity.value("serviceId") != "codex-agent") continue;
        const auto run = notice ? it->id : it->activity.value("runId").toString();
        const auto task = tasks.value(run);
        if (task.isEmpty()) continue;
        const auto snapshot = task["executionSnapshot"].toObject();
        const auto member = snapshot["member"].toString();
        if (!members.contains(member)) continue;
        QVariantMap row{{"employee", members.value(member)}, {"position", positions.value(snapshot["position"].toString())},
                        {"directoryRevision", directory["revision"].toInt()},
                        {"stage", task["plan"].toObject()["key"].toString()},
                        {"member", member}, {"session", session}, {"run", run}};
        // 运行通知独立保留授权摘要。执行中与失败回合也能查看指令，但不能借此读取成果。
        if (notice && !task["dispatch"].toString().isEmpty() &&
            it->activity.value("teamDispatch").toString() == task["dispatch"].toString()) {
            row.insert("dispatchTitle", task["title"].toString());
            index.insert(it->id, row);
            readableRuns.insert(run);
        }
        if (!artifactBindings.contains(task["binding"].toString()) || (notice && published.contains(run))) continue;
        if (!published.contains(run) && task["state"] == int(TeamTaskState::Complete) &&
            !task["result"].toString().isEmpty() && it->status == MessageStatus::Complete) {
            const auto source = sources.value(task["workflow"].toString());
            // 仅已授权任务的最终回复可以使用阶段协议。示例 JSON、普通聊天及解析失败均保留原文。
            const auto stage = row.value("stage").toString();
            if (!notice && (stage == "review" || stage == "validation" || stage == "acceptance")
                && (it->content.trimmed() == task["result"].toString().trimmed() ||
                    (task.contains("receiptDigest") && task["receiptDigest"] == QString::fromLatin1(
                        QCryptographicHash::hash(it->content.trimmed().toUtf8(), QCryptographicHash::Sha256).toHex())))) {
                QString error;
                const auto verdict = orchestration::requirementVerdict(task["result"].toString(), stage == "review", &error);
                if (!verdict.isEmpty()) {
                    const auto summary = verdict["summary"].toString();
                    summaries.insert(it->id, summary);
                    row.insert("summary", summary);
                    row.insert("decision", verdict["decision"].toInt());
                    if (stage == "review") row.insert("score", verdict["score"].toInt());
                }
            }
            row.insert("message", it->id);
            row.insert("task", task["id"].toString());
            row.insert("title", source["name"].toString());
            row.insert("label", task["title"].toString());
            row.insert("round", source["round"].toInt());
            row.insert("revision", source["revision"].toInt());
            row.insert("digest", contentDigest(task));
            published.insert(run);
        }
        if (!notice || row.contains("task")) index.insert(it->id, row);
    }
    return index;
}

QVariantMap TeamRuntime::verifiedDeliveryFile(const QString &batch, const QString &task,
                                               const QString &version, const QString &digest,
                                               const QString &file, const QString &sha256) {
    // 主会话没有员工消息标识。按原批次复核来源、版本授权和清单哈希，不接受外部路径。
    const auto source = workflowGraphTaskDetails(batch, task);
    const auto member = source.value("task").toMap().value("memberId").toString();
    if (member.isEmpty() || source.value("document").toMap().isEmpty() ||
        source.value("task").toMap().value("project").toString() != m_host.chat.currentProjectId())
        return {};
    const auto versions = employeeDocumentVersions(member, task);
    for (const auto &entry : versions) {
        if (entry.toMap().value("id").toString() == version &&
            employeeTaskDetails(member, version).value("document").toMap().value("digest").toString() == digest &&
            !digest.isEmpty())
            return verifiedOutput(m_data, version, digest, file, sha256);
    }
    return {};
}

QVariantMap TeamRuntime::verifiedTaskFile(const QString &message, const QString &version,
                                         const QString &digest, const QString &file, const QString &sha256) {
    // 点击时复核原消息与所选历史版本的授权。文件路径仅从该版本的落盘清单取得。
    const auto source = taskMessageIndex().value(message).toMap();
    if (!source.contains("task")) return {};
    const auto versions = employeeDocumentVersions(source["member"].toString(), source["task"].toString());
    bool allowed = false;
    for (const auto &entry : versions)
        if (entry.toMap()["id"].toString() == version) allowed = true;
    if (!allowed) return {};
    return verifiedOutput(m_data, version, digest, file, sha256);
}

// 历史版本的来源授权不能代替当前会话授权。引用时用收件任务的任职复核写入及跨工作区读取能力。
bool TeamRuntime::canQuoteDocument(const QString &target, const QString &version) {
    if (target.isEmpty() || version.isEmpty() || m_host.chat.previewMode() || !writable()) return false;
    const auto receiver = runtime_detail::find(m_data, "tasks", target);
    const auto source = runtime_detail::find(m_data, "tasks", version);
    const auto binding = runtime_detail::find(m_data, "bindings", receiver["binding"].toString());
    const auto project = m_host.chat.currentProjectId();
    const auto workspace = m_host.chat.currentWorkspaceId();
    const auto session = m_host.chat.currentSessionId();
    if (session.isEmpty() || binding["state"] != 1 || binding["project"] != project ||
        binding["workspace"] != workspace || receiver["project"] != project ||
        receiver["workspace"] != workspace || source["project"] != project) return false;
    if (runtime_detail::executionSession(receiver,binding) != session) {
        const auto request = participationContext(session);
        if (request["kind"].toInt() != 2 || request["task"].toString() != target) return false;
    }
    const auto member = receiver["executionSnapshot"].toObject()["member"].toString();
    const auto allows = [&](const QString &scope, const QString &capability) {
        LocalAssignmentContext access;
        QString error;
        return context(binding["assignment"].toString(), binding["grant"].toString(), scope,
                       capability, &access, &error) && access.projectId == project && access.execution.memberId == member;
    };
    return !member.isEmpty() && allows(workspace, "conversation.read") && allows(workspace, "conversation.send")
        && allows(workspace, "artifact.read") && allows(source["workspace"].toString(), "artifact.read");
}

// 报告版本按验收轮次排序。仅保留同一流程、同一任职员工且原始请求仍可读取的版本。
// 不为查看历史创建参与会话，也不改变当前审批请求和交付文件清单。
QVariantList TeamRuntime::acceptanceReportVersions(const QString &request) {
    if (request.isEmpty() || m_host.chat.previewMode()) return {};
    const auto current = participationContext(m_host.chat.currentSessionId());
    const auto member = current["reportMember"].toString();
    if (current["id"] != request || current["kind"].toInt() != 2 || member.isEmpty()) return {};
    QMap<int, QVariantMap> rounds;
    for (const auto &value : m_data.value("participations").toArray()) {
        const auto candidate = value.toObject();
        if (candidate["kind"] != 2 || candidate["flow"].toString() != current["flow"].toString()
            || candidate["revision"].toInt() != current["revision"].toInt()) continue;
        const auto task = runtime_detail::find(m_data, "tasks", candidate["task"].toString());
        if (task["state"] != int(TeamTaskState::Complete) || task["project"].toString() != m_host.chat.currentProjectId()
            || candidate["source"] != orchestration::participationSourceDigest(task)) continue;
        const auto checked = candidate["id"] == request ? current : participationDetails(candidate);
        const int round = checked["round"].toInt();
        if (round < 1 || checked["reportMember"] != member || rounds.contains(round)) continue;
        rounds.insert(round, {{"id", checked["task"]}, {"revision", round}, {"digest", checked["reportDigest"]}});
    }
    if (rounds.value(current["round"].toInt())["id"] != current["task"]) return {};
    QVariantList versions;
    for (const auto &row : rounds) versions.append(row);
    return versions;
}

// 只在打开文件索引时读取本轮清单，不在每次输入和消息重排时扫描磁盘。
QVariantList TeamRuntime::acceptanceFiles(const QString &request) {
    if (request.isEmpty() || m_host.chat.previewMode()) return {};
    const auto context = participationContext(m_host.chat.currentSessionId());
    if (context["kind"].toInt() != 2 || context["id"].toString() != request) return {};
    QVariantList rows;
    for (const auto &value : context["deliveries"].toList()) {
        const auto delivery = value.toMap();
        for (const auto &source : delivery["documents"].toList()) {
            const auto document = source.toMap();
            const auto id = document["task"].toString();
            const auto digest = document["digest"].toString();
            const auto record = runtime_detail::find(m_data, "tasks", id);
            if (record.isEmpty() || contentDigest(record) != digest) continue;
            const auto manifest = orchestration::nodeOutputs(runtime_detail::rootPath(), id, digest);
            for (const auto &item : manifest["items"].toArray()) {
                const auto file = item.toObject();
                rows.append(QVariantMap{{"title", delivery["title"]}, {"task", id}, {"digest", digest},
                    {"stage", document["stage"]}, {"file", file["file"].toString()},
                    {"sha256", file["sha256"].toString()}});
            }
        }
    }
    return rows;
}

QVariantMap TeamRuntime::verifiedAcceptanceFile(const QString &request, const QVariantMap &entry) {
    // 不信任界面传回的路径和轮次；重新核对当前会话、来源授权、版本与文件指纹。
    if (request.isEmpty() || m_host.chat.previewMode()) return {};
    const auto context = participationContext(m_host.chat.currentSessionId());
    if (context["kind"].toInt() != 2 || context["id"].toString() != request) return {};
    for (const auto &delivery : context["deliveries"].toList()) {
        for (const auto &source : delivery.toMap()["documents"].toList()) {
            const auto document = source.toMap();
            if (entry["task"].toString() == document["task"].toString() &&
                entry["digest"].toString() == document["digest"].toString())
                return verifiedOutput(m_data, document["task"].toString(), document["digest"].toString(),
                                      entry["file"].toString(), entry["sha256"].toString());
        }
    }
    return {};
}
} // namespace exagent::teams
