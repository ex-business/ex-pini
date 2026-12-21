#include "plan_contract.h"
#include "domain/ipc/protocol.h"
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
QJsonObject parsePlan(QString text, QString *error) {
    error->clear();
    auto fail = [&](const QString &why) {
        *error = why;
        return QJsonObject{};
    };
    if (text.size() > 65536)
        return fail(QStringLiteral("计划超过64K字符。"));
    text = text.trimmed();
    if (text.startsWith("```json\n") && text.endsWith("\n```"))
        text = text.mid(8, text.size() - 12);
    QJsonParseError parse;
    const auto doc = QJsonDocument::fromJson(text.toUtf8(), &parse);
    if (parse.error != QJsonParseError::NoError || !doc.isObject())
        return fail(QStringLiteral("计划须为完整JSON对象，请移除说明文字。"));
    auto plan = doc.object();
    if (plan.size() != 3 || plan["version"] != 1 || !plan["id"].isString() ||
        QUuid(plan["id"].toString()).isNull() ||
        QUuid(plan["id"].toString()).toString(QUuid::WithoutBraces) != plan["id"] || !plan["steps"].isArray())
        return fail(QStringLiteral("计划字段须为version=1、规范UUID的id及steps数组。"));
    const auto steps = plan["steps"].toArray();
    if (steps.isEmpty() || steps.size() > 32)
        return fail(QStringLiteral("单个计划须包含1到32项任务。"));
    const QSet<QString> allowed{"key",  "binding",      "title",         "prompt",
                                "kind", "dependencies", "timeoutSeconds"};
    static const QRegularExpression keyPattern("^[A-Za-z][A-Za-z0-9_-]{0,31}$");
    QSet<QString> keys;
    for (const auto &value : steps) {
        if (!value.isObject())
            return fail(QStringLiteral("计划任务须为对象。"));
        const auto s = value.toObject();
        for (auto it = s.begin(); it != s.end(); ++it)
            if (!allowed.contains(it.key()))
                return fail(QStringLiteral("计划任务包含未知字段。"));
        const auto key = s["key"].toString();
        if (!s["key"].isString() || !keyPattern.match(key).hasMatch() || keys.contains(key) ||
            !s["binding"].isString() || !s["title"].isString() || !s["prompt"].isString() ||
            !ipc::integer(s["kind"], 1, 3) || !s["dependencies"].isArray() ||
            (!s["timeoutSeconds"].isUndefined() && !ipc::integer(s["timeoutSeconds"], 30, 86400)))
            return fail(QStringLiteral("计划任务标识、任职、正文、类型或依赖格式无效。"));
        keys.insert(key);
    }
    for (const auto &value : steps) {
        const auto s = value.toObject();
        QSet<QString> seen;
        for (const auto &dep : s["dependencies"].toArray()) {
            if (!dep.isString() || !keys.contains(dep.toString()) || dep == s["key"] ||
                seen.contains(dep.toString()))
                return fail(QStringLiteral("计划存在缺失、自引用或重复依赖。"));
            seen.insert(dep.toString());
        }
    }
    QJsonArray ordered;
    QSet<QString> done;
    // 稳定拓扑顺序同时满足旧账本“依赖先出现”的兼容契约。
    while (ordered.size() < steps.size()) {
        bool progress = false;
        for (const auto &value : steps) {
            const auto s = value.toObject();
            const auto key = s["key"].toString();
            if (done.contains(key))
                continue;
            bool ready = true;
            for (const auto &dep : s["dependencies"].toArray())
                if (!done.contains(dep.toString()))
                    ready = false;
            if (ready) {
                ordered.append(s);
                done.insert(key);
                progress = true;
            }
        }
        if (!progress)
            return fail(QStringLiteral("计划依赖形成循环，未创建任何任务。"));
    }
    plan["steps"] = ordered;
    return plan;
}
} // namespace exagent::teams::orchestration
