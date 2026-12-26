#include "agent/codex/team_run_guard.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "flow_recovery.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include <QMap>
namespace exagent {
// 仅返回运行维度的计数，不向面板传递命令、密钥或消息正文。
QHash<QString, QVariantMap>
AgentController::teamRunMetrics(const QString &session,
                                const QSet<QString> &runs) const {
  QHash<QString, QVariantMap> result;
  const auto *s = find(session);
  if (!s)
    return {};
  QHash<QString, QStringList> recent;
  for (const auto &m : s->messages) {
    const bool marker = m.role == MessageRole::Notice &&
                        m.activity.value("serviceId") == "codex-agent";
    const auto run = marker ? m.id : m.activity.value("runId").toString();
    if (!runs.contains(run))
      continue;
    auto &stats = result[run];
    if (marker) {
      stats["dispatch"] = m.activity.value("teamDispatch");
      if (m.activity.contains("teamApprovalMs")) stats["approvalMs"]=m.activity.value("teamApprovalMs");
      stats["usage"] = m.activity.value("usage");
      stats["actualModel"] = m.activity.value("model");
      if (m.activity.contains("backoffMs")) stats["backoffMs"] = m.activity.value("backoffMs");
      stats["engineCause"] = m.activity.value("engineCause");
      stats["startRetries"] = m.activity.value("startRetries");
    }
    stats["last"] =
        qMax(stats.value("last").toLongLong(), m.createdAt.toMSecsSinceEpoch());
    // 无标题的工具调用同样意味着该回合可能产生副作用，不能被自动重放。
    if (m.role == MessageRole::Tool) stats["toolObserved"]=1;
    if (m.role == MessageRole::Tool && !m.title.trimmed().isEmpty()) {
      auto &commands = recent[run];
      commands.append(m.title.simplified());
      if (commands.size() > 6)
        commands.removeFirst();
    }
  }
  const auto active = m_active.constFind(session);
  if (active != m_active.cend() && result.contains(active->id)) {
    auto &stats = result[active->id];
    // 完成消息尚未落盘时，用本回合的审批时钟更新实时执行耗时。
    stats["approvalMs"] = active->waitMs();
    stats["stopping"] = active->stopping;
    if (!active->usage.isEmpty())
      stats["usage"] = active->usage.toVariantMap();
    const auto commands = recent.value(active->id);
    // 连续三次相同命令或三个 AB 周期只告警，不自动终止用户的轮询。
    const int n = commands.size();
    const bool repeat = n >= 3 && commands[n - 1] == commands[n - 2] &&
                        commands[n - 2] == commands[n - 3];
    const bool cycle = n == 6 && commands.mid(0, 2) == commands.mid(2, 2) &&
                       commands.mid(0, 2) == commands.mid(4);
    stats["signal"] = !active->approvals.isEmpty() ? 1
                      : repeat                     ? 2
                      : cycle                      ? 3
                                                   : 0;
  }
  return result;
}
namespace teams {
using namespace runtime_detail;
namespace {
enum class Signal : int {
  Normal = 0,
  Approval = 1,
  Repeated = 2,
  Cycle = 3,
  Quiet = 4,
  Reconcile = 5
};
struct Meter {
  qint64 tokens = 0;
  int missing = 0, runs = 0;
  void record(const QVariantMap &u) {
    ++runs;
    const auto count = [](const QVariant &v) -> qint64 {
      bool ok = false;
      const auto n = v.toLongLong(&ok);
      return ok && n >= 0 && n <= 1000000000000LL ? n : -1;
    };
    const auto total = count(u.value("total_tokens")),
               in = count(u.value("input_tokens")),
               out = count(u.value("output_tokens"));
    if (total >= 0)
      tokens += total;
    else if (in >= 0 && out >= 0)
      tokens += in + out;
    else
      ++missing;
  }
  QJsonObject json() const {
    return {{"tokens", tokens}, {"runs", runs}, {"missing", missing}};
  }
};
} // namespace
QVariantMap TeamRuntime::requirementMetrics(const QString &id) const {
  const auto flow = find(m_data, "requirementFlows", id);
  if (flow.isEmpty())
    return {};
  return flowTelemetry(flow).toVariantMap();
}
QJsonObject TeamRuntime::flowTelemetry(const QJsonObject &flow) const {
  const auto ids = orchestration::requirementFlowWorkflows(flow);
  QSet<QString> workflows;
  for (auto id : ids)
    workflows.insert(id.toString());
  return batchTelemetry(workflows, flow["jobs"].toArray(), {});
}
// 需求会话和旧版执行面板共用派发去重及缺失用量口径。
QJsonObject TeamRuntime::batchTelemetry(const QSet<QString> &workflows,
                                        const QJsonArray &jobs,
                                        const QString &project, const QSet<QString> *dispatched) const {
  QHash<QString, QString> sessions, titles;
  for (auto b : m_data["bindings"].toArray())
    sessions[b.toObject()["id"].toString()] =
        b.toObject()["session"].toString();
  for (auto j : jobs)
    for (auto w : j.toObject()["attempts"].toArray())
      titles[w.toString()] = j.toObject()["title"].toString();
  QHash<QString, QSet<QString>> bySession;
  QJsonArray rows;
  for (auto v : m_data["tasks"].toArray()) {
    const auto t = v.toObject();
    if ((!project.isEmpty() && t["project"] != project) || !workflows.contains(t["workflow"].toString()))
      continue;
    // 图会话只汇总实际派发的任务，避免从依赖继承批次号的其他任务污染费用。
    if (dispatched && !dispatched->contains(t["id"].toString())) continue;
    rows.append(t);
    auto &selected = bySession[t.value("acceptanceSession").toString(sessions.value(t["binding"].toString()))];
    if (!t["run"].toString().isEmpty())
      selected.insert(t["run"].toString());
    for (auto c : t["checkpoints"].toArray())
      if (!c.toObject()["run"].toString().isEmpty())
        selected.insert(c.toObject()["run"].toString());
  }
  // 同一会话只扫一次，按原派发和运行双键去重，避免用账户累计量替代单次消耗。
  QHash<QString, QHash<QString, QVariantMap>> reports;
  for (auto it = bySession.cbegin(); it != bySession.cend(); ++it)
    if (!it.value().isEmpty())
      reports[it.key()] =
          m_host.chat.agent()->teamRunMetrics(it.key(), it.value());
  const auto directory = QJsonObject::fromVariantMap(m_directory.data());
  Meter total;
  QMap<QString, Meter> members;
  QSet<QString> seen;
  QJsonArray tasks, employees;
  int alerts = 0, recovered = 0, active = 0;
  // 累计员工占用时间与项目墙钟分开，审批等待从实际执行中扣除。缺少时间戳的历史回合不猜测。
  qint64 executionMs=0, approvalMs=0, queueMs=0, budgetMs=0;
  int missingTiming=0;
  const auto now=QDateTime::currentDateTimeUtc();
  for (auto row : rows) {
    const auto t = row.toObject();
    const auto session = t.value("acceptanceSession").toString(sessions.value(t["binding"].toString()));
    const auto employee =
        t["executionSnapshot"].toObject()["member"].toString();
    auto records = t["checkpoints"].toArray();
    recovered += records.size();
    records.append(t);
    Meter task;
    QVariantList connections;
    int reconnects = 0;
    QVariantMap last;
    for (auto record : records) {
      const auto run = record.toObject()["run"].toString();
      if (run.isEmpty() || seen.contains(run))
        continue;
      seen.insert(run);
      auto report = reports.value(session).value(run);
      if (report.value("dispatch").toString() !=
          record.toObject()["dispatch"].toString())
        report.clear();
      // 每轮单独匹配派发号，不能用最后一轮覆盖原握手失败和退避时间。
      const int retries = report.value("startRetries").toInt();
      reconnects += retries;
      connections.append(QVariantMap{{"dispatch",record.toObject()["dispatch"].toString()},
                                     {"retries", retries}, {"cause", report.value("engineCause").toInt()},
                                     {"backoffMs",report.value("backoffMs",-1).toLongLong()}});
      if (run == t["run"])
        last = report;
      const auto usage = report.value("usage").toMap();
      task.record(usage);
      members[employee].record(usage);
      total.record(usage);
    }
    const auto scheduling=t["scheduling"].toObject();
    queueMs+=scheduling["waitMs"].toInteger();
    missingTiming+=records.size()-1;
    if(!t["run"].toString().isEmpty()) {
      budgetMs+=1000LL*t["timeoutSeconds"].toInt();
      const auto start=QDateTime::fromString(t["startedAt"].toString(),Qt::ISODateWithMs);
      const auto end=t["state"]==3?now:QDateTime::fromString(t["updatedAt"].toString(),Qt::ISODateWithMs);
      const auto wait=last.value("approvalMs",-1).toLongLong();
      if(start.isValid() && end.isValid() && wait>=0 && wait<=start.msecsTo(end) && t["state"]!=7) {
        approvalMs+=wait;
        executionMs+=start.msecsTo(end)-wait;
        if(scheduling.isEmpty()) ++missingTiming;
      } else ++missingTiming;
    }
    auto signal = Signal::Normal;
    if (t["state"] == 7)
      signal = Signal::Reconcile;
    if (t["state"] == 2 || t["state"] == 3) {
      ++active;
      signal = Signal(last.value("signal").toInt());
      const auto start =
          QDateTime::fromString(t["startedAt"].toString(), Qt::ISODateWithMs)
              .toMSecsSinceEpoch();
      const auto elapsed = QDateTime::currentMSecsSinceEpoch() -
                           qMax(start, last.value("last").toLongLong());
      if (signal == Signal::Normal &&
          elapsed >= qMin(120000, t["timeoutSeconds"].toInt() * 500))
        signal = Signal::Quiet;
    }
    if (signal != Signal::Normal)
      ++alerts;
    auto item = task.json();
    item["id"] = t["id"];
    item["member"] = employee;
    item["title"] = t["title"];
    item["job"] = titles.value(t["workflow"].toString());
    item["model"] = t["executionSnapshot"].toObject()["model"];
    // 只有本次派发的真实引擎回执能说明实际模型，配置快照仅表示计划。
    item["actualModel"] = last.value("actualModel").toString();
    item["startRetries"] = reconnects;
    item["connections"] = QJsonArray::fromVariantList(connections);
    item["fault"] = int(orchestration::classifyStep(t));
    if (t["state"]==3 && signal!=Signal::Approval) {
      const auto wait=codex::guard::waitLabel(t["run"].toString());
      if (!wait.isEmpty()) item["engineWait"]=wait;
    }
    item["signal"] = int(signal);
    if (!scheduling.isEmpty()) item["scheduling"]=scheduling;
    item["state"] = t["state"];
    item["recoveries"] = records.size() - 1;
    tasks.append(item);
  }
  for (auto it = members.cbegin(); it != members.cend(); ++it) {
    auto item = it.value().json();
    item["member"] = it.key();
    item["name"] = find(directory, "members", it.key())["name"].toString();
    employees.append(item);
  }
  auto result = total.json();
  // 当前回执无可信价格表或费用额度。空值表示未知，不把免费或零用量当作默认值。
  result["cost"]=QJsonValue::Null;
  result["costBudget"]=QJsonValue::Null;
  result["tokenBudget"]=QJsonValue::Null;
  result["knownQueueMs"]=queueMs;
  result["knownExecutionMs"]=executionMs;
  result["knownApprovalMs"]=approvalMs;
  result["missingTiming"]=missingTiming;
  result["executionBudgetMs"]=budgetMs;
  result["tasks"] = tasks;
  result["employees"] = employees;
  result["alerts"] = alerts;
  result["active"] = active;
  result["recoveries"] = recovered;
  return result;
}
} // namespace teams
} // namespace exagent
