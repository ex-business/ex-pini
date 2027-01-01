#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>

// 本地匿名管道只承载受限快照和一次性动作。没有脚本、文件、网络调试或发送会话命令。
namespace browser {
enum Message {
  Ready = 1,
  Present = 2,
  Share = 3,
  ReadProposal = 4,
  Proposal = 5,
  Verify = 6,
  Permit = 7,
  Discard = 8,
  Shared = 9,
  Rejected = 10,
  Progress = 11,
  FocusChat = 12
};
// 仅交换会话能力和阶段，不把会话、账号或项目标识传给网页进程。
enum Mode { Manual = 0, AgentSession = 1, LocalDraft = 2 };
enum Access { ReadOnly = 0, WorkspaceWrite = 1, FullAccess = 2 };
enum Reply {
  WaitingForSend = 1,
  Working = 2,
  Answered = 3,
  InvalidAnswer = 4,
  Changed = 5,
  Blocked = 6,
  Interrupted = 7,
  ThreadTimeout = 8
};
enum Action { Click = 1, Down = 2, Up = 3, Locate = 4 };
constexpr int Version = 1, Limit = 32768, MaxItems = 36;
inline bool validId(const QString &id) {
  static const QRegularExpression pattern(QStringLiteral("\\A[a-f0-9]{32}\\z"));
  return pattern.match(id).hasMatch();
}
inline bool validAction(const QJsonObject &obj, const QString &id, int count) {
  if (!validId(id) || obj.size() != 3 || obj["snapshot"] != id)
    return false;
  const int kind = obj["action"].toInt(-1), ref = obj["ref"].toInt(-1);
  return (kind == Click || kind == Locate)
             ? ref > 0 && ref <= count
             : (kind == Down || kind == Up) && ref == 0;
}
inline bool plain(const QString &value, int max) {
  static const QRegularExpression controls(
      QStringLiteral("[\\x00-\\x1f\\x7f-\\x9f\\x{200b}-\\x{200f}\\x{2028}-\\x{"
                     "202e}\\x{2066}-\\x{2069}]"));
  return !value.trimmed().isEmpty() && value.size() <= max &&
         !controls.match(value).hasMatch();
}
} // namespace browser
