#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "delivery_cycle.h"
#include "delivery_evidence.h"
#include "plugins/team_directory/orchestration/participation/human_participation.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "plugins/team_directory/orchestration/workflow_control.h"
#include <QDateTime>
#include <QStandardPaths>
#include <QCryptographicHash>
#include <QFileInfo>

namespace exagent::teams {
using namespace runtime_detail;
using delivery::WaitReason;

namespace {
// 仅恢复旧引擎误将首次同节点补验当作写任务的等待。已补验、外部取证和人工输入不自动重放。
bool pendingReadOnlyCheck(const QJsonObject &root,const QJsonObject &run,const QJsonObject &token,
                          const QJsonObject &task,const QJsonObject &report) {
    if (!run.contains("localWeb") || token["wait"]!=int(WaitReason::Evidence) ||
        report["decision"]!=int(orchestration::VerificationDecision::Missing) ||
        report["reason"]!=int(WaitReason::Evidence) || report.contains("watch") || report.contains("collect") ||
        task["state"]!=4 || token["task"]!=task["id"] || token["state"]!=1 ||
        run["localWeb"].toObject()["workspace"]!=task["workspace"]) return false;
    const auto graph=run["graph"].toObject();
    const auto node=delivery::dispatchedNode(run,task);
    const auto events=run["history"].toArray();
    if (node.isEmpty() || node!=token["node"] || events.isEmpty() || events.last().toObject()["state"]!=1 ||
        events.last().toObject()["task"]!=task["id"] || !delivery::cycleCheck(graph,node)) return false;
    for (const auto &v:graph["edges"].toArray()) {
        const auto edge=v.toObject();
        if (edge["from"]!=node) continue;
        const auto route=delivery::advanceCheck(root,run,token,task,edge["to"].toString());
        return route.next==node && route.wait==WaitReason::None && route.error.isEmpty();
    }
    return false;
}

// 仅探测宿主预设工具能否被找到，禁止执行回执中的任意命令或探测任意路径。
QString restoredTool(const QJsonObject &report) {
    if (report["reason"] != int(WaitReason::Environment)) return {};
    const auto name = report["tool"].toString();
    static const QSet<QString> allowed{"node", "python3", "ruby", "git", "cmake", "ninja"};
    if (!allowed.contains(name) || QStandardPaths::findExecutable(name).isEmpty()) return {};
    return name;
}
QString toolDigest(const QString &name) {
    return QString::fromLatin1(QCryptographicHash::hash("tool:" + name.toUtf8(), QCryptographicHash::Sha256).toHex());
}
QString response(const QJsonObject &root, const QJsonObject &task) {
    for (auto v : root["participations"].toArray()) {
        const auto row = v.toObject();
        if (row["task"] != task["id"] || row["kind"] != 4 || row["state"] != 3 || row["id"] != task["id"] ||
            row["source"] != orchestration::participationSourceDigest(task))
            continue;
        const auto replies = row["replies"].toArray();
        if (replies.isEmpty())
            continue;
        const auto reply = replies.last().toObject();
        if (reply["state"] == 3 && reply["decision"] == 1)
            return reply["result"].toString().trimmed().left(240);
    }
    return {};
}
} // namespace

bool TeamRuntime::pendingDeliveryInput(const QString &id) const {
    if (id.isEmpty()) return false;
    const auto task = find(m_data, "tasks", id);
    const auto run = find(m_data, "graphRuns", task["workflow"].toString());
    if (run["state"] != 1 || orchestration::workflowControl(m_data, run["id"].toString()) != 0) return false;
    for (const auto &v : run["tokens"].toArray()) {
        const auto t = v.toObject();
        if (t["task"] == id && t["wait"] == int(WaitReason::Input)) return true;
    }
    return false;
}

// 新证据必须归属同一任职、需求修订及原始交付。只有旧版因缺证耗尽次数而失败的批次可显式恢复。
bool TeamRuntime::prepareRecheck(const QJsonObject &root, QJsonObject &run, const QString &id, const QString &path,
                                 QString *error) {
    const auto task = find(root, "tasks", id);
    const auto graph = run["graph"].toObject();
    const auto node = delivery::dispatchedNode(run, task);
    const auto report = delivery::receipt(task);
    const auto binding = find(root, "bindings", task["binding"].toString());
    const auto control = find(root, "workflowControls", run["id"].toString());
    const auto history = run["history"].toArray();
    if (history.isEmpty()) {
        *error = QStringLiteral("找不到原验收记录。");
        return false;
    }
    const auto event = history.last().toObject();
    const bool legacy = run["state"] == 5 && control["state"] == 2 && control["detail"] == run["detail"] &&
                        run["detail"] == QStringLiteral("交付复核两次仍未通过，请核对缺陷和证据，未进入审批。") &&
                        event["state"] == 5 && event["task"] == id && !path.isEmpty();
    // 仅在显式请求时复核旧版“全文不一致”失败。保留原始失败事件，不新增取证次数。
    const bool retryGapCheck = path.isEmpty() && run["state"] == 5 && control["state"] == 2 &&
        control["detail"] == run["detail"] && run["detail"] == QStringLiteral("补验遗漏原缺项，未进入审批。") &&
        event["state"] == 5 && event["task"] == id && event["node"] == node &&
        run.contains("localWeb") && report["reason"] == int(WaitReason::Evidence) &&
        !report.contains("watch") && !report.contains("collect");
    if ((!legacy && !retryGapCheck && (run["state"] != 1 || orchestration::workflowControl(root, run["id"].toString()) != 0)) ||
        task["state"] != 4 || node.isEmpty() || !delivery::cycleCheck(graph, node) ||
        report["decision"] != int(orchestration::VerificationDecision::Missing) ||
        report["missing"].toArray().isEmpty() || run["bindings"].toObject()[node] != task["binding"] ||
        run["snapshots"].toObject()[node] != task["executionSnapshot"] || run.contains("deliveryVerdict") ||
        run["history"].toArray().size() >= 508) {
        *error = QStringLiteral("当前批次没有可恢复的缺证报告。");
        return false;
    }
    if (graph.contains("requirementId")) {
        const auto req = find(root, "requirements", graph["requirementId"].toString());
        const auto versions = req["versions"].toArray();
        if (req["project"] != run["project"] || versions.isEmpty() ||
            graph["requirementVersion"] != versions.size() ||
            versions.last().toObject()["state"] == int(orchestration::RequirementState::Accepted)) {
            *error = delivery::versionIssue;
            return false;
        }
    }
    auto tokens = run["tokens"].toArray();
    for (qsizetype i = 0; i < tokens.size(); ++i) {
        auto t = tokens[i].toObject();
        if (t["task"] != id || t["node"] != node || t["state"] != 1 || (!legacy && !retryGapCheck && !t.contains("wait")))
            continue;
        if (!checkVerifier(binding, error) || !checkDeliverySource(root, task, task["workspace"].toString(), error))
            return false;
        if (retryGapCheck) {
            // 复用正式的版本、来源和缺项检查。只可恢复为等待真实证据，不能派发、放行或代签。
            const auto route = delivery::advanceCheck(root, run, t, task, {});
            if (route.wait != WaitReason::Evidence || !route.next.isEmpty() || route.replan) {
                *error = route.error.isEmpty() ? delivery::versionIssue : route.error;
                return false;
            }
            t["wait"] = int(route.wait);
            tokens[i] = t;
            run["tokens"] = tokens;
            run["state"] = 1;
            run["detail"] = route.error;
            run["updatedAt"] = now();
            return true;
        }
        if (path.isEmpty() && pendingReadOnlyCheck(root,run,t,task,report)) {
            // 仅解除错误等待。仍由调度器处理原回执、计入补验次数并创建全新独立操作计划。
            t.remove("wait");
            tokens[i]=t;
            run["tokens"]=tokens;
            run["detail"]=QStringLiteral("原版与只读权限已复核，准备独立补验。");
            run["updatedAt"]=now();
            return true;
        }
        // 等待用户判断时不能让文件变化替用户作答，环境和缺证也不能由普通聊天触发。
        const bool input = report["reason"] == int(WaitReason::Input);
        const auto tool = path.isEmpty() && !input ? restoredTool(report) : QString{};
        if ((input && !path.isEmpty()) || (!input && path.isEmpty() && tool.isEmpty())) {
            *error = QStringLiteral("请使用与当前验收问题匹配的补充方式。");
            return false;
        }
        auto seen = t["observed"].toArray();
        QString note;
        if (!tool.isEmpty()) {
            // 可执行文件出现只是一次复验信号，同一版本同一工具不反复消耗模型。
            const auto signal = toolDigest(tool);
            if (seen.contains(signal) || seen.size() >= 64) {
                *error = QStringLiteral("本次工具恢复信号已处理。");
                return false;
            }
            seen.append(signal);
            note = tool + QStringLiteral(" 已可定位，请重新实测，不能据此判定通过。");
        } else if (!path.isEmpty()) {
            const auto cwd = m_host.chat.agent()
                                 ->teamSessionSettings(binding["session"].toString())
                                 .value("executionCwd")
                                 .toString();
            QString excerpt;
            const auto digest = orchestration::supplementalDigest(cwd, path, &excerpt);
            if (digest.isEmpty() || seen.contains(digest) || seen.size() >= 64) {
                *error = QStringLiteral("证据不可读、内容重复或已达到补验上限。");
                return false;
            }
            seen.append(digest);
            note = path + " SHA256 " + digest;
            if (!excerpt.isEmpty())
                note += QStringLiteral(" 记录摘录（最多480字）：") + excerpt;
        } else {
            note = response(root, task);
            if (note.isEmpty()) {
                *error = QStringLiteral("等待当前任务的有效回复。");
                return false;
            }
        }
        auto chain = t["context"].toArray();
        if (!chain.contains(id))
            chain.append(id);
        t["context"] = chain;
        t["observed"] = seen;
        t["resumeNote"] = note;
        t.remove("wait");
        t["task"] = "";
        t["state"] = 0;
        tokens[i] = t;
        run["tokens"] = tokens;
        run["state"] = 1;
        run["detail"] = QStringLiteral("正在复验原交付版本，复用已完成任务。");
        run["updatedAt"] = now();
        return true;
    }
    *error = QStringLiteral("该报告已处理或不是当前等待任务。");
    return false;
}

// 只轮询明确声明的一个证据文件，先看文件元数据；写事务内再次验证摘要，防止并发重复派发。
void TeamRuntime::pollDeliveryWaits() {
    const auto time = QDateTime::currentMSecsSinceEpoch();
    if (time >= m_deliveryPoll && time - m_deliveryPoll < 3000)
        return;
    m_deliveryPoll = time;
    const auto snapshot = m_data;
    for (auto entry : snapshot["graphRuns"].toArray()) {
        const auto run = entry.toObject();
        if (run["state"] != 1 || orchestration::workflowControl(snapshot, run["id"].toString()) != 0)
            continue;
        for (auto item : run["tokens"].toArray()) {
            const auto token = item.toObject();
            if (!token.contains("wait"))
                continue;
            const auto id = token["task"].toString();
            const auto task = find(snapshot, "tasks", id);
            const auto report = delivery::receipt(task);
            if (token["wait"] == int(WaitReason::Input)) {
                if (!response(snapshot, task).isEmpty()) {
                    if (recheckDelivery(run["id"].toString(), id, {}))
                        return;
                } else if (find(snapshot, "participations", id).isEmpty() && !report["missing"].toArray().isEmpty()) {
                    const auto question = report["question"].toString().remove(QChar::Null).simplified();
                    createInformationRequest(
                        {{"id", id},
                         {"task", id},
                         {"kind", 4},
                         {"options", QVariantList{}},
                         {"source", orchestration::participationSourceDigest(task)},
                         {"title", QStringLiteral("补充验收信息")},
                         {"question", question.isEmpty() ? report["missing"].toArray().first().toString()
                                                         : question.left(1024)}});
                }
                continue;
            }
            if (m_deliveryRetryAt.value(id) > time) continue;
            if (pendingReadOnlyCheck(snapshot,run,token,task,report)) {
                if (recheckDelivery(run["id"].toString(),id,{})) return;
                m_deliveryRetryAt[id]=time+15000;
                continue;
            }
            const auto tool = restoredTool(report);
            if (!tool.isEmpty() && !token["observed"].toArray().contains(toolDigest(tool))) {
                if (recheckDelivery(run["id"].toString(), id, {})) return;
                m_deliveryRetryAt[id] = time + 15000;
                continue;
            }
            auto path = report["watch"].toString();
            // 没有指定观察文件时，用当前任务专属环境记录作为恢复信号，防止串用其他任务的凭据。
            if (!orchestration::validSupplementPath(path) && token["wait"] == int(WaitReason::Environment))
                path = "evidence/" + id + ".json";
            if (!orchestration::validSupplementPath(path))
                continue;
            const auto binding = find(snapshot, "bindings", task["binding"].toString());
            QString error;
            if (!checkVerifier(binding, &error))
                continue;
            const auto cwd = m_host.chat.agent()
                                 ->teamSessionSettings(binding["session"].toString())
                                 .value("executionCwd")
                                 .toString();
            if (cwd.isEmpty())
                continue;
            QFileInfo file(cwd + "/" + path);
            const auto modified = file.lastModified().toMSecsSinceEpoch();
            if (!file.isFile() ||
                modified <= QDateTime::fromString(task["updatedAt"].toString(), Qt::ISODate).toMSecsSinceEpoch() ||
                time - modified < 1000)
                continue;
            if (recheckDelivery(run["id"].toString(), id, path)) {
                m_deliveryRetryAt.remove(id);
                return;
            }
            // 暂时不可读或权限恢复前只退避，不消费本次文件变化。
            if (m_deliveryRetryAt.size() >= 512) m_deliveryRetryAt.clear();
            m_deliveryRetryAt[id] = time + 15000;
        }
    }
}
} // namespace exagent::teams
