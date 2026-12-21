#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "domain/ipc/protocol.h"
#include "runtime/workflow/plan_contract.h"
#include "plugins/team_directory/orchestration/requirements/project_task.h"
#include "runtime/workflow/replan_contract.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "workflow_control.h"
#include <QJsonArray>
#include <QJsonDocument>
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
using Policy = orchestration::ReplanPolicyState;
using Round = orchestration::ReplanRoundState;
namespace {
QString derived(const QString &id, const QString &key) {
  return QUuid::createUuidV5(QUuid(id), key.toUtf8())
      .toString(QUuid::WithoutBraces);
}
QJsonArray workflowTasks(const QJsonObject &data, const QString &id) {
  QJsonArray out;
  for (const auto &v : data["tasks"].toArray())
    if (v.toObject()["workflow"] == id)
      out.append(v);
  return out;
}
} // namespace
bool TeamRuntime::configureReplanning(const QString &workflow,
                                      const QString &planner, int limit,
                                      int state) {
  if (limit < 1 || limit > 3 || (state != 0 && state != 1)) {
    m_error = QStringLiteral("重规划须选择暂停0或启用1，轮数为1到3。");
    emit changed();
    return false;
  }
  return commit([&](QJsonObject &root, QString *error) {
    for(const auto &v:root["requirementFlows"].toArray())
      if(orchestration::requirementFlowWorkflows(v.toObject()).contains(workflow)) {
        *error=QStringLiteral("此批次由需求流程统一返工，不能启用另一套重规划策略。");return false;
      }
        if(state==1 && orchestration::workflowControl(root,workflow)==int(orchestration::WorkflowControl::Cancelled)){*error=QStringLiteral("已取消批次不能启用自动重规划。");return false;}
    // 暂停始终可用，即使任职已撤权；只取消尚未派发的只读规划，不释放正在运行的任务。
    if (state == 0) {
      auto policies = root["replanning"].toArray();
      for (qsizetype i = 0; i < policies.size(); ++i) {
        auto saved = policies[i].toObject();
        if (saved["id"] != workflow)
          continue;
        saved["state"] = 0;
        saved["detail"] = QStringLiteral("自动重规划已暂停。");
        policies[i] = saved;
        root["replanning"] = policies;
        const auto rounds = saved["rounds"].toArray();
        if (!rounds.isEmpty() &&
            rounds.last().toObject()["state"] == int(Round::Planning)) {
          auto pending =
              find(root, "tasks",
                   rounds.last().toObject()["planningTask"].toString());
          if (pending["state"] == 0 || pending["state"] == 1) {
            pending["state"] = 6;
            pending["result"] = QStringLiteral("自动重规划已暂停，未派发。");
            pending["updatedAt"] = now();
            replace(root, "tasks", pending);
          }
        }
        return true;
      }
    }
    const auto tasks = workflowTasks(root, workflow);
    if (tasks.isEmpty() || !tasks.first().toObject().contains("plan")) {
      *error = QStringLiteral("自动重规划只支持已保存的目标计划。");
      return false;
    }
    const auto base = tasks.first().toObject(),
               binding = find(root, "bindings", planner);
    LocalAssignmentContext ctx;
    if (!validateBinding(binding, &ctx, error) ||
        ctx.projectId != base["project"].toString() ||
        ctx.execution.teamId != base["team"].toString()) {
      if (error->isEmpty())
        *error = QStringLiteral("规划任职必须属于原计划的团队和项目。");
      return false;
    }
    if (m_host.chat.agent()
            ->teamSessionSettings(binding["session"].toString())
            .value("write")
            .toInt() != 0) {
      *error = QStringLiteral("自动重规划必须使用只读任职。");
      return false;
    }
    auto policies = root["replanning"].toArray();
    QJsonObject saved;
    qsizetype index = -1;
    for (qsizetype i = 0; i < policies.size(); ++i) {
      auto p = policies[i].toObject();
      if (p["id"] == workflow) {
        saved = p;
        index = i;
      } else
        for (const auto &v : p["rounds"].toArray())
          if (v.toObject()["workflow"] == workflow) {
            *error = QStringLiteral("此批次已属于重规划链，请调整原批次策略。");
            return false;
          }
    }
    if (!saved.isEmpty()) {
      const auto rounds = saved["rounds"].toArray();
      const auto head = rounds.isEmpty() ? workflow : rounds.last().toObject()[rounds.last().toObject()["state"]==0 ? "source" : "workflow"].toString();
      if(state==1 && orchestration::workflowControl(root,head)==int(orchestration::WorkflowControl::Cancelled)){*error=QStringLiteral("已取消批次不能启用自动重规划。");return false;}
      if (rounds.size() > limit ||
          (!rounds.isEmpty() && saved["planner"] != planner)) {
        *error = QStringLiteral("已开始的重规划不能更换任职或减少已用轮数。");
        return false;
      }
      if (state == 1 && !rounds.isEmpty() &&
          rounds.last().toObject()["state"] != int(Round::DraftReady)) {
        *error =
            QStringLiteral("本轮尚在运行或结果需核对，不能重新派发同一返工。");
        return false;
      }
    } else {
      if (policies.size() >= 32) {
        *error = QStringLiteral("自动重规划策略最多32项。");
        return false;
      }
      saved = {{"id", workflow}, {"rounds", QJsonArray{}}};
    }
    saved["planner"] = planner;
    saved["limit"] = limit;
    saved["state"] = state;
    saved["detail"] = QString{};
    if (index < 0)
      policies.append(saved);
    else
      policies[index] = saved;
    root["replanning"] = policies;
    return true;
  });
}
bool TeamRuntime::requestChanges(const QString &id, const QString &feedback) {
  if (!text(feedback, 4096)) {
    m_error = QStringLiteral("请填写不超过4096字符的返工意见。");
    emit changed();
    return false;
  }
  return commit([&](QJsonObject &root, QString *error) {
    auto task = find(root, "tasks", id);
    if (task["kind"] != 2 || task["state"] != 4 ||
        task["reviewDecision"] != 0) {
      *error = QStringLiteral("只有待决定的已完成审查可要求返工。");
      return false;
    }
    task["reviewDecision"] = 2;
    task["reviewFeedback"] = feedback;
    task["updatedAt"] = now();
    return replace(root, "tasks", task);
  });
}
void TeamRuntime::pumpReplanning() {
  const auto snapshot = m_data.value("replanning").toArray();
  for (qsizetype policyIndex = 0; policyIndex < snapshot.size();
       ++policyIndex) {
    auto policy = snapshot[policyIndex].toObject();
    auto rounds = policy["rounds"].toArray();
    // 每次状态变化只提交一次。未知或失败不会自动重发，重启通过账本中的稳定任务ID继续对账。
    const auto update =
        [&](const std::function<bool(QJsonObject &, QJsonObject &, QString *)>
                &change) {
          return commit([&](QJsonObject &root, QString *error) {

            auto all = root["replanning"].toArray();
            if (policyIndex >= all.size() ||
                all[policyIndex].toObject() != policy) {
              *error = QStringLiteral("重规划策略已变化，请重新读取。");
              return false;
            }
            auto next = policy;
            if (!change(root, next, error))
              return false;
            all[policyIndex] = next;
            root["replanning"] = all;
            return true;
          });
        };
    if (!rounds.isEmpty() &&
        rounds.last().toObject()["state"] == int(Round::Planning)) {
      auto round = rounds.last().toObject();
      if (orchestration::workflowControl(m_data,round["source"].toString())==int(orchestration::WorkflowControl::Paused)) continue;
      const auto planning =
          find(m_data, "tasks", round["planningTask"].toString());
      const int status = planning["state"].toInt(-1);
      if (status == 0 || status == 1 || status == 2 || status == 3)
        continue;
      if (!update([&](QJsonObject &root, QJsonObject &next, QString *error) {
            auto currentRounds = next["rounds"].toArray();
            auto r = currentRounds.last().toObject();
            const auto task = find(root, "tasks", r["planningTask"].toString());
            if(orchestration::workflowControl(root,r["source"].toString())==int(orchestration::WorkflowControl::Paused))return true;
            QString reason;
            int roundState =
                status == 7 ? int(Round::Uncertain) : int(Round::Failed);
            if (next["state"] != int(Policy::Enabled))
              reason =
                  QStringLiteral("策略已暂停，规划结果保留但不生成新批次。");
            else if (status != 4)
              reason = QStringLiteral(
                  "只读重规划未完成或结果未知，已停止自动处理，请人工核对。");
            else {
              const auto source = workflowTasks(root, r["source"].toString());
              const auto base = source.first().toObject();
              LocalAssignmentContext plannerContext;
              const auto plannerBinding =
                  find(root, "bindings", next["planner"].toString());
              if (!validateBinding(plannerBinding, &plannerContext, &reason)) {
              } else if (!context(plannerBinding["assignment"].toString(),
                                  plannerBinding["grant"].toString(),
                                  base["workspace"].toString(), "artifact.read",
                                  &plannerContext, &reason)) {
              } else {
                for (const auto &v : source) {
                  const auto prior = v.toObject();
                  if (!context(plannerBinding["assignment"].toString(),
                               plannerBinding["grant"].toString(),
                               prior["workspace"].toString(), "artifact.read",
                               &plannerContext, &reason))
                    break;
                }
                const auto parsed =
                    reason.isEmpty() ? orchestration::parsePlan(
                                           task["result"].toString(), &reason)
                                     : QJsonObject{};
                if (!parsed.isEmpty() && parsed["id"] != r["workflow"])
                  reason = QStringLiteral(
                      "重规划输出改变了指定批次标识，未创建任务。");
                if (!parsed.isEmpty() && reason.isEmpty()) {
                  const auto rows =
                      planRecords(base["plan"].toObject()["goal"].toString(),
                                  parsed, root, &reason);
                  for (const auto &v : rows) {
                    auto t = v.toObject();
                    if (!r["bindings"].toArray().contains(t["binding"]) ||
                        t["project"] != base["project"] ||
                        t["team"] != base["team"])
                      reason = QStringLiteral(
                          "重规划使用了候选范围外的任职或项目。");
                  }
                  if (!rows.isEmpty() && reason.isEmpty()) {
                    auto all = root["tasks"].toArray();
                    for (const auto &v : rows)
                      all.append(v);
                    root["tasks"] = all;
                    if (!orchestration::inheritProjectTask(root, r["source"].toString(), r["workflow"].toString(), true, error)) return false;
                    roundState = int(Round::DraftReady);
                    reason = QStringLiteral(
                        "新计划已保存为待确认批次，原任务和返工意见保留。");
                  }
                }
              }
            }
            r["state"] = roundState;
            r["detail"] = reason.left(1024);
            currentRounds[currentRounds.size() - 1] = r;
            next["rounds"] = currentRounds;
            if (roundState != int(Round::DraftReady) &&
                next["state"] == int(Policy::Enabled))
              next["state"] = int(Policy::Error);
            next["detail"] = reason.left(1024);
            Q_UNUSED(error);
            return true;
          }))
        return;
      continue;
    }
    if (policy["state"] != int(Policy::Enabled))
      continue;
    if (!rounds.isEmpty() &&
        rounds.last().toObject()["state"] != int(Round::DraftReady))
      continue;
    const auto sourceId = rounds.isEmpty()
                              ? policy["id"].toString()
                              : rounds.last().toObject()["workflow"].toString();
    if(orchestration::workflowControl(m_data,sourceId)!=int(orchestration::WorkflowControl::Active)) continue;
    const auto source = workflowTasks(m_data, sourceId);
    QJsonObject review;
    bool busy = false;
    for (const auto &v : source) {
      auto t = v.toObject();
      if (t["state"] == 2 || t["state"] == 3 || t["state"] == 7)
        busy = true;
      if (t["kind"] == 2 && t["state"] == 4 && t["reviewDecision"] == 2 &&
          review.isEmpty())
        review = t;
    }
    if (review.isEmpty() || busy)
      continue;
    if (rounds.size() >= policy["limit"].toInt()) {
      if (!update([](QJsonObject &, QJsonObject &next, QString *) {
            next["state"] = int(Policy::Exhausted);
            next["detail"] =
                QStringLiteral("已达到自动重规划轮数上限，需人工处理。");
            return true;
          }))
        return;
      continue;
    }
    LocalAssignmentContext readinessContext;
    QString readinessError;
    const auto readinessBinding = find(m_data, "bindings", policy["planner"].toString());
    if (validateBinding(readinessBinding, &readinessContext, &readinessError) &&
        m_host.chat.agent()->teamSessionSettings(readinessBinding["session"].toString()).value("ready").toInt() != 1)
      continue;
    if (!update([&](QJsonObject &root, QJsonObject &next, QString *error) {
          // 锁内再次核对原批次，防止其他宿主刚派发任务后新旧批次同时推进。
          if(orchestration::workflowControl(root,sourceId)!=int(orchestration::WorkflowControl::Active))return true;
          const auto currentSource = workflowTasks(root, sourceId);
          const auto currentReview =
              find(root, "tasks", review["id"].toString());
          if (currentReview["workflow"] != sourceId ||
              currentReview["state"] != 4 ||
              currentReview["reviewDecision"] != 2)
            return true;
          for (const auto &v : currentSource) {
            const auto state = v.toObject()["state"].toInt();
            if (state == 2 || state == 3 || state == 7)
              return true;
          }
          QString reason;
          LocalAssignmentContext ctx;
          const auto binding =
              find(root, "bindings", next["planner"].toString());
          const auto base = currentSource.first().toObject();
          if (!validateBinding(binding, &ctx, &reason) ||
              ctx.projectId != base["project"].toString() ||
              ctx.execution.teamId != base["team"].toString()) {
            next["state"] = int(Policy::Error);
            next["detail"] =
                reason.isEmpty()
                    ? QStringLiteral("原计划与规划任职范围不一致。")
                    : reason.left(1024);
            return true;
          }
          // 身份和权限先校验；仅执行器忙碌时等待，不将撤权误判为临时忙碌。
          if (m_host.chat.agent()
                  ->teamSessionSettings(binding["session"].toString())
                  .value("ready")
                  .toInt() != 1)
            return true;
          QString extra =
              QStringLiteral(
                  "原批次 %1，返工审查 "
                  "%2。以下是有界摘要，完整原结果仍保存在任务记录。\n用户返工意"
                  "见：\n%3\n审查结果摘要：\n%4\n前置工作摘要：\n")
                  .arg(sourceId, review["id"].toString(),
                       currentReview["reviewFeedback"].toString().left(1500),
                       currentReview["result"].toString().left(1000));
          for (const auto &v : currentSource) {
            const auto t = v.toObject();
            if (!context(binding["assignment"].toString(),
                         binding["grant"].toString(), t["workspace"].toString(),
                         "artifact.read", &ctx, &reason))
              break;
            if (extra.size() < 3000)
              extra += t["title"].toString() + "\n" +
                       t["result"].toString().left(qMin(
                           qsizetype(300), qsizetype(3000) - extra.size())) +
                       "\n";
          }
          const auto reviewId = review["id"].toString(),
                     family = next["id"].toString();
          const auto child = derived(family, "replacement:" + reviewId);
          QJsonArray allowed;
          QString prompt;
          if (reason.isEmpty())
            prompt = planningPrompt(root, next["planner"].toString(),
                                    base["plan"].toObject()["goal"].toString(),
                                    child, extra, &allowed, &reason);
          QJsonObject planning;
          if (reason.isEmpty())
            planning = taskRecord(
                {{"binding", next["planner"]},
                 {"title",
                  QStringLiteral("自动重规划：") +
                      base["plan"].toObject()["goal"].toString().left(90)},
                 {"prompt", prompt},
                 {"kind", 1},
                 {"purpose", int(orchestration::TaskPurpose::Planning)},
                 {"run", derived(family, "planning-batch:" + reviewId)}},
                root, &reason);
          if (planning.isEmpty()) {
            next["state"] = int(Policy::Error);
            next["detail"] = reason.left(1024);
            return true;
          }
          planning["id"] = derived(family, "planning-task:" + reviewId);
          planning["dispatch"] =
              derived(family, "planning-dispatch:" + reviewId);
          planning["state"] = 1;
          auto all = root["tasks"].toArray();
          // 重规划接管后取消原批次未开始工作，保留所有已完成结果，防止新旧批次同时推进。
          for (qsizetype i = 0; i < all.size(); ++i) {
            auto t = all[i].toObject();
            if (t["workflow"] == sourceId &&
                (t["state"] == 0 || t["state"] == 1 || t["state"] == 8)) {
              t["state"] = 6;
              t["updatedAt"] = now();
              all[i] = t;
            }
          }
          all.append(planning);
          root["tasks"] = all;
          // 只读规划也属于原任务历史；与派发意图同事务保存，不能另列成业务任务。
          if (!orchestration::inheritProjectTask(root, sourceId, planning["workflow"].toString(), false, error)) return false;
          auto rs = next["rounds"].toArray();
          rs.append(
              QJsonObject{{"source", sourceId},
                          {"review", review["id"]},
                          {"planningTask", planning["id"]},
                          {"workflow", child},
                          {"state", int(Round::Planning)},
                          {"detail", QStringLiteral("正在执行只读重规划。")},
                          {"bindings", allowed}});
          next["rounds"] = rs;
          next["detail"] = QStringLiteral("正在执行只读重规划。");
          Q_UNUSED(error);
          return true;
        }))
      return;
  }
}
} // namespace exagent::teams
