#pragma once
#include <QString>
namespace exagent {
// 专属会话复用原输入策略，只传运行标识核权，不拼接新输入或触发其他插件。
enum TeamChannel { ToolApproval = 4 };
template <class Session, class Policies>
bool authorizeTeamTool(const Session *session, const Policies &policies,
                       QString run, QString *error) {
  const auto policy = policies.constFind("micro-team");
  bool readable = false;
  if (!session || policy == policies.cend() || !policy->owner ||
      !policy->scoped ||
      !policy->scoped(*session, ToolApproval, run, error, readable)) {
    if (error->isEmpty())
      *error = QStringLiteral("无法核对团队原执行权限，未批准工具。");
    return false;
  }
  return true;
}
} // namespace exagent
