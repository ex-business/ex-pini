#pragma once
#include "local_web.h"
#include "web_capabilities.h"
#include "browser_driver.h"
#include "browser_checkpoint.h"
#include <QProcess>
#include <QDir>
#include <QTimer>

namespace exagent::teams::delivery::web {
struct Observation { QJsonObject result; QString error; bool invalidPlan = false; QString correctionDigest{}; };
// 调度锁外启动，子进程只接受冻结文件和有限界面动作。结果以宿主管道返回的摘要为准，不能捡取工作区的旧报告。
inline Observation observe(QObject *owner,const QJsonObject &root,const QJsonObject &run,const QJsonObject &task,const QJsonObject &dev) {
  const auto id=task["id"].toString(), key="local-web-"+id;
  const auto cwd=run["localWeb"].toObject()["root"].toString();
  const auto files=dev["deliveryFiles"].toObject();
  const auto entry=folder(run)+"/index.html";
  auto *job=owner->findChild<QProcess*>(key,Qt::FindDirectChildrenOnly);
  if (job && job->state()!=QProcess::NotRunning) return {};
  const bool hardFailure=job && (job->error()==QProcess::FailedToStart || job->exitStatus()==QProcess::CrashExit ||
                                 job->exitCode()==2 || job->exitCode()==3);
  if (job) {
    // 驱动可能先于浏览器子进程退出，给独立进程组一个短暂的自然收尾窗口；仍不明确就停止。
    if (hardFailure && !capture::exited(job)) {
      if (!job->property("reapDeadline").isValid()) job->setProperty("reapDeadline",capture::tick()+3000);
      if (capture::tick()<job->property("reapDeadline").toLongLong()) return {};
    }
    job->setObjectName(QString{});
    job->deleteLater();
  }
  if (!files.contains(entry) || nodePath().isEmpty() || chromePath().isEmpty())
    return {{},QStringLiteral("请检查入口及浏览器环境。")};
  const auto plan=prepareCapture(root,run,task,dev);
  if (!plan.issue.isEmpty()) return {{},plan.issue,true};
  const bool grouped=!plan.required.isEmpty();
  const auto path=capture::checkpointPath(cwd,id);
  if (path.isEmpty()) return {{},QStringLiteral("宿主取证断点目录不可用。")};
  QLockFile lock(path+".lock");
  if (!lock.tryLock(0)) return {{},QStringLiteral("宿主取证断点已被占用，未重复启动。")};
  const auto stamp=capture::scope(root,run,task,dev,plan);
  auto record=capture::load(path,stamp,plan.scenes.size());
  if (record.isEmpty()) return {{},QStringLiteral("取证断点或本轮计划、版本、授权已变化，未重放操作。")};
  const auto state=capture::State(record.value("state").toInt());
  const auto rows=record.value("rows").toArray();
  const int index=rows.size();
  const auto base=folder(run)+"/evidence/"+id+"-"+record.value("nonce").toString();
  const bool retry=record.value("retry")==1;
  const auto prefix=grouped ? base+"-"+QString::number(index+1)+(retry?"-r1":"") : base;
  const bool finalIndex=grouped && index+1==plan.scenes.size();
  const bool continuing=plan.scenes.at(index).toObject()["resume"]==1;
  const bool linked=continuing || (index+1<plan.scenes.size() && plan.scenes.at(index+1).toObject()["resume"]==1);
  const auto verified=[&](const QJsonObject &proof) {
    const auto shot=finalIndex && !rows.isEmpty() ? rows.first().toObject()["screenshot"].toString() : prefix+".png";
    return proof.size()==4 && proof["record"]==(finalIndex?base+"-index.json":prefix+".json") &&
        proof["screenshot"]==shot &&
        orchestration::browserProofMatches(cwd,proof,files,{entry},orchestration::ProofUse::Capture);
  };
  const auto saveIssue=QStringLiteral("宿主无法保存取证断点，未启动后续操作。");
  const auto scopeIssue=QStringLiteral("已核对的取证记录发生变化，停止合并本轮记录。");
  // 整轮结果已保存、图账本尚未提交时，重启只核验原始证据，不重复执行最后一组。
  if (state==capture::State::Complete) {
    const auto proof=record.value("proof").toObject();
    if (job || !verified(proof)) return {{},scopeIssue};
    return {proof,{}};
  }
  // 启动意图必须先持久化。宿主重启丢失子进程管道时，即使磁盘上已有同名索引也不得猜测结果或重发。
  if ((state==capture::State::Running)!=(job!=nullptr) ||
      (job && job->property("captureStamp").toString()!=digest(record)))
    return {{},QStringLiteral("原浏览器取证结果未知，已保留断点。请核对原进程和证据，未重放操作。")};
  if (job) {
    const auto output=job->readAllStandardOutput();
    const auto result=QJsonDocument::fromJson(output).object();
    // 驱动退出码 2 表示浏览器异常退出，3 表示驱动超时；普通校验失败、可用诊断回执和未知回执不重发。
    if (!linked && hardFailure && output.isEmpty() && !retry && run["localWeb"].toObject().contains("supplementLimit") &&
        capture::exited(job) && capture::remaining(record,plan,index)>=estimateMs(plan.scenes.at(index).toObject()["actions"].toArray())) {
      record["state"]=int(capture::State::Ready);
      record["retry"]=1;
      if (!grouped) record["nonce"]=uuid().left(8);
      if (!capture::save(path,record)) return {{},saveIssue};
      qWarning()<<"原取证进程已退出，保留已核对各组，仅重试当前隔离组一次，批次、任务、组次、退出码"
                <<run["id"]<<id<<index+1<<job->exitCode();
      return {};
    }
    if (hardFailure || job->exitCode()!=0 || !verified(result)) {
      const auto detail=QString::fromUtf8(job->readAllStandardError()).trimmed().left(180);
      return {{},QStringLiteral("宿主取证第 %1 组未通过，已保留本次记录。").arg(rows.size()+1)+detail};
    }
    if (!grouped || finalIndex) {
      record["state"]=int(capture::State::Complete);
      record["proof"]=result;
      if (!capture::save(path,record)) return {{},saveIssue};
      return {result,{}};
    }
    auto done=rows;
    done.append(result);
    record["rows"]=done;
    record["state"]=int(capture::State::Ready);
    record["retry"]=0;
    if (!capture::save(path,record)) return {{},saveIssue};
    qInfo()<<"浏览器取证分组已核对并保存断点，批次、任务、已完成组数"<<run["id"]<<id<<done.size();
    // 下一次调度重新复核任职和文件，不在当前回调内抢先启动后续组。
    return {};
  }
  // 按断点逐组复核原始回执，绝不按目录、文件时间或操作标题推断进度。
  for (int n=0;n<index;++n) {
    const auto row=rows.at(n).toObject();
    const auto name=base+"-"+QString::number(n+1);
    if (row.size()!=4 || (row["record"]!=name+".json" && row["record"]!=name+"-r1.json") ||
        row["screenshot"]!=row["record"].toString().chopped(5)+".png" ||
        !orchestration::browserProofMatches(cwd,row,files,{entry},orchestration::ProofUse::Capture)) return {{},scopeIssue};
  }
  const auto actions=plan.scenes.at(index).toObject()["actions"].toArray();
  if (!retry) {
    record["scene"]=capture::tick();
    record["sceneUtc"]=QDateTime::currentMSecsSinceEpoch();
  }
  const int budgetMs=int(capture::remaining(record,plan,index));
  if (budgetMs<=0 || (retry && budgetMs<estimateMs(actions)))
    return {{},QStringLiteral("本轮剩余时间不足，已保留完成组的记录。")};
  QJsonObject input{{"root",cwd},{"folder",folder(run)},{"prefix",prefix},{"files",files},
                    {"actions",actions},{"chrome",chromePath()},{"budgetMs",budgetMs}};
  if (linked) {
    // 私有浏览器配置按计划、任务、链首分开，员工不能提供路径。组内中断不得重放已写入的操作。
    auto first=index;
    while (first>0 && plan.scenes.at(first).toObject()["resume"]==1) --first;
    const auto profile=path+"-"+stamp.left(16)+"-"+record["nonce"].toString()+"-"+QString::number(first);
    const QFileInfo folderInfo(profile);
    if (folderInfo.isSymLink() || (continuing
        ? (!folderInfo.isDir() || folderInfo.canonicalFilePath()!=profile ||
           !QFileInfo::exists(profile+"/Default/Preferences"))
        : (folderInfo.exists() || !QDir().mkdir(profile,QFileDevice::ReadOwner|QFileDevice::WriteOwner|QFileDevice::ExeOwner))))
      return {{},QStringLiteral("隔离浏览器续段配置缺失或已被占用，未重放。")};
    input["isolatedProfile"]=profile;
    if (continuing) input["previousHash"]=rows.last().toObject()["recordHash"];
  }
  if (grouped && routes::csvCaptureAllowed(run)) input["csvCapture"]=1;
  if (grouped && index+1==plan.scenes.size()) {
    input["manifest"]=QJsonObject{{"format",2},{"base",base},{"task",id},{"developer",dev["id"]},
      {"entry",entry},{"assets",files},{"required",plan.required},{"estimateMs",plan.total},
      {"groups",plan.scenes},{"previous",plan.previous}};
    input["rows"]=rows;
  }
  record["state"]=int(capture::State::Running);
  if (!capture::save(path,record)) return {{},saveIssue};
  job=new QProcess(owner);
  job->setObjectName(key);
  job->setProperty("captureStamp",digest(record));
#ifdef Q_OS_UNIX
  job->setUnixProcessParameters(QProcess::UnixProcessFlag::CreateNewSession);
#endif
  QObject::connect(job,&QProcess::started,job,[job] { job->setProperty("capturePid",job->processId()); });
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
  qInfo()<<"开始隔离浏览器实测，批次、任务"<<run["id"]<<id<<"组次、组数、本组预算毫秒"<<index+1<<plan.scenes.size()<<budgetMs;
  return {};
}
}
