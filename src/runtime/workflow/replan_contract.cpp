#include "replan_contract.h"
#include "domain/ipc/protocol.h"
#include "plan_contract.h"
#include <QJsonArray>
#include <QMap>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
bool uuid(const QJsonValue &v) {
  return v.isString() && !QUuid(v.toString()).isNull() &&
         QUuid(v.toString()).toString(QUuid::WithoutBraces) == v;
}
bool fields(const QJsonObject &r, const QStringList &keys) {
  if (r.size() != keys.size())
    return false;
  for (const auto &k : keys)
    if (!r.contains(k))
      return false;
  return true;
}
bool detail(const QJsonValue &v) {
  return v.isString() && v.toString().size() <= 1024 &&
         !v.toString().contains(QChar::Null);
}
QString derived(const QString &id, const QString &key) {
  return QUuid::createUuidV5(QUuid(id), key.toUtf8())
      .toString(QUuid::WithoutBraces);
}
} // namespace
bool validReplanning(const QJsonObject &root) {
  if (!root.contains("replanning"))
    return true;
  if (!root["replanning"].isArray() || root["replanning"].toArray().size() > 32)
    return false;
  QMap<QString, QJsonObject> tasks, bindings, workflows;
  for (const auto &v : root["tasks"].toArray()) {
    auto t = v.toObject();
    tasks[t["id"].toString()] = t;
    workflows[t["workflow"].toString()] = t;
  }
  for (const auto &v : root["bindings"].toArray()) {
    auto b = v.toObject();
    bindings[b["id"].toString()] = b;
  }
  QSet<QString> families, claimed;
  for (const auto &v : root["replanning"].toArray()) {
    const auto p = v.toObject();
    const auto id = p["id"].toString(), planner = p["planner"].toString();
    const auto base = workflows.value(id);
    if (!v.isObject() ||
        !fields(p, {"id", "planner", "limit", "state", "detail", "rounds"}) ||
        !uuid(p["id"]) || families.contains(id) || claimed.contains(id) ||
        !uuid(p["planner"]) || !ipc::integer(p["limit"], 1, 3) ||
        !ipc::integer(p["state"], 0, 3) || !detail(p["detail"]) ||
        !p["rounds"].isArray() ||
        p["rounds"].toArray().size() > p["limit"].toInt() ||
        !base.contains("plan") ||
        bindings.value(planner)["project"] != base["project"])
      return false;
    families.insert(id);
    claimed.insert(id);
    QString source = id;
    for (const auto &rvalue : p["rounds"].toArray()) {
      const auto r = rvalue.toObject();
      const auto review = tasks.value(r["review"].toString()),
                 planning = tasks.value(r["planningTask"].toString());
      const auto child = r["workflow"].toString();
      if (!rvalue.isObject() ||
          !fields(r, {"source", "review", "planningTask", "workflow", "state",
                      "detail", "bindings"}) ||
          r["source"] != source || !uuid(r["review"]) ||
          !uuid(r["planningTask"]) || !uuid(r["workflow"]) ||
          !ipc::integer(r["state"], 0, 3) || !detail(r["detail"]) ||
          !r["bindings"].isArray() || r["bindings"].toArray().isEmpty() ||
          r["bindings"].toArray().size() > 32 || review["workflow"] != source ||
          review["state"] != 4 || review["kind"] != 2 ||
          review["reviewDecision"] != 2 || planning["binding"] != planner ||
          planning["purpose"] != int(TaskPurpose::Planning) ||
          planning["project"] != base["project"] ||
          planning["team"] != base["team"] ||
          planning["id"] !=
              derived(id, "planning-task:" + r["review"].toString()) ||
          planning["workflow"] !=
              derived(id, "planning-batch:" + r["review"].toString()) ||
          child != derived(id, "replacement:" + r["review"].toString()) ||
          claimed.contains(child))
        return false;
      QSet<QString> allowed;
      for (const auto &b : r["bindings"].toArray()) {
        if (!uuid(b) || allowed.contains(b.toString()) ||
            bindings.value(b.toString())["project"] != base["project"])
          return false;
        allowed.insert(b.toString());
      }
      const auto replacement = workflows.value(child);
      if (r["state"] == int(ReplanRoundState::DraftReady)) {
        if (planning["state"] != 4 || !replacement.contains("plan") ||
            replacement["project"] != base["project"] ||
            replacement["team"] != base["team"] ||
            replacement["plan"].toObject()["goal"] !=
                base["plan"].toObject()["goal"])
          return false;
      } else if (!replacement.isEmpty())
        return false;
      claimed.insert(child);
      source = child;
    }
  }
  return true;
}
} // namespace exagent::teams::orchestration
