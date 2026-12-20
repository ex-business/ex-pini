#pragma once
#include "plugins/workbench_control/control_cli.h"
#include <QCborValue>
#include <QDeadlineTimer>
#include <QLocalSocket>
#include <QVariant>
#include <QtEndian>

namespace exagent::runtime::desktop {
using Map = QVariantMap;
using List = QVariantList;
enum Op {
  Describe = 1,
  Read,
  Write,
  Invoke,
  Rows,
  Selection,
  Notify,
  ModelChange,
  Panel,
  Register,
  DesktopCall,
  DesktopReply,
  Editor
};
inline QString descriptor() { return control::descriptorPath() + ".desktop"; }
constexpr qsizetype limit = 64 * 1024 * 1024;
// 独立于对外 CLI 的本机私有通道。帧内只传值，禁止反序列化任意 C++
// 类型和对象地址。
inline bool send(QLocalSocket &s, const List &message) {
  auto bytes = QCborValue::fromVariant(message).toCbor();
  if (bytes.size() > limit || s.bytesToWrite() > limit ||
      s.state() != QLocalSocket::ConnectedState) {
    s.abort();
    return false;
  }
  const auto n = qToBigEndian(quint32(bytes.size()));
  return s.write(reinterpret_cast<const char *>(&n), 4) == 4 &&
         s.write(bytes) == bytes.size();
}
inline List take(QLocalSocket &s) {
  if (s.bytesAvailable() < 4)
    return {};
  const auto n = qFromBigEndian<quint32>(s.peek(4).constData());
  if (!n || n > limit) {
    s.abort();
    return {};
  }
  if (s.bytesAvailable() < 4 + n)
    return {};
  s.skip(4);
  QCborParserError err;
  auto packet = QCborValue::fromCbor(s.read(n), &err).toVariant().toList();
  if (err.error != QCborError::NoError || packet.isEmpty()) {
    s.abort();
    return {};
  }
  return packet;
}
} // namespace exagent::runtime::desktop
