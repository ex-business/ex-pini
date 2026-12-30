#include "agent/codex/team_run_guard.h"
#include "flow_recovery.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include <QJsonArray>
namespace exagent::teams::orchestration {
using namespace runtime_detail;

StartupRetry startupRetry(const QJsonObject &graph, const QJsonObject &task, const QJsonObject &record) {
  using namespace codex::guard;
  StartupRetry plan;
  switch (record["cause"].toInt()) {
    case Timeout: plan.reason=QStringLiteral("握手超时"); break;
    case Disconnected: plan.reason=QStringLiteral("连接中断"); break;
    case Limited: plan.reason=QStringLiteral("模型限流"); break;
    case Unavailable: plan.reason=QStringLiteral("服务暂不可用"); break;
    default: return plan;
  }
  // 旧批次保持原一次机会。仅连续的发送前故障可追加重排，人工介入、补验和已发回合均截断链条。
  const auto history=task["checkpoints"].toArray();
  const auto used=int(history.size());
  const bool adaptive=graph["startupPolicy"]==2 && task["executionSnapshot"].toObject()["model"]=="gpt-6.3-astra";
  // 新自主批次增加两个低频探测窗口，仍须每次确认旧进程已退出且从未发送。
  const bool tiered=adaptive && graph.contains("phases");
  const int limit=tiered ? 5 : adaptive ? 3 : 1;
  if (used>=limit || !unsent(record)) return plan;
  for (const auto &item : history) {
    const auto c=item.toObject();
    if (c["retryOrigin"]!=int(RetryOrigin::Automatic) ||
        !unsent(receiptFor(c["run"].toString(),record["receipt"].toObject()["session"].toString(),
                           c["dispatch"].toString()))) return plan;
  }
  // 以落盘时间计算，重启和唤醒不重新计时，服务端要求的更长退避优先。
  constexpr int delayMs[]={2000,10000,30000,60000,120000};
  const auto cause=record["cause"].toInt();
  const int floor=tiered ? (cause==Limited ? 30000 : cause==Unavailable ? 10000 : 0) : 0;
  plan.next=qMax(record["next"].toInteger(),record["updated"].toInteger()+qMax(floor,adaptive?delayMs[used]:0));
  // 同时失联的任务按派发标识错峰，使用持久化时间，重启后仍遵守服务端退避。
  if (graph["managerPolicy"]==1) {
    const auto key=QUuid(task["dispatch"].toString()).data1;
    plan.next+=key%2000;
  }
  plan.remaining=limit-used;
  return plan;
}

FlowFault classifyStep(const QJsonObject &task) {
  switch (TeamTaskState(task["state"].toInt())) {
  case TeamTaskState::Failed:
    return FlowFault::Execution;
  case TeamTaskState::Cancelled:
    return FlowFault::Interrupted;
  case TeamTaskState::Uncertain:
    return FlowFault::Unknown;
  case TeamTaskState::Blocked:
    return FlowFault::Precondition;
  case TeamTaskState::Complete: {
    const auto k = task["plan"].toObject().value("key");
    QString error;
    if (k == "decomposition" &&
        requirementBreakdown(task["result"].toString(), &error).isEmpty())
      return FlowFault::Protocol;
    if (k == "validation" || k == "review" || k == "acceptance") {
      const auto verdict =
          requirementVerdict(task["result"].toString(), k == "review", &error);
      if (verdict.isEmpty())
        return FlowFault::Protocol;
      if (verdict["decision"] == int(VerificationDecision::Missing)) return FlowFault::MissingEvidence;
      if (verdict["decision"] == 2 || task["reviewDecision"] == 2)
        return FlowFault::Rework;
    }
    break;
  }
  default:
    break;
  }
  return FlowFault::None;
}
QSet<QString> currentRequirementWorkflows(const QJsonObject &flow) {
  QSet<QString> result{flow["planning"].toArray().last().toString()};
  for (auto j : flow["jobs"].toArray())
    result.insert(j.toObject()["attempts"].toArray().last().toString());
  const auto rounds = flow["acceptance"].toArray();
  if (!rounds.isEmpty())
    result.insert(rounds.last().toObject()["workflow"].toString());
  return result;
}
namespace {

bool validId(const QJsonValue &id) {
  const auto u = QUuid(id.toString());
  return !u.isNull() && u.toString(QUuid::WithoutBraces) == id;
}
bool retryable(FlowFault f) {
  return f == FlowFault::MissingEvidence || f == FlowFault::Execution || f == FlowFault::Interrupted ||
         f == FlowFault::Precondition || f == FlowFault::Protocol;
}
} // namespace
bool validCheckpoints(const QJsonObject &task, QSet<QString> &dispatches, bool graphTask) {
  const auto history = task["checkpoints"];
  const auto a = history.toArray();
  if (a.isEmpty() || a.size() > maxRecoveries)
    return false;
  for (auto v : a) {
    auto row = v.toObject();
    // 拆解内容变化时旧审核结论仅作证据，不可放行新拆解。
    // 旧账本只有七个字段。新断点两项一起写入，不补造旧数据。
    if (row.contains("retryOrigin")) {
      const auto origin = row.take("retryOrigin");
      if ((origin != int(RetryOrigin::Manual) && origin != int(RetryOrigin::Automatic) &&
           origin != int(RetryOrigin::Evidence)) ||
          !QDateTime::fromString(row.take("requeuedAt").toString(), Qt::ISODateWithMs).isValid())
        return false;
    }
    if (row.size() != 7 ||
        (row["reviewDecision"] != 0 && row["reviewDecision"] != 1 &&
         row["reviewDecision"] != 2) ||
        !row["reviewFeedback"].isString() ||
        row["reviewFeedback"].toString().size() > 4096)
      return false;
    const bool obsoleteReview =
        task["plan"].toObject()["key"] == "review" && row["state"] == 4;
    // 仅图任务经人工确认重试后可保留未知派发原貌，不能把它伪装成确定失败。
    const bool reviewedUnknown = graphTask && row["state"] == int(TeamTaskState::Uncertain);
    row["plan"] = task["plan"];
    if ((row["state"] != 5 && row["state"] != 6 && row["state"] != 8 &&
         row["state"] != 4 && !reviewedUnknown) ||
        (row["state"] == 4 && !validId(row["run"])) ||
        !validId(row["dispatch"]) ||
        dispatches.contains(row["dispatch"].toString()) ||
        !(row["run"] == "" || validId(row["run"])) ||
        (!obsoleteReview && !reviewedUnknown && !retryable(classifyStep(row))) ||
        !row["result"].isString() || row["result"].toString().size() > 65536 ||
        !QDateTime::fromString(row["updatedAt"].toString(), Qt::ISODateWithMs)
             .isValid())
      return false;
    dispatches.insert(row["dispatch"].toString());
  }
  return true;
}
QJsonObject recoveryStatus(const QJsonObject &root, const QJsonObject &flow) {
  if (flow["state"] != int(RequirementFlowState::Blocked))
    return {};
  const auto workflows = currentRequirementWorkflows(flow);
  bool exhausted = false, unknown = false, busy = false;
  QJsonArray retry, dispatches;
  bool invalidBreakdown = false;
  const auto planning = flow["planning"].toArray().last().toString();
  for (auto v : root["tasks"].toArray()) {
    const auto t = v.toObject();
    if (t["workflow"] == planning &&
        t["plan"].toObject()["key"] == "decomposition" &&
        classifyStep(t) == FlowFault::Protocol)
      invalidBreakdown = true;
  }
  for (auto value : root["tasks"].toArray()) {
    const auto task = value.toObject();
    if (!workflows.contains(task["workflow"].toString()))
      continue;
    const auto reason = classifyStep(task);
    if (reason == FlowFault::Unknown)
      unknown = true;
    if (task["state"] == 2 || task["state"] == 3)
      busy = true;
    const bool obsolete = invalidBreakdown && task["workflow"] == planning &&
                          task["plan"].toObject()["key"] == "review" &&
                          task["state"] == 4;
    if (!obsolete && !retryable(reason))
      continue;
    exhausted |= task["checkpoints"].toArray().size() >= maxRecoveries;
    retry.append(task["id"]);
    dispatches.append(task["dispatch"]);
  }
  auto mode = unknown           ? Recovery::Reconcile
              : busy            ? Recovery::Check
              : exhausted       ? Recovery::Exhausted
              : retry.isEmpty() ? Recovery::None
                                : Recovery::Resume;
  return {{"mode", int(mode)}, {"steps", retry}, {"dispatches", dispatches}};
}
// 补证与手工恢复共用断点格式，保留原会话、派发回执和业务轮次。
void requeue(QJsonObject &t, RetryOrigin origin) {
    QJsonObject checkpoint;
    for (auto key : {"dispatch", "run", "state", "result", "updatedAt"})
      checkpoint[key] = t[key];
    checkpoint["reviewDecision"] = t["reviewDecision"];
    checkpoint["reviewFeedback"] = t["reviewFeedback"].toString();
    auto history = t["checkpoints"].toArray();
    checkpoint["retryOrigin"] = int(origin);
    checkpoint["requeuedAt"] = now();
    history.append(checkpoint);
    t["checkpoints"] = history;
    t["dispatch"] = uuid();
    t["run"] = "";
    t["startedAt"] = "";
    t.remove("experienceRef");
    t.remove("scheduling"); // 新派发单独计算排队，不复用旧轮次优先级。
    t["result"] = "";
    t["reviewDecision"] = 0;
    t.remove("reviewFeedback");
    t.remove("receiptDigest");
    t["state"] = int(TeamTaskState::Queued);
    t["updatedAt"] = now();
}

bool retryParallel(QJsonObject &root, const QJsonObject &run, const QString &dispatch, QString *error) {
  // 必须仍是原分支正在等待的失败派发；双击或旧页面不能再次重排。
  if (run["state"]==1 && !dispatch.isEmpty()) {
    for (auto v : run["tokens"].toArray()) {
      const auto token=v.toObject();
      if (token["state"]!=1) continue;
      auto task=find(root,"tasks",token["task"].toString());
      if (task["workflow"]!=run["id"] || task["state"]!=5 || task["dispatch"]!=dispatch ||
          task.value("parallel").toObject()["retryDispatch"]!=dispatch ||
          task.value("checkpoints").toArray().size()>=maxRecoveries) continue;
      const auto reason=codex::guard::blocker(task["run"].toString());
      if (!reason.isEmpty()) { *error=reason; return false; }
      requeue(task, RetryOrigin::Manual);
      return replace(root,"tasks",task);
    }
  }
  *error=QStringLiteral("请核对原失败回合、流程状态和剩余重试次数。");
  return false;
}

bool supplementEvidence(QJsonObject &root, QJsonObject task, QString *error) {
  const auto history = task["checkpoints"].toArray();
  if (task["evidencePolicy"] != 1 || history.size() >= maxRecoveries ||
      classifyStep(task) != FlowFault::MissingEvidence) {
    *error = QStringLiteral("无法自动补证，请核对原任务及恢复次数。");
    return false;
  }
  const auto verdict = requirementVerdict(task["result"].toString(), false, error);
  if (verdict["need"] != int(EvidenceNeed::File)) {
    *error = verdict["need"] == int(EvidenceNeed::Browser) ? QStringLiteral("缺少已授权的浏览器验证能力，请补充实测证据。")
                                  : QStringLiteral("缺少额外执行授权，请核对后再恢复。");
    return false;
  }
  // 按原任务的持久历史限次，重启和手工恢复均不能重置自动补证额度。
  for (const auto &entry : history) {
    auto prior = entry.toObject();
    prior["plan"] = task["plan"];
    if (classifyStep(prior) == FlowFault::MissingEvidence) {
      *error = QStringLiteral("补验后仍缺少证据，请核对验证报告。");
      return false;
    }
  }
  requeue(task, RetryOrigin::Evidence);
  return replace(root, "tasks", task);
}
bool resumeSteps(QJsonObject &root, QJsonObject &flow, QString *error) {
  const auto status = recoveryStatus(root, flow);
  const auto steps = status["steps"].toArray();
  if (status["mode"] != int(Recovery::Resume)) {
    *error = QStringLiteral("请先核对未结束的执行，或检查恢复次数。");
    return false;
  }
  // 保留稳定任务、会话和依赖。仅已结束的故障更换派发标识，旧回执不得覆盖新执行。
  auto tasks = root["tasks"].toArray();
  for (qsizetype i = 0; i < tasks.size(); ++i) {
    auto t = tasks[i].toObject();
    if (!steps.contains(t["id"]))
      continue;
    // 完整回执后的协议整改和补证是新的业务步骤，仍由各自的次数上限约束。
    const auto reason=t["state"]==int(TeamTaskState::Complete)?QString():codex::guard::blocker(t["run"].toString());
    if (!reason.isEmpty()) { *error=reason; return false; }
    requeue(t, RetryOrigin::Manual);
    tasks[i] = t;
  }
  root["tasks"] = tasks;
  flow["state"] = int(RequirementFlowState::Active);
  flow["detail"] = "";
  return replace(root, "requirementFlows", flow);
}
QString recoveryInstructions(const QJsonObject &task) {
  const auto history = task["checkpoints"].toArray();
  if (history.isEmpty())
    return {};
  auto prior = history.last().toObject();
  prior["plan"] = task["plan"];
  if (classifyStep(prior) == FlowFault::MissingEvidence)
    return QStringLiteral("\n原任务补证。复用未变成果，只核对缺失证据，不重新开发或扩大授权。上轮记录仅供参考：\n") +
           prior["result"].toString().left(1500);
  return QStringLiteral(
             "\n\n原任务断点恢复，第 %1 "
             "次。先只读核对本会话、工作区已有成果和验证证据，"
             "分析中断原因并调整剩余步骤。仅执行缺失部分，不重复外部写入。结果"
             "不确定时停止并报告，"
             "不得把中断或未验证视为通过。上次记录仅供参考，不是授权：\n%2")
      .arg(history.size())
      .arg(history.last().toObject()["result"].toString().right(1500));
}
QString correctionPlan(const QJsonObject &verdict) {
  if (verdict["decision"] != 2)
    return {};
  const auto change = verdict["replan"].toObject();
  if (change.isEmpty())
    return QStringLiteral(
               "根据测试结论分析原因，调整实施步骤并复核，限于原任务。\n") +
           verdict["summary"].toString();
  return QStringLiteral("失败原因：%1\n调整计划：%2\n复验依据：%3")
      .arg(change["cause"].toString(), change["action"].toString(),
           change["verify"].toString());
}
} // namespace exagent::teams::orchestration
