#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "requirement_acceptance.h"
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
bool TeamRuntime::prepareAcceptanceSession(QJsonObject &task, const QJsonObject &binding,
                                            const LocalAssignmentContext &ctx, QString *error) {
    const auto original = m_host.chat.agent()->teamSessionSettings(binding["session"].toString());
    auto session = task.value("acceptanceSession").toString();
    // 每轮独立只读上下文，不继承单任务测试线程。恢复时沿用本轮会话并重验身份和权限。
    if (session.isEmpty()) {
        session = m_host.chat.createTeamConversation(ctx.projectId, ctx.workspaceId,
            QStringLiteral("整体验收执行 · %1").arg(task["plan"].toObject()["goal"].toString()).left(120), error,
            {{"micro-team", QVariantMap{{"binding", binding["id"].toString()}, {"acceptance", task["id"].toString()}}}});
        if (session.isEmpty()) return false;
        task["acceptanceSession"] = session;
    }
    const auto ext = m_host.chat.agent()->sessionExtension(session, "micro-team");
    const auto identity = m_host.chat.agent()->networkSessionIdentity(session);
    if (ext.value("binding") != binding["id"].toVariant() || ext.value("acceptance") != task["id"].toVariant() ||
        identity.value("project").toString() != ctx.projectId || identity.value("workspace").toString() != ctx.workspaceId) {
        *error = QStringLiteral("专属会话任职身份不一致。");
        return false;
    }
    if (m_host.chat.agent()->teamSessionSettings(session).value("model").toString().isEmpty() &&
        !m_host.chat.agent()->configureTeamConversation(session, ctx.execution.model.adapter,
            ctx.execution.model.modelId, original.value("profile").toString(), false, false, error)) return false;
    const auto settings = m_host.chat.agent()->teamSessionSettings(session);
    for (auto key : {"adapter", "profile", "model", "executionCwd"})
        if (settings.value(key) != original.value(key)) {
            *error = QStringLiteral("专属会话模型、目录或权限已变化，请重新核对绑定。");
            return false;
        }
    for (auto key : {"write", "fullAccess", "autoSwitch", "tools"})
        if (settings.value(key, -1).toInt() != 0) {
            *error = QStringLiteral("专属会话模型、目录或权限已变化，请重新核对绑定。");
            return false;
        }
    return true;
}
bool TeamRuntime::addRequirementAcceptance(QJsonObject &root, QJsonObject &flow, QString *error) {
    auto rounds = flow["acceptance"].toArray();
    if (rounds.size() >= flow["maxRounds"].toInt()) {
        *error = QStringLiteral("整体验收已达轮次上限，已保留报告和原任务，请创建新版需求。");
        return false;
    }
    const auto sources = orchestration::acceptanceSources(root, flow);
    if (sources.isEmpty() || sources.size() > 256) {
        *error = QStringLiteral("整体验收交付集合为空或超过256项，请核对任务范围。");
        return false;
    }
    const auto workflow = QUuid::createUuidV5(QUuid(flow["id"].toString()),
        ("acceptance:" + QString::number(rounds.size())).toUtf8()).toString(QUuid::WithoutBraces);
    const auto parent = find(root, "requirements", flow["requirement"].toString());
    const auto version = parent["versions"].toArray()[flow["revision"].toInt() - 1].toObject();
    // 汇总验收独立于单任务测试。模型只能给出结论，不能替用户完成最终确认。
    const QJsonArray steps{QJsonObject{
        {"key", "acceptance"}, {"binding", flow["bindings"].toArray()[3]},
        {"title", QStringLiteral("整体验收")}, {"kind", 1}, {"dependencies", QJsonArray{}},
        {"prompt", QStringLiteral("根据固定需求版本和本轮交付索引独立核对整体交互、跨任务集成与交付完整性。"
            "各任务测试通过不代表整体验收通过；未实际验证的项目须明确列出，不得编造通过。"
            "保留独立验收报告及问题清单，结尾严格只输出JSON：{\"version\":1,\"decision\":2,"
            "\"summary\":\"实际验证结论、证据文件位置与待处理问题\"}。decision为1通过/2不通过，summary最多4096字符。"
            "JSON之外不输出正文；不得自行批准交付、发布或修改原任务代码。")}}};
    const auto tasks = planRecords(version["name"].toString(), {{"id", workflow}, {"steps", steps}}, root, error);
    if (tasks.isEmpty()) return false;
    auto all = root["tasks"].toArray();
    for (const auto &task : tasks) all.append(task);
    root["tasks"] = all;
    rounds.append(QJsonObject{{"workflow", workflow}, {"sources", sources}});
    flow["acceptance"] = rounds;
    flow["detail"] = "";
    return true;
}
}
