#include "application/agent/team_approval.h"
#include "application/agent/agent_controller.h"
#include "domain/content/content_block.h"
#include <QJsonArray>
namespace exagent {
QJsonObject AgentController::remoteAgentAccess(const QString &session,
                                               int action, const QJsonObject &p,
                                               QString *error) {
  auto it = m_active.find(session);
  if (action == 0)
    return it == m_active.end()
               ? QJsonObject{{"state", 0}}
               : QJsonObject{{"state", 1},
                             {"run", it->id},
                             {"stopping", it->stopping ? 1 : 0},
                             {"approvals", QJsonArray::fromVariantList(
                                               it->approvals.mid(0, 1))}};
  if (it == m_active.end() || it->id != p["run"].toString() || it->stopping) {
    *error = QStringLiteral("远程回合已变化或正在停止，未操作其他回合。");
    return {};
  }
  // 精确目标会话/回合，不切换桌面当前聊天；审批沿用当前首条token校验。
  if (action == 2) {
    const auto token = p["token"].toString();
    if (!ipc::integer(p["allow"], 0, 1) || it->approvals.isEmpty() ||
        token.isEmpty() ||
        it->approvals.first().toMap().value("token") != token) {
      *error = QStringLiteral("远程审批已过期或参数无效。");
      return {};
    }
    if (p["allow"]==1 && it->snapshot["teamMode"]==1 &&
        !authorizeTeamTool(find(session),m_inputPolicies,it->id,error)) return {};
    if (m_worker
            .request("agent.approve", {{"runId", it->id},
                                       {"token", token},
                                       {"allow", p["allow"] == 1}})
            .isEmpty()) {
      *error = QStringLiteral("远程审批未送达。");
      return {};
    }
    it->removeApproval();
    emit changed();
    return {{"state", 1}};
  }
  if (action != 1) {
    *error = QStringLiteral("远程Agent操作无效。");
    return {};
  }
  if (!it->queued.isEmpty()) {
    end(session, int(content::TaskState::Cancelled),
        QStringLiteral("远程派发已取消"));
    return {{"state", 0}};
  }
  if (m_worker.request("agent.stop", {{"runId", it->id}}).isEmpty()) {
    *error = QStringLiteral("远程停止请求未送达。");
    return {};
  }
  it->stopping = true;
  it->clearApprovals();
  emit changed();
  return {{"state", 1}};
}
} // namespace exagent
