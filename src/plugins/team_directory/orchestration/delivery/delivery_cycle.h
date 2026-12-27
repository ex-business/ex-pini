#pragma once
#include "graph_delivery.h"
namespace exagent::teams::delivery {
inline const auto inputLimitPrefix = QStringLiteral("交付输入超限：");
// 仅在汇合后的需求验证或显式终审前启用。普通审批的用途保持不变。
bool cycleCheck(const QJsonObject &graph, const QString &node, bool requirementPreview = false);
// 只读取已确认节点的首行开关，用户目标、上游文本与员工回执不能自行启用写任务。
inline bool browserPreflight(const QJsonObject &node) {
  return node["kind"] == 1 &&
         node["prompt"].toString().section('\n',0,0).trimmed() == QStringLiteral("PINI_BROWSER_PREFLIGHT=1");
}
int reservePrompt(const QJsonObject &graph, const QString &id);
// 预览和正式派发都要给可能发生的返工及上游引用留出空间。
inline QString promptLimitIssue(const QJsonObject &graph, const QJsonObject &node, const QString &prompt) {
  if (prompt.size() + reservePrompt(graph,node["id"].toString()) <= 8192) return {};
  return QStringLiteral("目标与节点“%1”的合成任务超过8192字符，请缩短目标或节点说明。")
      .arg(node["name"].toString());
}
QJsonObject collectionSource(const QJsonObject &root, const QJsonObject &run,
                             const QString &node, const QJsonArray &chain);
QString cyclePrompt(const QJsonObject &root, const QJsonObject &run,
                    const QJsonObject &token);
// 建议需人工确认，原责任节点仍须重新交付并通过独立审核。
enum class ProposalState : int { Pending = 1, Accepted = 2 };
inline QJsonObject pendingProposal(const QJsonObject &run) {
  const auto rows=run["history"].toArray();
  if (run["state"]!=int(orchestration::GraphRunState::Paused) || rows.isEmpty()) return {};
  const auto last=rows.last().toObject();
  return last["proposal"]==int(ProposalState::Pending) ? last : QJsonObject{};
}
// 缺证、环境故障和人工输入均等待新信号，不计入开发返工次数。
enum class WaitReason : int { None = 0, Evidence = 1, Environment = 2, Input = 3 };
struct NextCheck {
  QString next, error;
  WaitReason wait = WaitReason::None;
  bool replan = false;
};
NextCheck advanceCheck(const QJsonObject &root, const QJsonObject &run,
                       const QJsonObject &token, const QJsonObject &task,
                       const QString &next);
} // namespace exagent::teams::delivery
