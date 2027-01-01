#include "agent_browser_plugin.h"
#include "../../../apps/pini-agent-browser/protocol.h"
#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QProcessEnvironment>

namespace {
#ifdef Q_OS_MACOS
QString browserBundle() {
  // 专用版只接受签名包内的固定插件。缺失时不从用户目录寻找另一个版本。
  const QDir bin(QCoreApplication::applicationDirPath());
  if (bin.path().endsWith("/PiniBrowserDesktop.app/Contents/MacOS"))
    return QDir::cleanPath(bin.filePath("../PlugIns/PiniAgentBrowser.app"));
  return QDir::homePath() + "/Applications/PiniAgentBrowser.app";
}
#endif
QString executable() {
#ifdef Q_OS_MACOS
  return browserBundle() + "/Contents/MacOS/PiniAgentBrowser";
#elif defined(Q_OS_WIN)
  return QDir::fromNativeSeparators(qEnvironmentVariable(
             "LOCALAPPDATA", QDir::homePath() + "/AppData/Local")) +
         "/Pini/Plugins/PiniAgentBrowser/PiniAgentBrowser.exe";
#else
  return QDir::homePath() + "/.local/lib/pini/PiniAgentBrowser";
#endif
}
QVariantMap scope(QObject *chat) {
  QVariantMap info;
  if (chat && chat->metaObject()->indexOfMethod("browserContext()") >= 0)
    QMetaObject::invokeMethod(chat, "browserContext", Qt::DirectConnection,
                              Q_RETURN_ARG(QVariantMap, info));
  return info;
}
bool installed() {
  const QFileInfo file(executable());
  return file.isFile() && file.isExecutable() &&
         file.canonicalFilePath() == file.absoluteFilePath();
}
} // namespace
AgentBrowserPlugin::AgentBrowserPlugin(QObject *parent) : QObject(parent) {
  syncTimer.setSingleShot(true);
  snapshotExpiry.setSingleShot(true);
  connect(&syncTimer, &QTimer::timeout, this, [this] {
    if (status != Running || stopping || !chat)
      return;
    const auto fresh = scope(chat);
    if (fresh != context) {
      // 会话变化关闭临时窗口。同会话切换账号或权限只废弃原建议。
      if (fresh.isEmpty() || fresh["session"] != context["session"] ||
          fresh["workspace"] != context["workspace"] ||
          fresh["project"] != context["project"] || !supportsSync) {
        stop();
        return;
      }
      context = fresh;
      forget();
      present(false);
      return;
    }
    if (supportsSync && !snapshot.isEmpty())
      synchronize(false);
  });
  connect(&snapshotExpiry, &QTimer::timeout, this, [this] { forget(); });
  startup.setSingleShot(true);
  shutdown.setSingleShot(true);
  connect(&startup, &QTimer::timeout, this,
          [this] { fail(QStringLiteral("浏览器未响应，请检查插件版本。")); });
  connect(&shutdown, &QTimer::timeout, &child, &QProcess::kill);
  connect(&child, &QProcess::readyReadStandardOutput, this,
          &AgentBrowserPlugin::receive);
  connect(&child, &QProcess::errorOccurred, this,
          [this](QProcess::ProcessError error) {
            if (error == QProcess::FailedToStart) {
              startup.stop();
              detach();
              change(Failed, QStringLiteral("浏览器启动失败，请检查安装。"));
            }
          });
  connect(
      &child, &QProcess::finished, this,
      [this](int code, QProcess::ExitStatus exit) {
        startup.stop();
        shutdown.stop();
        detach();
        input.clear();
        forget();
        const bool ok =
            stopping ||
            (code == 0 && exit == QProcess::NormalExit && status == Running);
        stopping = false;
        if (!problem.isEmpty() || !ok)
          change(Failed, problem.isEmpty()
                             ? QStringLiteral("浏览器已意外退出，未重试操作。")
                             : problem);
        else
          change(Disabled);
      });
  refresh();
}
AgentBrowserPlugin::~AgentBrowserPlugin() {
  child.disconnect(this);
  if (child.state() != QProcess::NotRunning) {
    child.closeWriteChannel();
    if (!child.waitForFinished(500)) {
      child.kill();
      child.waitForFinished(500);
    }
  }
}
QString AgentBrowserPlugin::installPath() const {
#ifdef Q_OS_MACOS
  return browserBundle();
#else
  return QDir::toNativeSeparators(executable());
#endif
}
void AgentBrowserPlugin::refresh() {
  if (child.state() != QProcess::NotRunning)
    return;
  if (!installed())
    change(Missing, QStringLiteral("请先安装独立的 PiniAgentBrowser 应用。"));
  else if (status == Missing)
    change(Available);
}
void AgentBrowserPlugin::change(State next, const QString &reason) {
  if (status == next && problem == reason)
    return;
  status = next;
  problem = reason;
  emit changed();
}
bool AgentBrowserPlugin::bound() const {
  return chat && !context.isEmpty() && scope(chat) == context;
}
void AgentBrowserPlugin::recheck() {
  if (!chat || stopping)
    return;
  if (!bound())
    stop();
  else
    scheduleSync();
}
void AgentBrowserPlugin::scheduleSync() {
  // 高频流式输出只合并到同一空闲窗口，不轮询后台，也不触发执行。
  if (status == Running && !stopping && supportsSync)
    syncTimer.start(180);
}
void AgentBrowserPlugin::present(bool raise) {
  const int mode = context.value("mode").toInt();
  send({{"kind", browser::Present},
        {"session", mode == browser::Manual ? 0 : 1},
        {"mode", mode},
        {"access", context.value("access").toInt()},
        {"sync", supportsSync ? 1 : 0},
        {"raise", raise ? 1 : 0}});
}
void AgentBrowserPlugin::start(QObject *target) {
  if (status == Running && bound()) {
    send({{"kind", browser::Present}});
    return;
  }
  if (child.state() != QProcess::NotRunning || status == Changing)
    return;
  if (!installed()) {
    refresh();
    return;
  }
  const auto fresh = scope(target);
  if (fresh.isEmpty() ||
      target->metaObject()->indexOfMethod(
          "prepareBrowserDraft(QVariantMap,QString)") < 0 ||
      target->metaObject()->indexOfMethod(
          "browserDraftReply(QVariantMap,QString)") < 0) {
    change(Failed, QStringLiteral("未找到兼容的会话接口，请确认当前会话可写，并"
                                  "使用配套的新工作台后台。"));
    return;
  }
  detach();
  chat = target;
  context = fresh;
  agent = chat->property("agent").value<QObject *>();
  if (agent)
    connect(agent, SIGNAL(changed()), this, SLOT(scheduleSync()));
  connect(chat, SIGNAL(draftChanged()), this, SLOT(scheduleSync()));
  connect(chat, SIGNAL(conversationRowChanged(QString, QString)), this,
          SLOT(scheduleSync()));
  // 桌面控制器是运行时生成的副本，信号由现有桌面通道暴露。
  connect(chat, SIGNAL(sessionChanged()), this, SLOT(recheck()));
  connect(chat, SIGNAL(workspaceChanged()), this, SLOT(recheck()));
  connect(chat, &QObject::destroyed, this, &AgentBrowserPlugin::stop);
  // 工作区、账号、模型密钥和外部调试选项不放入子进程环境。切换会话终止整个临时配置。
  QProcessEnvironment env;
  for (const auto key :
       {"HOME", "TMPDIR", "TEMP", "TMP", "SystemRoot", "USERPROFILE", "LANG",
        "USER", "DISPLAY", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR", "XAUTHORITY",
        "LOCALAPPDATA"})
    if (qEnvironmentVariableIsSet(key))
      env.insert(key, qEnvironmentVariable(key));
  child.setProcessEnvironment(env);
  child.setWorkingDirectory(QFileInfo(executable()).absolutePath());
  child.setStandardErrorFile(QProcess::nullDevice());
  stopping = false;
  input.clear();
  forget();
  change(Changing);
  startup.start(15000);
  child.start(executable(), {"--pini-ipc"});
}
void AgentBrowserPlugin::detach() {
  syncTimer.stop();
  if (agent)
    agent->disconnect(this);
  agent.clear();
  supportsSync = false;
  if (chat)
    chat->disconnect(this);
  chat.clear();
  context.clear();
}
void AgentBrowserPlugin::forget() {
  snapshotExpiry.stop();
  lastPhase = 0;
  snapshot.clear();
  approved.clear();
  request.clear();
  currentMessage.clear();
  reviewed = {};
  itemCount = 0;
}
void AgentBrowserPlugin::fail(const QString &reason) {
  qWarning() << "Agent 浏览器通信已停止" << reason;
  problem = reason;
  stop();
}
void AgentBrowserPlugin::stop() {
  if (stopping || child.state() == QProcess::NotRunning)
    return;
  stopping = true;
  startup.stop();
  forget();
  change(Changing, problem);
  child.closeWriteChannel();
  shutdown.start(2000);
}
void AgentBrowserPlugin::send(const QJsonObject &msg) {
  if (stopping || status != Running)
    return;
  const auto line = QJsonDocument(msg).toJson(QJsonDocument::Compact) + '\n';
  if (line.size() > browser::Limit || child.bytesToWrite() > browser::Limit ||
      child.write(line) != line.size())
    fail(QStringLiteral("浏览器通道不可用。"));
}
void AgentBrowserPlugin::receive() {
  input += child.readAllStandardOutput();
  if (input.size() > browser::Limit * 2) {
    fail(QStringLiteral("浏览器消息过长。"));
    return;
  }
  while (input.contains('\n')) {
    const auto size = input.indexOf('\n');
    const auto message = QJsonDocument::fromJson(input.left(size)).object();
    input.remove(0, size + 1);
    if (stopping || !bound()) {
      stop();
      return;
    }
    if (size > browser::Limit || message.isEmpty()) {
      fail(QStringLiteral("浏览器消息无效。"));
      return;
    }
    if (startup.isActive() && message["kind"] == browser::Ready &&
        message["version"] == browser::Version) {
      startup.stop();
      supportsSync = message["sync"].toInt() == 1;
      change(Running);
      present(true);
    } else if (status == Running)
      handle(message);
    else {
      fail(QStringLiteral("浏览器版本不匹配。"));
      return;
    }
  }
}
// 只取当前快照所属用户回合的一条最终回复。工具输出和网页文字均无权直接成为指令。
QJsonObject AgentBrowserPlugin::proposal(QString *message, int *phase) const {
  *phase = browser::Changed;
  if (!chat || snapshot.isEmpty() || !snapshotExpiry.isActive())
    return {};
  QVariantMap reply;
  if (!QMetaObject::invokeMethod(
          chat, "browserDraftReply", Qt::DirectConnection,
          Q_RETURN_ARG(QVariantMap, reply), Q_ARG(QVariantMap, context),
          Q_ARG(QString, request)) ||
      reply.isEmpty())
    return {};
  *phase = reply.value("phase", browser::Changed).toInt();
  if (*phase != browser::Answered)
    return {};
  *phase = browser::InvalidAnswer;
  auto text = reply.value("content").toString().trimmed();
  if (text.startsWith("\x60\x60\x60json\n") && text.endsWith("\n\x60\x60\x60"))
    text = text.mid(8, text.size() - 12);
  const auto action = QJsonDocument::fromJson(text.toUtf8()).object();
  if (!browser::validAction(action, snapshot, itemCount) ||
      (action["ref"].toInt() != 0 && !approved.contains(action["ref"].toInt())))
    return {};
  *message = reply.value("message").toString();
  if (message->isEmpty())
    return {};
  *phase = browser::Answered;
  return action;
}
void AgentBrowserPlugin::synchronize(bool manual) {
  if (snapshot.isEmpty())
    return;
  int phase = 0;
  QString turn;
  const auto action = proposal(&turn, &phase);
  // 预览一旦出现，替换回复必须从新快照开始，不能静默换成第二个动作。
  if (!currentMessage.isEmpty() &&
      (turn != currentMessage || reviewed != action)) {
    send({{"kind", browser::Discard}, {"snapshot", snapshot}});
    forget();
    return;
  }
  if (!manual && lastPhase == phase)
    return;
  lastPhase = phase;
  if (!action.isEmpty()) {
    reviewed = action;
    currentMessage = turn;
    send({{"kind", browser::Proposal},
          {"snapshot", snapshot},
          {"step", action}});
  } else if (supportsSync) {
    send({{"kind", browser::Progress},
          {"snapshot", snapshot},
          {"phase", phase}});
  } else {
    send(
        {{"kind", browser::Rejected},
         {"snapshot", snapshot},
         {"reason", QStringLiteral("未找到本轮有效建议，请核对会话和回复。")}});
  }
}
void AgentBrowserPlugin::handle(const QJsonObject &msg) {
  const int kind = msg["kind"].toInt(-1);
  const auto id = msg["snapshot"].toString();
  auto reject = [&](const QString &why) {
    send({{"kind", browser::Rejected}, {"snapshot", id}, {"reason", why}});
  };
  if (kind == browser::FocusChat && supportsSync &&
      context.value("mode").toInt() != browser::Manual) {
    emit draftPrepared();
    return;
  }
  if (!browser::validId(id) || context.value("mode").toInt() == browser::Manual)
    return;
  if (kind == browser::Discard) {
    if (id == snapshot)
      forget();
    return;
  }
  if (kind == browser::Share) {
    const QString text = msg["draft"].toString();
    const int count = msg["count"].toInt(-1);
    if (text.size() > 8192 || count < 0 || count > browser::MaxItems ||
        !text.startsWith("[Pini Browser " + id + "]\n") ||
        !snapshot.isEmpty() || !msg["refs"].isArray()) {
      reject(QStringLiteral("快照已失效，请重新读取。"));
      return;
    }
    QSet<int> refs;
    for (const auto value : msg["refs"].toArray()) {
      const int ref = value.toInt(-1);
      if (ref < 1 || ref > count || refs.contains(ref)) {
        reject(QStringLiteral("选择的控件无效。"));
        return;
      }
      refs.insert(ref);
    }
    // 仅写已预览的空草稿，发送沿用会话原有权限和流程。
    bool saved = false;
    if (!QMetaObject::invokeMethod(
            chat, "prepareBrowserDraft", Qt::DirectConnection,
            Q_RETURN_ARG(bool, saved), Q_ARG(QVariantMap, context),
            Q_ARG(QString, text)) ||
        !saved || !bound()) {
      reject(QStringLiteral("无法写入，请检查会话、原草稿和运行状态。"));
      return;
    }
    approved = refs;
    snapshot = id;
    request = text;
    itemCount = count;
    snapshotExpiry.start(300000);
    if (supportsSync && msg.value("excerpt").toInt() == 1)
      forget();
    else
      scheduleSync();
    send({{"kind", browser::Shared}, {"snapshot", id}});
    emit draftPrepared();
    return;
  }
  if (id != snapshot ||
      (kind != browser::ReadProposal && kind != browser::Verify)) {
    reject(QStringLiteral("快照已失效，请重新读取。"));
    return;
  }
  if (kind == browser::ReadProposal) {
    synchronize(true);
    return;
  }
  QString turn;
  int phase = 0;
  const auto action = proposal(&turn, &phase);
  if (action.isEmpty()) {
    forget();
    reject(QStringLiteral("最近回复已变化，本次授权已作废。"));
    return;
  }
  // 最后一次核对后立即消费授权，断线或回执丢失均不得重新执行。
  if (currentMessage != turn || reviewed != action ||
      msg["step"].toObject() != action) {
    forget();
    reject(QStringLiteral("最近回复已变化，请重新预览。"));
    return;
  }
  forget();
  send({{"kind", browser::Permit}, {"snapshot", id}, {"step", action}});
}
