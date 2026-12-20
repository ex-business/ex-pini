#include "engine.h"
#include "plugins/team_directory/orchestration/graph_execution.h"
#include <QUuid>
namespace exagent::teams::workflow {
using orchestration::graphCondition;
using orchestration::GraphTokenState;
// 分叉状态沿用执行快照的整数契约，等待全部到达后才能标记汇合。
enum class ForkState : int { Pending = 0, Joined = 1 };
QJsonObject token(const QString &id, const QJsonArray &context,
                  const QJsonObject &loops, const QJsonArray &frames) {
  return {{"id", QUuid::createUuid().toString(QUuid::WithoutBraces)},
          {"node", id},
          {"state", int(GraphTokenState::Ready)},
          {"task", ""},
          {"context", context},
          {"loops", loops},
          {"frames", frames}};
}

// 条件必须唯一命中，不能根据边的顺序在多个匹配结果中任选。
QString branch(const QJsonArray &links, const QJsonObject &output,
               QString *error) {
  QString next;
  QString fallback;
  int matches = 0;
  for (const auto &v : links) {
    const auto e = v.toObject();
    if (e["label"] == "default") {
      fallback = e["to"].toString();
      continue;
    }
    bool match = false;
    if (!graphCondition(e["label"].toString(), output, &match, error))
      break;
    if (match) {
      next = e["to"].toString();
      ++matches;
    }
  }
  if (!error->isEmpty() || matches > 1) {
    *error =
        error->isEmpty()
            ? QStringLiteral("多个分支条件同时命中，需调整规则后新建批次。")
            : *error;
    return {};
  }
  if (next.isEmpty())
    next = fallback;

  return next;
}
// 循环计数随令牌保存，完成后清除，避免下一次进入时沿用旧计数。
QString loop(const QJsonObject &n, const QJsonArray &links, QJsonObject &t) {
  QString next;
  auto loops = t["loops"].toObject();
  const int count = loops[n["id"].toString()].toInt();
  const QString label = count < n["limit"].toInt() ? "body" : "done";
  if (label == "body")
    loops[n["id"].toString()] = count + 1;
  else
    loops.remove(n["id"].toString());
  t["loops"] = loops;
  for (const auto &v : links)
    if (v.toObject()["label"] == label)
      next = v.toObject()["to"].toString();

  return next;
}
// 分支继承进入时的上下文，分叉前先检查总量，避免部分派发。
bool fork(const QJsonObject &n, const QJsonArray &links, QJsonObject &t,
          QJsonArray &tokens, QJsonObject &forks, QString *error) {
  const auto frames = t["frames"].toArray();
  if (tokens.size() + links.size() > 128 || forks.size() >= 128 ||
      frames.size() >= 16) {
    *error = QStringLiteral("并行令牌或嵌套层数超过上限。");
    return false;
  }
  const auto fid = QUuid::createUuid().toString(QUuid::WithoutBraces);
  forks[fid] = QJsonObject{{"parent", t["id"]},
                           {"join", n["join"]},
                           {"expected", links.size()},
                           {"arrived", QJsonObject{}},
                           {"state", int(ForkState::Pending)}};
  int branch = 0;
  for (const auto &v : links) {
    auto stack = frames;
    stack.append(QJsonObject{{"id", fid}, {"branch", branch++}});
    tokens.append(token(v.toObject()["to"].toString(), t["context"].toArray(),
                        t["loops"].toObject(), stack));
  }
  t["state"] = int(GraphTokenState::Fork);

  return true;
}
QJsonArray appendUnique(QJsonArray values, const QJsonArray &extra) {
  for (const auto &v : extra)
    if (!values.contains(v))
      values.append(v);
  return values;
}

bool join(QJsonObject t, qsizetype ti, QJsonArray &tokens, QJsonObject &forks) {
  // 到达最内层并行汇合点后等待所有分支，汇合只推进一次。
  auto frames = t["frames"].toArray();
  if (!frames.isEmpty()) {
    const auto frame = frames.last().toObject();
    auto fork = forks[frame["id"].toString()].toObject();
    if (fork["join"] == t["node"]) {
      auto arrived = fork["arrived"].toObject();
      arrived[QString::number(frame["branch"].toInt())] = t["context"];
      fork["arrived"] = arrived;
      forks[frame["id"].toString()] = fork;
      t["state"] = int(GraphTokenState::Complete);
      tokens[ti] = t;
      if (arrived.size() == fork["expected"].toInt()) {
        for (qsizetype pi = 0; pi < tokens.size(); ++pi) {
          auto parent = tokens[pi].toObject();
          if (parent["id"] != fork["parent"])
            continue;
          QJsonArray context = parent["context"].toArray();
          for (auto it = arrived.begin(); it != arrived.end(); ++it)
            context = appendUnique(context, it.value().toArray());
          parent["context"] = context;
          parent["node"] = fork["join"];
          parent["state"] = int(GraphTokenState::Ready);
          tokens[pi] = parent;
          fork["state"] = int(ForkState::Joined);
          forks[frame["id"].toString()] = fork;
          break;
        }
      }
      return true;
    }
  }

  return false;
}
} // namespace exagent::teams::workflow
