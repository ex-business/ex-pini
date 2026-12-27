#pragma once
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUuid>
#ifdef Q_OS_UNIX
#include <cerrno>
#include <signal.h>
#elif defined(Q_OS_WIN)
#include <qt_windows.h>
#endif

namespace exagent::codex::guard {
enum Phase {
  Preparing = 1,
  Waiting,
  Sent,
  Completed,
  Failed,
  Unknown,
  Stopped,
  NotStarted
};
// 在发出 turn/start 前持久化边界。旧回执缺少该字段时不能凭进程消失推断未发送。
enum class SendState { BeforeTurn = 1, MayHaveSent = 2 };
enum Cause { None = 0, Timeout, Disconnected, Limited, Unavailable };
inline QString path(const QString &run) {
  const QUuid id(run);
  if (id.isNull())
    return {};
  return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
         "/micro-teams/engine/runs/" + id.toString(QUuid::WithoutBraces) +
         ".json";
}
// 先落盘再发送，永远不保存任务正文、账号或模型返回的错误正文。
inline bool save(const QString &run, qint64 pid, Phase phase, Cause cause,
                 int retries, qint64 next, const QJsonObject &receipt = {}) {
  const auto file = path(run);
  const auto dir = QFileInfo(file).absolutePath();
  if (file.isEmpty() || QFileInfo(QFileInfo(dir).absolutePath()).isSymLink() ||
      QFileInfo(dir).isSymLink() || !QDir().mkpath(dir) ||
      QFileInfo(file).isSymLink())
    return false;
  QSaveFile out(file);
  if (!out.open(QIODevice::WriteOnly))
    return false;
  const auto bytes =
      QJsonDocument(
          QJsonObject{{"run", run},
                      {"receipt", receipt},
                      {"pid", pid},
                      {"worker", QCoreApplication::applicationPid()},
                      {"phase", int(phase)},
                      {"cause", int(cause)},
                      {"retries", retries},
                      {"next", next},
                      {"updated", QDateTime::currentMSecsSinceEpoch()}})
          .toJson(QJsonDocument::Compact);
  return out.write(bytes) == bytes.size() && out.commit();
}
// PID
// 只能作为阻止重发的依据。无权限或号码被复用时宁可等待，不对该进程发送终止信号。
inline bool absent(qint64 pid) {
  if (pid <= 0 || pid > 2147483647)
    return false;
#ifdef Q_OS_UNIX
  return ::kill(pid_t(pid), 0) < 0 && errno == ESRCH;
#elif defined(Q_OS_WIN)
  auto handle = OpenProcess(SYNCHRONIZE, FALSE, DWORD(pid));
  if (!handle)
    return GetLastError() == ERROR_INVALID_PARAMETER;
  const bool exited = WaitForSingleObject(handle, 0) == WAIT_OBJECT_0;
  CloseHandle(handle);
  return exited;
#else
  return false;
#endif
}
// 回合定位只在宿主内部读取，不能借另一会话的日志恢复。旧记录缺少字段时保持原有核对路径。
inline QJsonObject receiptFor(const QString &run, const QString &session, const QString &dispatch) {
  QFile file(path(run));
  const QFileInfo info(file);
  if (file.fileName().isEmpty() || info.isSymLink() || !info.isFile() ||
      QFileInfo(info.absolutePath()).isSymLink() || QFileInfo(info.dir().absoluteFilePath("..")).isSymLink() ||
      !file.open(QIODevice::ReadOnly) || file.size() > 4096) return {};
  const auto record = QJsonDocument::fromJson(file.read(4097)).object();
  const auto receipt = record["receipt"].toObject();
  if (record["run"] != run || session.isEmpty() || dispatch.isEmpty() ||
      receipt["session"] != session || receipt["dispatch"] != dispatch) return {};
  return record;
}
inline bool unsent(const QJsonObject &record) {
  const auto phase=record["phase"].toInt();
  const auto receipt=record["receipt"].toObject();
  if (record.isEmpty() || !receipt["turnId"].toString().isEmpty()) return false;
  if (phase==NotStarted) return record["pid"].toInteger(-1)==0;
  if (receipt["sendState"]!=int(SendState::BeforeTurn) || !absent(record["pid"].toInteger())) return false;
  // 活跃握手还可能被同一执行器接续，只有原派发器也退出才能释放。
  return phase==Failed || phase==Unknown ||
      ((phase==Waiting || phase==Preparing) && absent(record["worker"].toInteger()));
}
inline QString blocker(const QString &run, QVariantMap *preview = nullptr) {
  QFile file(path(run));
  if (file.fileName().isEmpty() ||
      (!file.exists() && !QFileInfo(file).isSymLink()))
    return {};
  const auto record = !QFileInfo(file).isSymLink() &&
                              file.open(QIODevice::ReadOnly) &&
                              file.size() <= 4096
                          ? QJsonDocument::fromJson(file.readAll()).object()
                          : QJsonObject{};
  const auto phase = record["phase"].toInt();
  const auto next = record["next"].toInteger(-1);
  if (record["run"] != run || phase < Preparing || phase > NotStarted ||
      next < 0 ||
      (phase == NotStarted ? record["pid"].toInteger(-1) != 0
                           : record["pid"].toInteger() <= 0))
    return QStringLiteral("原进程记录无法核实，暂停重发。");
  if (preview) {
    QVariantMap info;
    for (auto key : {"phase", "cause", "retries", "updated", "next"})
      info[key] = record[key].toInteger();
    preview->insert("engine", info);
  }
  if (next > QDateTime::currentMSecsSinceEpoch())
    return QStringLiteral("等待引擎恢复，最早核对时间 %1")
        .arg(QDateTime::fromMSecsSinceEpoch(next).toString(Qt::ISODate));
  if (phase == NotStarted)
    return {};
  if (phase == Completed)
    return QStringLiteral("原回合已完成，请核对成果，禁止重新派发。");
  // 退避期间旧子进程虽已退出，存活的派发器仍可能按原定时器重连。
  if ((phase == Preparing || phase == Waiting) &&
      !absent(record["worker"].toInteger()))
    return QStringLiteral("原执行器可能仍在握手或等待重连，禁止重发。");
  if (!absent(record["pid"].toInteger()))
    return QStringLiteral("原进程仍存活或无法确认退出，禁止重发。");
  return {};
}

// 仅向正在运行的令牌投影等待原因，不向会话暴露进程号和内部凭据。
inline QString waitLabel(const QString &run) {
  QVariantMap view;
  const auto blocked = blocker(run, &view);
  const auto info = view.value("engine").toMap();
  const auto next = info.value("next").toLongLong();
  // 握手期间尚未派发模型回合。仅用于展示，不改变恢复和重发判定。
  if (info.value("phase").toInt() == Preparing && !blocked.isEmpty())
    return info.value("retries").toInt() > 0 ? QStringLiteral("正在重连") : QStringLiteral("正在连接");
  if (next <= QDateTime::currentMSecsSinceEpoch())
    return {};
  const auto cause = info.value("cause").toInt();
  return QStringLiteral("%1 · %2 核对")
      .arg(cause == Limited       ? QStringLiteral("模型限流")
           : cause == Unavailable ? QStringLiteral("服务繁忙")
                                  : QStringLiteral("连接中断"),
           QDateTime::fromMSecsSinceEpoch(next).toString("HH:mm:ss"));
}
} // namespace exagent::codex::guard
