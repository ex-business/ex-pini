#include "background.h"
#include "calendar.h"
#include "plugins/workbench_control/automation_service.h"
#include "presentation/workspace/workspace_controller.h"
#include "run_state.h"
#include <QCoreApplication>
#include <QDir>
#include <QEvent>
#include <QFile>
#include <QFutureWatcher>
#include <QGuiApplication>
#include <QWindow>
#include <QtConcurrent>
namespace exagent::control {
bool AutomationService::eventFilter(QObject *target, QEvent *event) {
  if (target == QCoreApplication::instance() && event->type() == QEvent::Quit &&
      !QCoreApplication::instance()->property("automationHost").toBool() &&
      m_host.chat.agent()->automationBusy()) {
    QString error;
    auto settings = automation::backgroundSettings(&error);
    if (error.isEmpty() && settings["enabled"].toInt() == 1) {
      // 先让原工作区确认未保存修改；保存/草稿失败或取消时不能隐藏窗口。
      for (auto window : QGuiApplication::allWindows())
        for (auto workspace : window->findChildren<WorkspaceController *>())
          if (workspace->hasUnsaved() && !workspace->exitApproved())
            return QObject::eventFilter(target, event);
      // 桌面退出先隐藏窗口并排空既有回合；监督进程随后接管，不中断正在执行的工具。
      m_draining = true;
      for (auto window : QGuiApplication::allWindows())
        window->hide();
      QTimer::singleShot(100, this, &AutomationService::drain);
      return true;
    }
  }
  return QObject::eventFilter(target, event);
}

void AutomationService::requestNext(const QString &id, const QDateTime &after) {
  if (m_calculating.contains(id) || m_draining || !m_valid)
    return;
  QJsonObject job;
  for (auto value : m_jobs)
    if (value.toObject()["id"] == id)
      job = value.toObject();
  if (job.isEmpty() || job["enabled"].toInt() != 1)
    return;
  m_calculating.insert(id);
  const auto revision = job.value("revision").toInt(1);
  auto watcher = new QFutureWatcher<automation::Occurrence>(this);
  connect(watcher, &QFutureWatcher<automation::Occurrence>::finished, this,
          [this, watcher, id, revision] {
            const auto result = watcher->result();
            watcher->deleteLater();
            m_calculating.remove(id);
            if (m_draining)
              return;
            for (qsizetype i = 0; i < m_jobs.size(); i++) {
              auto row = m_jobs[i].toObject();
              if (row["id"] != id ||
                  row.value("revision").toInt(1) != revision ||
                  row["enabled"].toInt() != 1)
                continue;
              auto before = m_jobs;
              row.remove("next");
              row.remove("scheduleError");
              if (result.at.isValid())
                row["next"] = result.at.toUTC().toString(Qt::ISODateWithMs);
              else {
                row["enabled"] = 0;
                row["scheduleError"] = result.exhausted
                                           ? QStringLiteral("日历规则已耗尽。")
                                           : result.error;
              }
              m_jobs[i] = row;
              QString error;
              if (!save(&error)) {
                m_jobs = before;
                m_retry.start(5000);
              }
              return;
            }
          });
  watcher->setFuture(
      QtConcurrent::run([definition = job["schedule"].toObject(), after] {
        return automation::next(definition, after);
      }));
}
void AutomationService::recordMisfires(const QStringList &ids,
                                       const QDateTime &time) {
  if (ids.isEmpty())
    return;
  const auto before = m_jobs;
  const QSet<QString> keys(ids.begin(), ids.end());
  for (qsizetype i = 0; i < m_jobs.size(); i++) {
    auto job = m_jobs[i].toObject();
    if (!keys.contains(job["id"].toString()))
      continue;
    auto runs = job["runs"].toArray();
    runs.append(QJsonObject{
        {"id", QUuid::createUuid().toString(QUuid::WithoutBraces)},
        {"state", automation::Skipped},
        {"scheduledAt", job["next"]},
        {"createdAt", time.toString(Qt::ISODateWithMs)},
        {"finishedAt", time.toString(Qt::ISODateWithMs)},
        {"reason",
         QStringLiteral(
             "调度槽已超过60秒宽限期，按跳过策略保留记录，不补发输入。")}});
    job["runs"] = runs;
    job.remove("next");
    m_jobs[i] = job;
  }
  QString error;
  if (!save(&error)) {
    m_jobs = before;
    return;
  }
  for (auto id : ids)
    requestNext(id, time);
}
void AutomationService::drain() {
  // 输入策略已阻止新派发，等待既有回合自然结束，不能以交接为由中断工具。
  if (!m_host.chat.agent()->automationBusy()) {
    m_host.chat.flush();
    QTimer::singleShot(0, this, [this] {
      // 原生Agent可能在runEnded后排队同步历史；退出前再核对一次，避免截断续接写入。
      if (!m_host.chat.agent()->automationBusy())
        QCoreApplication::quit();
    });
  }
}
void AutomationService::registerCalendarCommands() {
  auto &host = m_host;
  host.add("automations.engine", {}, [](const QJsonObject &, QString *error) {
    QFile license(":/automation/licenses/MPL-2.0.txt");
    if (!license.open(QIODevice::ReadOnly)) {
      if (error)
        *error = QStringLiteral("日历引擎许可证资源不可读取。");
      return QJsonObject{};
    }
    QJsonObject notices;
    for (auto name : QDir(":/automation/licenses/vendor")
                         .entryList({"*.txt"}, QDir::Files)) {
      QFile text(":/automation/licenses/vendor/" + name);
      if (text.open(QIODevice::ReadOnly))
        notices[name] = QString::fromUtf8(text.readAll());
    }
    return QJsonObject{
        {"thirdPartyLicenseTexts", notices},
        {"name", "libical"},
        {"version", "4.0.8"},
        {"license", "MPL-2.0"},
        {"source", "https://github.com/libical/libical/releases/tag/v4.0.8"},
        {"licenseText", QString::fromUtf8(license.readAll())}};
  });
  {
    host.chat.agent()->registerInputPolicy(
        "automation-background", this,
        [this](const ChatSession &, int, QString &, QString *e) {
          if (m_draining) {
            *e = QStringLiteral("后台正在交接，拒绝新输入。");
            return false;
          }
          return true;
        },
        true);
  }
  host.add(
      "automations.background.status", {},
      [this](const QJsonObject &, QString *e) {
        auto config = automation::backgroundSettings(e);
        return QJsonObject{
            {"role",
             QCoreApplication::instance()->property("automationHost").toBool()
                 ? 1
             : m_draining ? 2
                          : 0},
            {"draining", m_draining ? 1 : 0},
            {"busy", m_host.chat.agent()->automationBusy() ? 1 : 0},
            {"enabled", config["enabled"]},
            {"valid", m_valid ? 1 : 0}};
      });
  host.add("automations.background.set", {"enabled"},
           [](const QJsonObject &p, QString *e) {
             if (!ipc::integer(p["enabled"], 0, 1)) {
               *e = QStringLiteral("enabled须为数字0或1。");
               return QJsonObject{};
             }
             automation::setBackground(p["enabled"].toInt() == 1, e);
             return QJsonObject{{"enabled", p["enabled"]}};
           });
  host.add("automations.background.handoff", {},
           [this](const QJsonObject &, QString *e) {
             if (QCoreApplication::instance()->property("desktopAttached").toBool()) {
               *e = QStringLiteral("桌面仍在使用运行时，请先关闭窗口。");
               return QJsonObject{};
             }
             if (!QCoreApplication::instance()
                      ->property("automationHost")
                      .toBool() &&
                 !m_draining) {
               *e = QStringLiteral("当前为桌面宿主，无需后台交接。");
               return QJsonObject{};
             }
             m_draining = true;
             QTimer::singleShot(100, this, &AutomationService::drain);
             return QJsonObject{{"draining", 1}};
           });
  host.add("automations.preview", {"schedule", "after"},
           [this](const QJsonObject &p, QString *e) {
             if (!p["schedule"].isObject() ||
                 !automation::validate(p["schedule"].toObject(), e))
               return QJsonObject{};
             auto after = p.contains("after")
                              ? QDateTime::fromString(p["after"].toString(),
                                                      Qt::ISODateWithMs)
                              : QDateTime::currentDateTimeUtc();
             if (!after.isValid()) {
               *e = QStringLiteral("预览起点无效。");
               return QJsonObject{};
             }
             int pending = 0;
             for (auto r : m_previews)
               if (r["state"].toInt() == 0)
                 pending++;
             if (pending >= 2) {
               *e = QStringLiteral("日历预览正在计算，请等待已有请求。");
               return QJsonObject{};
             }
             const auto id = QUuid::createUuid().toString(QUuid::WithoutBraces);
             m_previews[id] = {{"id", id}, {"state", 0}};
             auto watcher = new QFutureWatcher<automation::Occurrence>(this);
             connect(
                 watcher, &QFutureWatcher<automation::Occurrence>::finished,
                 this, [this, watcher, id] {
                   auto result = watcher->result();
                   watcher->deleteLater();
                   m_previews[id] = {
                       {"id", id},
                       {"state", result.error.isEmpty() ? 1 : 2},
                       {"next", result.at.toUTC().toString(Qt::ISODateWithMs)},
                       {"exhausted", result.exhausted ? 1 : 0},
                       {"error", result.error}};
                   while (m_previews.size() > 50) {
                     auto keys = m_previews.keys();
                     bool removed = false;
                     for (auto key : keys)
                       if (key != id && m_previews[key]["state"].toInt() != 0) {
                         m_previews.remove(key);
                         removed = true;
                         break;
                       }
                     if (!removed)
                       break;
                   }
                 });
             watcher->setFuture(
                 QtConcurrent::run([s = p["schedule"].toObject(), after] {
                   return automation::next(s, after);
                 }));
             return QJsonObject{{"id", id}, {"state", 0}};
           });
  host.add("automations.preview-result", {"id"},
           [this](const QJsonObject &p, QString *e) {
             if (!m_previews.contains(p["id"].toString())) {
               *e = QStringLiteral("预览请求不存在或已经过期。");
               return QJsonObject{};
             }
             return m_previews.value(p["id"].toString());
           });
  host.add(
      "automations.update",
      {"id", "revision", "name", "prompt", "schedule", "misfire"},
      [this](const QJsonObject &p, QString *e) {
        for (qsizetype i = 0; i < m_jobs.size(); i++) {
          auto row = m_jobs[i].toObject();
          if (row["id"] != p["id"])
            continue;
          if (!ipc::integer(p["revision"], 1, 2147483646) ||
              p["revision"].toInt() != row.value("revision").toInt(1) ||
              row.value("archived").toInt() == 1) {
            *e = QStringLiteral("任务版本已变化或已归档，请重新读取。");
            return QJsonObject{};
          }
          if ((p.contains("name") &&
               (p["name"].toString().trimmed().isEmpty() ||
                p["name"].toString().size() > 120)) ||
              (p.contains("prompt") &&
               (p["prompt"].toString().trimmed().isEmpty() ||
                p["prompt"].toString().size() > 65536)) ||
              (p.contains("misfire") && !ipc::integer(p["misfire"], 1, 2))) {
            *e = QStringLiteral("任务名称、正文或补偿策略无效。");
            return QJsonObject{};
          }
          if (p.contains("schedule") &&
              (!p["schedule"].isObject() ||
               !automation::validate(p["schedule"].toObject(), e)))
            return QJsonObject{};
          const auto before = m_jobs;
          for (auto key : {"name", "prompt", "misfire", "schedule"})
            if (p.contains(key))
              row[key] = p[key];
          row["revision"] = p["revision"].toInt() + 1;
          if (p.contains("schedule")) {
            row.remove("intervalSeconds");
            row.remove("next");
            row.remove("scheduleError");
          }
          m_jobs[i] = row;
          if (!save(e)) {
            m_jobs = before;
            return QJsonObject{};
          }
          if (row.contains("schedule") && row["enabled"].toInt() == 1)
            requestNext(row["id"].toString(), QDateTime::currentDateTimeUtc());
          row.remove("runs");
          return row;
        }
        *e = QStringLiteral("自动化任务不存在。");
        return QJsonObject{};
      });
  for (auto action : {"archive", "restore"})
    host.add(QString("automations.") + action, {"id"},
             [this, a = QString(action)](const QJsonObject &p, QString *e) {
               for (qsizetype i = 0; i < m_jobs.size(); i++) {
                 auto row = m_jobs[i].toObject();
                 if (row["id"] != p["id"])
                   continue;
                 for (auto r : row["runs"].toArray())
                   if (r.toObject()["state"].toInt() == 0 ||
                       r.toObject()["state"].toInt() == 1) {
                     *e = QStringLiteral("任务仍在执行，不能变更归档状态。");
                     return QJsonObject{};
                   }
                 auto before = m_jobs;
                 row["archived"] = a == "archive" ? 1 : 0;
                 row["enabled"] = 0;
                 row.remove("next");
                 row["revision"] = row.value("revision").toInt(1) + 1;
                 m_jobs[i] = row;
                 if (!save(e)) {
                   m_jobs = before;
                   return QJsonObject{};
                 }
                 row.remove("runs");
                 return row;
               }
               *e = QStringLiteral("自动化任务不存在。");
               return QJsonObject{};
             });
  for (auto action : {"approval", "decide", "stop"})
    host.add(QString("automations.") + action, {"id", "run", "token", "allow"},
             [this, a = QString(action)](const QJsonObject &p, QString *e) {
               for (auto j : m_jobs) {
                 auto job = j.toObject();
                 if (job["id"] != p["id"])
                   continue;
                 for (auto r : job["runs"].toArray())
                   if (r.toObject()["run"] == p["run"] &&
                       r.toObject()["state"].toInt() == 1) {
                     if (a == "decide" && !ipc::integer(p["allow"], 0, 1)) {
                       *e = QStringLiteral("allow须为数字0或1。");
                       return QJsonObject{};
                     }
                     return m_host.chat.agent()->automationRunAction(
                         job["session"].toString(), p["run"].toString(), a,
                         p["token"].toString(), p["allow"].toInt() == 1, e);
                   }
                 break;
               }
               *e = QStringLiteral("未找到此自动化正在执行的回合。");
               return QJsonObject{};
             });
}
} // namespace exagent::control
