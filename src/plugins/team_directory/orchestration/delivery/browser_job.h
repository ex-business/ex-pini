#pragma once
#include "local_web.h"
#include "browser_driver.h"
#include <QProcess>
#include <QDir>
#include <QTimer>

namespace exagent::teams::delivery::web {
struct Observation { QJsonObject result; QString error; };
inline QString nodePath() {
  for (auto path:{"/opt/homebrew/bin/node","/usr/local/bin/node","/usr/bin/node"})
    if (QFileInfo(path).isExecutable()) return path;
  return {};
}
inline QString chromePath() {
  for (auto path:{"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome","/usr/bin/google-chrome","/usr/bin/chromium"})
    if (QFileInfo(path).isExecutable()) return path;
  return {};
}
// 调度锁外启动，子进程只接受冻结文件和有限界面动作。结果以宿主管道返回的摘要为准，不能捡取工作区的旧报告。
inline Observation observe(QObject *owner,const QJsonObject &run,const QJsonObject &task,const QJsonObject &dev) {
  const auto id=task["id"].toString(), key="local-web-"+id;
  const auto cwd=run["localWeb"].toObject()["root"].toString();
  const auto files=dev["deliveryFiles"].toObject();
  const auto entry=folder(run)+"/index.html";
  auto *job=owner->findChild<QProcess*>(key,Qt::FindDirectChildrenOnly);
  if (job && job->state()!=QProcess::NotRunning) return {};
  if (job) {
    job->deleteLater();
    const auto result=QJsonDocument::fromJson(job->readAllStandardOutput()).object();
    const auto prefix=job->property("prefix").toString();
    if (job->exitStatus()!=QProcess::NormalExit || job->exitCode()!=0 || result.size()!=4 ||
        result["record"]!=prefix+".json" || result["screenshot"]!=prefix+".png" ||
        !orchestration::browserProofMatches(cwd,result,files,{entry},orchestration::ProofUse::Capture)) {
      const auto detail=QString::fromUtf8(job->readAllStandardError()).trimmed().left(180);
      return {{},QStringLiteral("宿主取证未通过，已保留本次记录。")+detail};
    }
    return {result,{}};
  }
  auto body=task==dev ? receipt(dev) : QJsonDocument::fromJson(task["result"].toString().trimmed().toUtf8()).object();
  const auto actions=body["actions"].toArray();
  bool interactive=false;
  for (const auto &item:actions) {
    const auto a=item.toArray();
    if (a.isEmpty() || a.size()>3 || QJsonDocument(a).toJson(QJsonDocument::Compact).size()>350)
      return {{},QStringLiteral("浏览器操作格式无效。")};
    const auto op=a.first().toString();
    if (op=="click" || op=="key" || op=="drag" || op=="play") interactive=true;
  }
  if (!interactive || actions.size()>40 || !files.contains(entry) || nodePath().isEmpty() || chromePath().isEmpty())
    return {{},QStringLiteral("请检查入口、浏览器环境和操作计划。")};
  const auto prefix=folder(run)+"/evidence/"+id+"-"+uuid().left(8);
  const QJsonObject input{{"root",cwd},{"folder",folder(run)},{"prefix",prefix},{"files",files},
                          {"actions",actions},{"chrome",chromePath()}};
  job=new QProcess(owner);
  job->setObjectName(key);
  job->setProperty("prefix",prefix);
  job->setWorkingDirectory(QDir::tempPath());
  QProcessEnvironment env;
  for (auto name:{"HOME","LANG","TMPDIR","USER"}) if(qEnvironmentVariableIsSet(name))
    env.insert(name,qEnvironmentVariable(name));
  env.insert("PATH","/usr/bin:/bin");
  job->setProcessEnvironment(env);
  job->start(nodePath(),{"-e",QString::fromUtf8(browserDriver)});
  job->write(QJsonDocument(input).toJson(QJsonDocument::Compact));
  job->closeWriteChannel();
  QTimer::singleShot(135000,job,[job] { if(job->state()!=QProcess::NotRunning) job->kill(); });
  qInfo()<<"开始隔离浏览器实测，批次、任务"<<run["id"]<<id;
  return {};
}
}
