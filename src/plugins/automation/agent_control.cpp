#include "application/agent/team_approval.h"
#include "application/agent/agent_controller.h"
#include "domain/content/content_block.h"
namespace exagent {
bool AgentController::automationBusy() const {
  // 结束通知后仍可能排队回填终端历史；交接也须等待该有界重试队列。
  return !m_active.isEmpty() || !m_syncing.isEmpty() ||
         !m_pendingTerminalSync.isEmpty() || authenticating();
}

QJsonObject AgentController::automationRunAction(const QString &session,
                                                 const QString &run,
                                                 const QString &action,
                                                 const QString &token,
                                                 bool allow, QString *error) {
  auto it = m_active.find(session);
  if (it == m_active.end() || it->id != run) {
    *error = QStringLiteral("自动化运行已经变化，请重新查询。");
    return {};
  }
  if (action == "approval")
    return {{"run", run},
            {"approval",
             it->approvals.isEmpty()
                 ? QJsonObject{}
                 : QJsonObject::fromVariantMap(it->approvals.first().toMap())},
            {"stopping", it->stopping ? 1 : 0}};
  if (it->stopping) {
    *error = QStringLiteral("此回合正在停止。");
    return {};
  }
  if (action == "stop") {
    if (!it->queued.isEmpty()) {
      end(session, int(content::TaskState::Cancelled),
          QStringLiteral("自动化派发已取消"));
      return {{"accepted", 1}};
    }
    if (m_worker.request("agent.stop", {{"runId", run}}).isEmpty()) {
      *error = QStringLiteral("停止请求未送达。");
      return {};
    }
    it->stopping = true;
    it->clearApprovals();
    emit changed();
    return {{"accepted", 1}};
  }
  if (action != "decide" || token.isEmpty() || it->approvals.isEmpty() ||
      it->approvals.first().toMap().value("token").toString() != token) {
    *error = QStringLiteral("审批标识已变化。");
    return {};
  }
  if (allow && it->snapshot["teamMode"]==1 && !authorizeTeamTool(find(session),m_inputPolicies,it->id,error)) return {};
  // 精确绑定会话、回合和首个审批，不切换桌面当前聊天，也不扩大原执行权限。
  if (m_worker
          .request("agent.approve",
                   {{"runId", run}, {"token", token}, {"allow", allow}})
          .isEmpty()) {
    *error = QStringLiteral("审批请求未送达。");
    return {};
  }
  it->removeApproval();
  emit changed();
  return {{"accepted", 1}};
}
} // namespace exagent
