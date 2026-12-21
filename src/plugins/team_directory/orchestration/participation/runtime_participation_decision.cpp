#include "plugins/team_directory/runtime_helpers.h"
#include "human_participation.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
namespace exagent::teams {
using namespace runtime_detail;
using namespace orchestration;

bool TeamRuntime::confirmParticipation(const QString &session,
                                       const QString &id, const QString &source,
                                       int revision, const QString &messageId,
                                       int decision) {
  const bool accept = decision == int(ParticipationDecision::Accept);
  if (session.isEmpty() || session != m_host.chat.currentSessionId() ||
      m_host.chat.previewMode() ||
      (!accept && decision != int(ParticipationDecision::Rework)))
    return false;
  m_directory.reload();
  const bool ok = commit([&](QJsonObject &root, QString *error) {
    auto request = find(root, "participations", id);
    const auto replies = request["replies"].toArray();
    const auto message =
        replies.isEmpty() ? QJsonObject{} : replies.last().toObject();
    const auto kind = ParticipationKind(request["kind"].toInt());
    const bool graph = kind == ParticipationKind::Approval;
    const auto flowId = request["flow"].toString();
    // 决策绑定看到的请求、版本、来源和最后一条意见；重复提交及并发更新不复用旧确认。
    if (root["revision"] != m_data["revision"] || request.isEmpty() ||
        request["session"] != session || request["revision"] != revision ||
        request["source"] != source ||
        message["message"].toString() != messageId ||
        (request["state"] != int(ParticipationState::Waiting) &&
         request["state"] != int(ParticipationState::Failed)) ||
        (!graph && kind != ParticipationKind::Review &&
         kind != ParticipationKind::Acceptance) ||
        !currentRequest(root, request) ||
        (!graph && find(root, "requirementFlows", flowId)["state"] !=
                       int(RequirementFlowState::Active))) {
      *error = QStringLiteral("审批事项已变化或不可处理，请重新核对。");
      return false;
    }
    // 聊天已提交而模型尚未对账时，禁止抢先放行。权限按当前任职和冻结的成果重新读取。
    const auto task = participationRecord(root, request);
    const auto binding = find(root, "bindings", task["binding"].toString());
    LocalAssignmentContext ctx;
    if (!m_directory.error().isEmpty() ||
        !validateBinding(binding, &ctx, error) ||
        !m_host.chat.participationSessionMatches(
            session, id, binding["id"].toString(), ctx.projectId,
            ctx.workspaceId) ||
        participationDetails(request).isEmpty()) {
      *error = QStringLiteral("人工参与会话身份已变化。");
      return false;
    }
    for (const auto &cap : {"conversation.send", "artifact.read"})
      if (!context(binding["assignment"].toString(),
                   binding["grant"].toString(), ctx.workspaceId, cap, &ctx,
                   error))
        return false;
    QSet<QString> settled;
    for (auto v : replies)
      if (v.toObject()["state"].toInt() >= int(ParticipationState::Handled))
        settled.insert(v.toObject()["message"].toString());
    for (auto v : m_host.chat.participationReplies(session, id)) {
      if (!settled.contains(v.toObject()["message"].toString())) {
        *error = QStringLiteral("上一条意见仍在处理中，请稍后再试。");
        return false;
      }
    }
    if (graph) {
      // 通用图拒绝会停止全图，不能把普通修改意见解释成拒绝。
      if (!applyWorkflowGraphAction(root, flowId, accept ? 4 : 5,
                                    request["task"].toString(), error))
        return false;
    } else if (accept) {
      if (!applyRequirementFlowAction(
              root, flowId, kind == ParticipationKind::Review ? 2 : 5, error))
        return false;
    } else {
      if (message["state"] != int(ParticipationState::Handled) ||
          message["decision"] != int(ParticipationDecision::Rework)) {
        *error = QStringLiteral("请先发送明确的修改意见。");
        return false;
      }
      // 限制与计划反馈存储一致，禁止截断用户在末尾写明的范围和限制。
      if (message["text"].toString().size() > 4096) {
        *error = QStringLiteral("修改意见超过 4096 字符，请缩短后重新发送。");
        return false;
      }
      if (kind == ParticipationKind::Review) {
        auto review = find(root, "tasks", request["task"].toString());
        review["reviewFeedback"] = message["text"].toString();
        review["reviewDecision"] = 2;
        if (!replace(root, "tasks", review) ||
            !applyRequirementFlowAction(root, flowId, 3, error))
          return false;
      } else {
        const auto targets = message["targets"].toArray();
        if (targets.isEmpty()) {
          *error = QStringLiteral("返工任务范围无效。");
          return false;
        }
        QString failure;
        auto candidate = root;
        auto flow =
            find(candidate, "requirementFlows", request["flow"].toString());
        QJsonArray selected;
        for (const auto &v : flow["jobs"].toArray()) {
          auto job = v.toObject();
          if (targets.contains(job["attempts"].toArray().first()))
            selected.append(job);
        }
        if (selected.size() != targets.size())
          failure = QStringLiteral("返工范围不属于本次验收，未修改任务。");
        else {
          if (!addRequirementDelivery(candidate, flow, selected, error))
            return false;
          // 新轮次引用人工原话，保留原任务所有历史及其余已通过任务。
          auto tasks = candidate["tasks"].toArray();
          for (int i = 0; i < tasks.size(); ++i) {
            auto task = tasks[i].toObject();
            if (!find(root, "tasks", task["id"].toString()).isEmpty() ||
                task["plan"].toObject()["key"] != "development")
              continue;
            const auto prompt =
                task["prompt"].toString() +
                QStringLiteral("\n整体验收人工意见（不扩大权限）：\n") +
                message["text"].toString();
            if (prompt.size() > 8192) {
              failure = QStringLiteral("返工意见与任务合计超过容量，未派发。");
              break;
            }
            task["prompt"] = prompt;
            tasks[i] = task;
          }
          if (failure.isEmpty()) {
            candidate["tasks"] = tasks;
            flow["state"] = 1;
            flow["detail"] = "";
            replace(candidate, "requirementFlows", flow);
            root = candidate;
          }
        }
        if (!failure.isEmpty()) {
          *error = failure;
          return false;
        }
      }
    }
    // 只有成功推进后才在同一事务写回执。操作者为本机用户，不伪造登录身份。
    request["state"] = int(ParticipationState::Handled);
    request["updatedAt"] = now();
    request["receipt"] = QJsonObject{{"actor", "local-user"},
                                     {"decision", decision},
                                     {"at", request["updatedAt"]},
                                     {"message", messageId}};
    return replace(root, "participations", request);
  });
  if (ok) {
    stopCancelledWorkflows();
    if (m_host.chat.participationDraftRequest(session) == id)
      clearParticipationTag(session);
  }
  return ok;
}
} // namespace exagent::teams
