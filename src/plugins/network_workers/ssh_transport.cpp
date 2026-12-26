#include "ssh_transport.h"
#include <QFileInfo>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTimer>
#include <memory>
namespace exagent::mesh {
namespace {
const char *Bridge = R"PY(import json,pathlib,subprocess,sys
try:
 raw=sys.stdin.buffer.readline(131073)
 if len(raw)>131072:raise ValueError('请求超过容量')
 p=json.loads(raw)
 if p['method'] not in ['mesh.capabilities','mesh.receive','mesh.status','mesh.ack']:raise ValueError('接口不可用')
 if not pathlib.Path(p['program']).is_absolute() or not pathlib.Path(p['endpoint']).is_absolute():raise ValueError('远端路径必须为绝对路径')
 # 独立 pini 直接接收方法名，旧宿主仍需 control。只调用一次，避免派发结果不明时重放。
 cmd=[p['program']]
 if pathlib.Path(p['program']).name.lower() not in ('pini','pini.exe'):cmd.append('control')
 # 派发令牌和任务正文只走标准输入，避免出现在子进程参数中。
 r=subprocess.run(cmd+['--endpoint',p['endpoint'],p['method'],'--stdin'],input=json.dumps(p['params'],ensure_ascii=False).encode('utf-8'),capture_output=True,timeout=15)
 if len(r.stdout)>262144:raise ValueError('响应超过容量')
 value=json.loads(r.stdout)
 sys.stdout.write(json.dumps(value,ensure_ascii=True))
except Exception:
 sys.stdout.write(json.dumps({'ok':False,'error':'远端协作接口不可用或结果未确认。'},ensure_ascii=True))
)PY";
}
SshTransport::~SshTransport() {
  for (auto p : m_processes.keys()) {
    disconnect(p, nullptr, this, nullptr);
    p->kill();
    p->waitForFinished(500);
  }
}
void SshTransport::call(const QJsonObject &host, const QString &method,
                        const QJsonObject &params, Callback done) {
  const auto alias = host["alias"].toString(),
             config = host["config"].toString();
  if (!QRegularExpression("^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$")
           .match(alias)
           .hasMatch() ||
      (!config.isEmpty() &&
       (!QFileInfo(config).isAbsolute() || !QFileInfo(config).isFile()))) {
    done({}, QStringLiteral("SSH主机配置无效。"));
    return;
  }
  auto program = QStandardPaths::findExecutable("ssh");
  if (program.isEmpty()) {
    done({}, QStringLiteral("未找到OpenSSH客户端。"));
    return;
  }
  QJsonObject packet{{"program", host["program"]},
                     {"endpoint", host["endpoint"]},
                     {"method", method},
                     {"params", params}};
  auto bytes = QJsonDocument(packet).toJson(QJsonDocument::Compact) + '\n';
  if (bytes.size() > 131072) {
    done({}, QStringLiteral("协作请求超过128 KiB。"));
    return;
  }
  auto p = new QProcess(this);
  m_processes.insert(p, true);
  QStringList args;
  if (!config.isEmpty())
    args << "-F" << config;
  args << "-o"
       << "BatchMode=yes"
       << "-o"
       << "StrictHostKeyChecking=yes"
       << "-o"
       << "ForwardAgent=no"
       << "-o"
       << "ClearAllForwardings=yes"
       << "-o"
       << "RequestTTY=no"
       << "-o"
       << "ControlMaster=no"
       << "-o"
       << "ControlPath=none"
       << "-o"
       << "ConnectTimeout=5"
       << "-o"
       << "ServerAliveInterval=5"
       << "-o"
       << "ServerAliveCountMax=1" << alias;
  QString script = QString::fromUtf8(Bridge);
  script.replace('\'', "'\\''");
  args << "python3 -c '" + script + "'";
  auto output = std::make_shared<QByteArray>();
  auto completed = std::make_shared<bool>(false);
  auto finish = [this, p, output, completed, done](QString error) {
    if (*completed)
      return;
    *completed = true;
    m_processes.remove(p);
    p->deleteLater();
    auto object = QJsonDocument::fromJson(*output).object();
    if (error.isEmpty() &&
        (p->exitCode() != 0 || p->exitStatus() != QProcess::NormalExit))
      error = QStringLiteral("SSH连接中断，协作状态待核对。");
    if (error.isEmpty() && object["ok"] != true) {
      auto failure = object.value("error");
      error = failure.isObject()
                  ? failure.toObject().value("message").toString()
                  : failure.toString();
      if (error.isEmpty())
        error = QStringLiteral("远端协作请求未获确认。");
    }
    if (error.isEmpty() && !object.value("result").isObject())
      error = QStringLiteral("远端协作响应格式无效。");
    done(object.value("result").toObject(), error);
  };
  connect(p, &QProcess::readyReadStandardOutput, this, [p, output, finish] {
    *output += p->readAllStandardOutput();
    if (output->size() > 512 * 1024) {
      p->kill();
      finish(QStringLiteral("协作响应超过512 KiB。"));
    }
  });
  connect(p, &QProcess::readyReadStandardError, this,
          [p] { p->readAllStandardError(); });
  connect(p, &QProcess::errorOccurred, this,
          [finish](QProcess::ProcessError error) {
            if (error == QProcess::FailedToStart)
              finish(QStringLiteral("SSH协作进程无法启动。"));
          });
  connect(p, &QProcess::finished, this, [p, output, finish] {
    *output += p->readAllStandardOutput();
    finish(output->size() > 512 * 1024 ? QStringLiteral("协作响应超过512 KiB。")
                                       : QString{});
  });
  QTimer::singleShot(20000, p, [p, finish] {
    if (p->state() != QProcess::NotRunning) {
      p->kill();
      finish(QStringLiteral("SSH协作请求超时，任务结果待核对。"));
    }
  });
  p->setProgram(program);
  p->setArguments(args);
  p->start();
  p->write(bytes);
  p->closeWriteChannel();
}
} // namespace exagent::mesh
