#pragma once
#include "local_web.h"
#include "browser_driver.h"
#include <QProcess>
#include <QDir>
#include <QTimer>

namespace exagent::teams::delivery::web {
struct Observation { QJsonObject result; QString error; bool invalidPlan = false; };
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
inline Observation observe(QObject *owner,const QJsonObject &root,const QJsonObject &run,const QJsonObject &task,const QJsonObject &dev) {
  const auto id=task["id"].toString(), key="local-web-"+id;
  const auto cwd=run["localWeb"].toObject()["root"].toString();
  const auto files=dev["deliveryFiles"].toObject();
  const auto entry=folder(run)+"/index.html";
  auto *job=owner->findChild<QProcess*>(key,Qt::FindDirectChildrenOnly);
  if (job && job->state()!=QProcess::NotRunning) return {};
  if(job) job->deleteLater();
  const auto plan=prepareCapture(root,run,task,dev);
  if (!plan.issue.isEmpty()) return {{},plan.issue,true};
  if (!files.contains(entry) || nodePath().isEmpty() || chromePath().isEmpty())
    return {{},QStringLiteral("请检查入口及浏览器环境。")};
  const bool grouped=!plan.required.isEmpty();
  QJsonArray rows;
  QString base=folder(run)+"/evidence/"+id+"-"+uuid().left(8);
  if (job) {
    // 每组重算权限和补验范围，前置证明被替换时不能拼接两套计划。
    if(job->property("previous").toJsonObject()!=plan.previous || job->property("required").toJsonArray()!=plan.required)
      return {{},QStringLiteral("取证范围已变化，停止合并本轮记录。")};
    const auto result=QJsonDocument::fromJson(job->readAllStandardOutput()).object();
    base=job->property("base").toString();
    rows=job->property("rows").toJsonArray();
    const bool finalIndex=grouped && rows.size()+1==plan.scenes.size();
    const auto prefix=job->property("prefix").toString();
    if (job->exitStatus()!=QProcess::NormalExit || job->exitCode()!=0 || result.size()!=4 ||
        result["record"]!=(finalIndex?base+"-index.json":prefix+".json") ||
        result["screenshot"]!=(finalIndex?base+"-1.png":prefix+".png") ||
        !orchestration::browserProofMatches(cwd,result,files,{entry},orchestration::ProofUse::Capture)) {
      const auto detail=QString::fromUtf8(job->readAllStandardError()).trimmed().left(180);
      return {{},QStringLiteral("宿主取证第 %1 组未通过，已保留本次记录。").arg(rows.size()+1)+detail};
    }
    if (!grouped || finalIndex) return {result,{}};
    rows.append(result);
  }
  // 一组一个隔离浏览器。每次调度重新核权，只有最后一组成功落盘后才发布整轮索引。
  const int index=rows.size();
  const auto prefix=grouped?base+"-"+QString::number(index+1):base;
  const auto actions=plan.scenes.at(index).toObject()["actions"].toArray();
  QJsonObject input{{"root",cwd},{"folder",folder(run)},{"prefix",prefix},{"files",files},
                    {"actions",actions},{"chrome",chromePath()}};
  if (grouped && index+1==plan.scenes.size()) {
    input["manifest"]=QJsonObject{{"format",2},{"base",base},{"task",id},{"developer",dev["id"]},
      {"entry",entry},{"assets",files},{"required",plan.required},{"estimateMs",plan.total},
      {"groups",plan.scenes},{"previous",plan.previous}};
    input["rows"]=rows;
  }
  job=new QProcess(owner);
  job->setObjectName(key);
  job->setProperty("base",base);
  job->setProperty("rows",rows);
  job->setProperty("required",plan.required);
  job->setProperty("previous",plan.previous);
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
  qInfo()<<"开始隔离浏览器实测，批次、任务"<<run["id"]<<id<<"组次、组数、预计毫秒"<<index+1<<plan.scenes.size()<<plan.total;
  return {};
}
}
