#pragma once
#include "local_web.h"
#include <QDir>
#include <QFile>
#include <QLockFile>
#include <QProcess>
#include <QSaveFile>
#include <chrono>
#ifdef Q_OS_UNIX
#include <cerrno>
#include <signal.h>
#endif

namespace exagent::teams::delivery::web::capture {
// 1：下一组待启动，2：已登记启动意图，3：整轮已验证。只在宿主私有目录保存索引和摘要。
enum class State { Ready=1, Running=2, Complete=3 };

inline qint64 tick() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::steady_clock::now().time_since_epoch()).count();
}

// 工作区内的报告只用于核对，不能启动或恢复取证。绑定原始派发、实施人与验收人、前置证明和计划全文。
inline QString scope(const QJsonObject &root,const QJsonObject &run,const QJsonObject &task,
                     const QJsonObject &dev,const CapturePlan &plan) {
  auto identity=[&](const QJsonObject &t) {
    const auto b=find(root,"bindings",t["binding"].toString());
    return QJsonObject{{"task",t["id"]},{"dispatch",t["dispatch"]},{"run",t["run"]},{"binding",t["binding"]},
                       {"assignment",b["assignment"]},{"grant",b["grant"]},{"session",b["session"]},
                       {"snapshot",t["executionSnapshot"]},{"dependencies",t["dependencies"]}};
  };
  auto policy=run["localWeb"].toObject();
  policy.remove("proofs");
  return digest({{"workflow",run["id"]},{"project",run["project"]},{"team",run["team"]},{"web",policy},
                 {"developer",identity(dev)},{"owner",identity(task)},{"files",dev["deliveryFiles"]},
                 {"plan",plan.scenes},{"required",plan.required},{"previous",plan.previous},
                 {"receipt",task["result"]}});
}

inline QString checkpointPath(const QString &cwd,const QString &task) {
  const auto root=QFileInfo(rootPath()).canonicalFilePath();
  if (root.isEmpty() || cwd.isEmpty() || QUuid(task).isNull() || QUuid(task).toString(QUuid::WithoutBraces)!=task)
    return {};
  const auto dir=root+"/browser-captures";
  if (dir==cwd || dir.startsWith(cwd+"/") || cwd.startsWith(dir+"/") || QFileInfo(dir).isSymLink() ||
      !QDir().mkpath(dir) || QFileInfo(dir).canonicalFilePath()!=dir) return {};
  return dir+"/"+task+".json";
}

inline bool save(const QString &path,QJsonObject record) {
  if (QFileInfo(path).isSymLink()) return false;
  record.insert("checksum",digest(record));
  const auto bytes=QJsonDocument(record).toJson(QJsonDocument::Compact);
  QSaveFile out(path);
  return bytes.size()<=16384 && out.open(QIODevice::WriteOnly) &&
      out.setPermissions(QFileDevice::ReadOwner|QFileDevice::WriteOwner) &&
      out.write(bytes)==bytes.size() && out.commit();
}

inline QJsonObject load(const QString &path,const QString &stamp,int groups) {
  const QFileInfo info(path);
  if (info.isSymLink()) return {};
  if (!info.exists())
    return {{"scope",stamp},{"state",int(State::Ready)},{"nonce",uuid().left(8)},{"retry",0},
            {"started",tick()},{"utc",QDateTime::currentMSecsSinceEpoch()},{"rows",QJsonArray{}}};
  QFile input(path);
  if (!info.isFile() || info.size()>16384 || !input.open(QIODevice::ReadOnly)) return {};
  auto data=QJsonDocument::fromJson(input.read(16385)).object();
  const auto sum=data.take("checksum");
  const auto state=data.value("state").toInt();
  static const QRegularExpression nonce(QStringLiteral("\\A[0-9a-f]{8}\\z"));
  if (sum!=digest(data) || data.value("scope")!=stamp || !nonce.match(data.value("nonce").toString()).hasMatch() ||
      !data.value("rows").isArray() || data.value("rows").toArray().size()>=groups ||
      state<int(State::Ready) || state>int(State::Complete) ||
      (data.value("retry")!=0 && data.value("retry")!=1) ||
      data.value("started").toInteger(-1)<0 || data.value("utc").toInteger(-1)<0) return {};
  return data;
}

// 同次启动用单调时钟；跨宿主以两种时钟较大的已耗时间为准，休眠、回拨或重启均不补发时间。
inline qint64 remaining(const QJsonObject &record,const CapturePlan &plan,int index) {
  const auto now=tick(), wall=QDateTime::currentMSecsSinceEpoch();
  const auto started=record["started"].toInteger(),utc=record["utc"].toInteger();
  const auto scene=record["scene"].toInteger(-1),sceneUtc=record["sceneUtc"].toInteger(-1);
  if (scene<started || sceneUtc<utc || now<scene || wall<sceneUtc) return 0;
  qint64 available=480000-qMax(now-started,wall-utc);
  for (auto i=index+1;i<plan.scenes.size();++i)
    available-=plan.scenes.at(i).toObject()["estimateMs"].toInt();
  return qMax<qint64>(0,qMin(available,115000-qMax(now-scene,wall-sceneUtc)));
}

// 只观察宿主刚启动的独立进程组，不向历史 PID 发信号。未知退出、权限不足或残留浏览器一律不重试。
inline bool exited(const QProcess *job) {
  if (job->state()!=QProcess::NotRunning) return false;
  if (job->error()==QProcess::FailedToStart) return true;
#ifdef Q_OS_UNIX
  const auto pid=job->property("capturePid").toLongLong();
  return pid>1 && pid<=2147483647 && ::kill(pid_t(pid),0)<0 && errno==ESRCH &&
         ::kill(-pid_t(pid),0)<0 && errno==ESRCH;
#else
  return false;
#endif
}
}
