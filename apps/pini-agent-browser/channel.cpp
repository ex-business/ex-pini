#include "channel.h"
#include "protocol.h"
#include <QCoreApplication>
#include <QJsonDocument>
#include <cstdio>
#ifdef Q_OS_WIN
#include <QTimer>
#include <windows.h>
#else
#include <QSocketNotifier>
#include <unistd.h>
#endif

void Channel::start() {
  // 只接收宿主继承的匿名管道，关闭写端即退出。读取跟随窗口事件循环，不留阻塞线程。
#ifdef Q_OS_WIN
  auto *poll = new QTimer(this);
  connect(poll, &QTimer::timeout, this, &Channel::readPipe);
  poll->start(50);
#else
  auto *notifier =
      new QSocketNotifier(STDIN_FILENO, QSocketNotifier::Read, this);
  connect(notifier, &QSocketNotifier::activated, this, &Channel::readPipe);
#endif
  send({{"kind", browser::Ready}, {"version", browser::Version}, {"sync", 1}});
}
void Channel::readPipe() {
  char data[4096];
#ifdef Q_OS_WIN
  HANDLE pipe = GetStdHandle(STD_INPUT_HANDLE);
  DWORD available = 0, n = 0;
  if (!PeekNamedPipe(pipe, nullptr, 0, nullptr, &available, nullptr)) {
    QCoreApplication::quit();
    return;
  }
  if (!available)
    return;
  if (!ReadFile(pipe, data, sizeof(data), &n, nullptr))
    n = 0;
#else
  auto n = ::read(STDIN_FILENO, data, sizeof(data));
  if (n < 0 && errno == EINTR)
    return;
#endif
  if (n <= 0) {
    QCoreApplication::quit();
    return;
  }
  buffer.append(data, n);
  while (buffer.contains('\n')) {
    const auto end = buffer.indexOf('\n');
    const auto obj = QJsonDocument::fromJson(buffer.left(end)).object();
    if (obj.isEmpty() || end >= browser::Limit) {
      QCoreApplication::quit();
      return;
    }
    buffer.remove(0, end + 1);
    emit received(obj);
  }
  if (buffer.size() >= browser::Limit)
    QCoreApplication::quit();
}
void Channel::send(const QJsonObject &message) {
  const auto bytes =
      QJsonDocument(message).toJson(QJsonDocument::Compact) + '\n';
  if (bytes.size() > browser::Limit ||
      std::fwrite(bytes.data(), 1, size_t(bytes.size()), stdout) !=
          size_t(bytes.size()) ||
      std::fflush(stdout) != 0)
    QCoreApplication::quit();
}
