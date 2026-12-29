#include "engine.h"
#include "agent/context/engine.h"
#include "domain/ipc/protocol.h"
#include <QCoreApplication>
#include <QFileInfo>
#include <QJsonDocument>
#include <QTimer>
namespace exagent::agent {
Engine::Engine(QObject *parent, QHash<int, Factory> adapters)
    : QObject(parent), m_gateway(std::move(adapters)) {}
void Engine::registerAdapter(int account, Factory factory) {
  m_gateway.registerAdapter(account, std::move(factory));
}
// 只有 IPC 接受事件后才能移除队首，断线或背压期间保留原顺序与预算。
void Engine::drain(const std::function<bool(const QJsonObject &)> &publish) {
  while (!events.isEmpty()) {
    auto next = events.head();
    const auto bytes = next.take("_bytes").toInteger();
    if (!publish(next))
      return;
    queuedBytes -= bytes;
    events.dequeue();
  }
}
bool Engine::command(const QString &method, const QJsonObject &p,
                     QString *error) {
  const auto id = p["runId"].toString();
  const auto session = p["conversationId"].toString();
  auto *run = m_runs.value(id);
  if (method == "agent.steer") {
    if (run && run->ownsSession(session) &&
        run->steer(p["mailId"].toString(), p["turnId"].toString(),
                   p["text"].toString()))
      return true;
    *error = QStringLiteral("收件会话的回合已变化或不能接收消息。");
    return false;
  }
  if (method == "agent.stop" && run) {
    run->interrupt();
    return true;
  }
  if (method == "agent.approve" && run && p["allow"].isBool() &&
      run->decide(p["token"].toString(), p["allow"].toBool()))
    return true;
  const auto dir = QFileInfo(p["cwd"].toString());
  if (method != "agent.start" || !ipc::identifier(id) ||
      !ipc::identifier(session) || run || m_sessions.contains(session) ||
      m_runs.size() >= 8 || !dir.isAbsolute() || !dir.isDir() ||
      dir.canonicalFilePath() != dir.filePath() ||
      (p["reconcile"].toBool() ? (p["threadId"].toString().isEmpty() ||
                                  p["turnId"].toString().isEmpty())
                               : p["prompt"].toString().isEmpty()) ||
      p["prompt"].toString().size() > context::PromptLimit) {
    *error = QStringLiteral("运行、工作区或审批请求无效。");
    return false;
  }
  run = m_gateway.create(p, this);
  if (!run) {
    *error = QStringLiteral("运行、工作区或审批请求无效。");
    return false;
  }
  m_runs.insert(id, run);
  m_sessions.insert(session);
  connect(run, &RuntimeRun::produced, this, [this, team = p["teamMode"] == 1](QJsonObject event) {
    // 只合并尚未交给 IPC 的同回合终端输出。完整快照覆盖旧增量，审批及终态不可跨越。
    if (team && event["kind"] == "output" && event["type"] == "terminal" &&
        !event["item"].toString().isEmpty()) {
      while (!events.isEmpty()) {
        const auto &last = events.constLast();
        if (last["kind"] != "output" || last["type"] != "terminal" ||
            last["runId"] != event["runId"] || last["item"] != event["item"] ||
            last["conversationId"] != event["conversationId"]) break;
        if (!event["replace"].toBool()) {
          const auto before = last["text"].toString();
          const auto delta = event["text"].toString();
          if (before.size() + delta.size() > 20000) break;
          event["text"] = before + delta;
          event["replace"] = last["replace"];
        }
        if (event["title"].toString().isEmpty()) event["title"] = last["title"];
        queuedBytes -= last["_bytes"].toInteger();
        events.removeLast();
      }
    }
    const auto size =
        QJsonDocument(event).toJson(QJsonDocument::Compact).size();
    if (queuedBytes + size > ipc::MaxQueue || events.size() >= 2048) {
      // 宿主长期离线时以中断结束，避免静默丢掉输出后仍报告完成。
      qWarning() << "后台事件队列超限，停止运行。运行号、事件数、已排队字节、新事件字节"
                 << event["runId"].toString() << events.size() << queuedBytes << size;
      QCoreApplication::exit(3);
      return;
    }
    event.insert("_bytes", size);
    queuedBytes += size;
    events.enqueue(event);
    emit available();
  });
  connect(run, &RuntimeRun::ended, this, [this, run, id, session] {
    m_runs.remove(id);
    m_sessions.remove(session);
    run->deleteLater();
  });
  QTimer::singleShot(0, run, &RuntimeRun::start);
  return true;
}
} // namespace exagent::agent
