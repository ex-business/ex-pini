#include "agent/cli/session_binding.h"
#include "application/agent/agent_controller.h"
#include "domain/content/content_block.h"
#include "protocol.h"
#include <QFileInfo>
#include <QJsonDocument>
namespace exagent {
QVariantMap AgentController::networkSessionIdentity(const QString &id) const {
  const auto *s = find(id);
  return s ? QVariantMap{{"project", s->projectId},
                         {"workspace", s->workspaceId}}
           : QVariantMap{};
}
QVariantMap AgentController::networkWorkerDescriptor(const QString &id) const {
  const auto *s = find(id);
  // 团队专属会话只允许团队派发。不能对外宣告可接独立输入，已发送任务仍走原回执对账。
  if (!s || !m_repository.writable() || !sessionExtension(id, "micro-team").isEmpty())
    return {};
  const auto *w = m_catalog.workspace(s->projectId, s->workspaceId);
  if (!w || w->launch.value("host", "local").toString() != "local" ||
      (workspaceAvailable && !workspaceAvailable(*s)))
    return {};
  const auto cwd = QFileInfo(w->path).canonicalFilePath();
  if (cwd.isEmpty() || !QFileInfo(cwd).isDir())
    return {};
  QString kind;
  QVariantMap settings, sourceIdentity;
  const auto source = s->history.value("terminalSource").toMap(),
             native = s->history.value("nativeAgent").toMap();
  if (!source.isEmpty()) {
    if (native.value("status").toInt() != 1)
      return {};
    auto p = source.value("provider").toInt();
    if (p == cli::Pi)
      kind = "pi";
    else if (p == cli::Claude)
      kind = "claude";
    else
      return {};
    for (auto key : {"program", "model", "write", "fullAccess", "status"})
      settings[key] = native.value(key);
    for (auto key : {"provider", "path", "file", "sessionId", "cwd"})
      sourceIdentity[key] = source.value(key);
  } else {
    auto account = s->agent.value("account").toInt();
    kind = account == 3                   ? "openai"
           : account == 1 || account == 2 ? "codex"
                                          : QString{};
    if (kind.isEmpty())
      return {};
    for (auto key : {"account", "accountProfile", "credentialFile", "model",
                     "write", "fullAccess", "autoAccountSwitch"})
      settings[key] = s->agent.value(key);
  }
  if (settings.value("autoAccountSwitch").toBool())
    return {};
  const auto profile = m_profiles.profile(accounts::reference(s->agent));
  QVariantMap binding;
  for (auto key :
       {"id", "kind", "builtin", "credentialFile", "model", "scope", "enabled"})
    binding[key] = profile.value(key).toVariant();
  settings["profileBinding"] = binding;
  QJsonObject fingerprint{
      {"session", id},
      {"project", s->projectId},
      {"workspace", s->workspaceId},
      {"cwd", cwd},
      {"agent", kind},
      {"settings", QJsonObject::fromVariantMap(settings)},
      {"source", QJsonObject::fromVariantMap(sourceIdentity)}};
  return {{"session", id},
          {"project", s->projectId},
          {"title", s->title.left(128)},
          {"agent", kind},
          {"fingerprint", mesh::digest(fingerprint)},
          {"ready",
           !activeSession(id) && !m_syncing.contains(id) && !authenticating()
               ? 1
               : 0}};
}
QVariantMap AgentController::networkWorkerReport(const QString &session,
                                                 const QString &run, int *lastAssistantStart) const {
  if (lastAssistantStart)
    *lastAssistantStart = -1;
  const auto *s = find(session);
  if (!s || !mesh::uuid(run))
    return {};
  const auto active = m_active.constFind(session);
  if (active != m_active.cend() && active->id == run)
    return {{"state", mesh::Working},
            {"run", run},
            {"waitingApproval", active->approvals.isEmpty() ? 0 : 1}};
  const ChatMessage *marker = nullptr;
  QString result;
  bool clipped = false;
  for (const auto &m : s->messages) {
    if (m.id == run && m.role == MessageRole::Notice &&
        m.activity.value("serviceId") == "codex-agent")
      marker = &m;
    if (m.role == MessageRole::Assistant && m.activity.value("runId") == run) {
      // 只标记同一轮真实助手消息的边界。普通调用方继续读取完整对话。
      if (lastAssistantStart && !m.content.trimmed().isEmpty())
        *lastAssistantStart = int(result.size());
      if (result.size() + m.content.size() + 1 > 65536)
        clipped = true;
      if (result.size() < 65536)
        result += (m.content + '\n').left(65536 - result.size());
    }
  }
  if (!marker)
    return {};
  auto state = marker->activity.value("taskState", -1).toInt();
  int outcome = state == int(content::TaskState::Complete) ? mesh::Completed
                : state == int(content::TaskState::Failed) ||
                        state == int(content::TaskState::Cancelled)
                    ? mesh::Failed
                    : mesh::Uncertain;
  if (result.isEmpty() && outcome != mesh::Uncertain)
    result = marker->content.left(65536);
  return {{"state", outcome},
          {"run", run},
          {"result", result},
          {"truncated", clipped ? 1 : 0},
          {"waitingApproval", 0}};
}
bool AgentController::publishNetworkResult(const QString &session,
                                           const QString &dispatch,
                                           const QString &label,
                                           const QString &text, int state) {
  auto *s = find(session);
  if (!s || !m_repository.writable() || !mesh::uuid(dispatch) ||
      (state != mesh::Completed && state != mesh::Failed) ||
      text.size() > 65536 || label.size() > 128)
    return false;
  ChatMessage message;
  message.id = dispatch;
  message.role = MessageRole::Assistant;
  message.status = state == mesh::Completed ? MessageStatus::Complete
                                            : MessageStatus::Failed;
  message.content = QStringLiteral("Worker · %1\n\n%2").arg(label, text);
  message.activity = {{"serviceId", "network-worker"},
                      {"networkDispatch", dispatch},
                      {"networkState", state}};
  for (const auto &prior : s->messages)
    if (prior.id == dispatch)
      return prior.content == message.content &&
             prior.activity.value("networkDispatch") == dispatch;
  // 结果先进入原监督会话存储，持久化成功才向当前视图发布；重复回传不重复插入。
  const auto before = s->messages;
  const auto time = s->updatedAt;
  s->messages.append(message);
  s->updatedAt = QDateTime::currentDateTimeUtc();
  if (!save()) {
    s->messages = before;
    s->updatedAt = time;
    return false;
  }
  emit rowChanged(session, message);
  emit saved();
  return true;
}
} // namespace exagent
