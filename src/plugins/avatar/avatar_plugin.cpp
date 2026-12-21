#include "avatar_plugin.h"
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <limits>

namespace {
constexpr int frameSize = 4096;

QString executable() {
  return QDir::homePath() +
         "/Applications/Pini Avatar.app/Contents/MacOS/PiniAvatar";
}
bool installed() {
  const QFileInfo file(executable());
  return file.isFile() && file.isExecutable() &&
         file.canonicalFilePath() == file.absoluteFilePath();
}
} // namespace

AvatarPlugin::AvatarPlugin(QObject *parent) : QObject(parent) {
  refresh();
  for (auto *timer : {&startup, &drain, &shutdown})
    timer->setSingleShot(true);
  connect(&startup, &QTimer::timeout, this, [this] {
    fault = true;
    stop();
  });
  connect(&shutdown, &QTimer::timeout, &child, &QProcess::kill);
  connect(&drain, &QTimer::timeout, this, &AvatarPlugin::flush);
  connect(&child, &QProcess::readyReadStandardOutput, this,
          &AvatarPlugin::receive);
  connect(&child, &QProcess::bytesWritten, this, [this] {
    if (!snapshot.isEmpty() && !drain.isActive())
      drain.start(16);
  });
  connect(&child, &QProcess::errorOccurred, this,
          [this](QProcess::ProcessError e) {
            if (e == QProcess::FailedToStart) {
              startup.stop();
              change(Failed);
            }
          });
  connect(&child, &QProcess::finished, this,
          [this](int code, QProcess::ExitStatus exit) {
            startup.stop();
            shutdown.stop();
            drain.stop();
            input.clear();
            snapshot.clear();
            display = Hidden;
            change(!fault && (stopping ||
                              (code == 0 && exit == QProcess::NormalExit))
                       ? Disabled
                       : Failed);
          });
}
AvatarPlugin::~AvatarPlugin() {
  if (child.state() != QProcess::NotRunning) {
    child.closeWriteChannel();
    if (!child.waitForFinished(350)) {
      child.kill();
      child.waitForFinished(350);
    }
  }
}
void AvatarPlugin::change(State next) {
  status = next;
  emit changed();
}
void AvatarPlugin::refresh() {
  if (child.state() != QProcess::NotRunning)
    return;
  if (!installed())
    change(Missing);
  else if (status == Missing)
    change(Available);
}
void AvatarPlugin::start() {
  if (child.state() != QProcess::NotRunning || status == Changing)
    return;
  if (!installed()) {
    change(Missing);
    return;
  }
  // 只允许固定安装位置，子进程不继承模型凭据、项目工作目录或代理配置。
  QProcessEnvironment env;
  for (const auto key : {"HOME", "TMPDIR", "LANG", "USER"})
    if (qEnvironmentVariableIsSet(key))
      env.insert(key, qEnvironmentVariable(key));
  child.setProcessEnvironment(env);
  child.setWorkingDirectory(QFileInfo(executable()).absolutePath());
  child.setStandardErrorFile(QProcess::nullDevice());
  stopping = fault = false;
  display = Pinned;
  location = {};
  selected = total = 0;
  change(Changing);
  startup.start(10000);
  child.start(executable(), {"--pini-ipc"});
}
void AvatarPlugin::stop() {
  if (stopping || child.state() == QProcess::NotRunning)
    return;
  stopping = true;
  startup.stop();
  drain.stop();
  snapshot.clear();
  change(Changing);
  child.closeWriteChannel();
  shutdown.start(1500);
}
void AvatarPlugin::receive() {
  input += child.readAllStandardOutput();
  if (input.size() > 2048) {
    fault = true;
    stop();
    return;
  }
  while (input.contains('\n')) {
    const auto line = input.left(input.indexOf('\n'));
    input.remove(0, line.size() + 1);
    if (stopping)
      continue;
    // 回执只影响本地显示，绝不映射成通用桌面或业务命令。
    if (line == "READY 1" && startup.isActive()) {
      startup.stop();
      change(Running);
      send();
    } else if (line == "HIDE" && status == Running)
      present(Hidden);
    else if (status == Running && display == Team && selected && ticket &&
             line == QByteArray("OPEN ") + QByteArray::number(ticket)) {
      // 回执只接受当前快照序号，不信任子进程传来的路径、命令或业务标识。
      emit locate(currentBatch, currentMember, scope);
    } else if (line == "NEXT" && status == Running)
      present(Team);
    else if (line == "PREV" && status == Running) {
      selected = selected == 0 ? total : selected - 1;
      display = selected ? Team : Pinned;
      emit changed();
      send();
    } else if (line == "PIN" && status == Running)
      present(Pinned);
  }
}
void AvatarPlugin::present(int mode, QPointF point) {
  if (status != Running || mode < Hidden || mode > Dragging)
    return;
  // 角色切换仅改变桌面选择，不修改员工绑定或派发任务。
  if (mode == Team) {
    selected = (selected + 1) % (total + 1);
    if (!selected)
      mode = Pinned;
  } else if (mode != Dragging)
    selected = 0;
  location = point;
  if (display != mode) {
    display = Mode(mode);
    emit changed();
  }
  send();
}
void AvatarPlugin::send() {
  if (status != Running)
    return;
  // 由 QML 在状态变化时投递当前快照，位置更新只重用已经过滤的数据。
  emit projectionRequested();
}
void AvatarPlugin::update(int pose, const QVariantList &members, bool motion,
                          const QString &batch, const QRect &bounds) {
  if (status != Running)
    return;
  total = int(members.size());
  if (selected > total)
    selected = 0;
  // 只发送当前可见角色，其他成员和业务标识留在桌面侧。
  const auto row = selected ? members[selected - 1].toMap() : QVariantMap{};
  const int action = selected ? row.value("pose").toInt() : pose;
  if (action < 0 || action > 6)
    return;
  // 仅传进程内序号。切换批次或同一位置换人时，历史完成状态不触发庆祝。
  const auto member = row.value("member").toString();
  if (currentBatch != batch || currentMember != member) {
    currentBatch = batch;
    currentMember = member;
    projection =
        projection == std::numeric_limits<int>::max() ? 1 : projection + 1;
  }
  const auto nextScope = row.value("scope").toString();
  if (scope != nextScope || !ticket) {
    scope = nextScope;
    emit changed();
    ticket = ticket == std::numeric_limits<int>::max() ? 1 : ticket + 1;
  }
  QJsonObject data{{"v", 1},
                   {"projection", batch.isEmpty() ? 0 : projection},
                   {"mode", int(display)},
                   {"ticket", selected ? ticket : 0},
                   {"job", row.value("job").toInt()},
                   {"left", bounds.x()},
                   {"top", bounds.y()},
                   {"width", bounds.width()},
                   {"height", bounds.height()},
                   {"x", qRound(location.x())},
                   {"y", qRound(location.y())},
                   {"motion", motion},
                   {"pose", action},
                   {"total", total},
                   {"slot", selected},
                   {"name", row.value("name").toString().left(16)},
                   {"count", row.value("count").toInt()}};
  snapshot = QJsonDocument(data).toJson(QJsonDocument::Compact);
  if (snapshot.size() > frameSize) {
    fault = true;
    stop();
    return;
  }
  snapshot = snapshot.leftJustified(frameSize, ' ');
  if (!drain.isActive())
    drain.start(16);
}
void AvatarPlugin::flush() {
  if (status != Running || snapshot.isEmpty() || child.bytesToWrite())
    return;
  const auto frame = snapshot;
  snapshot.clear();
  if (child.write(frame) != frameSize) {
    fault = true;
    stop();
  }
}
