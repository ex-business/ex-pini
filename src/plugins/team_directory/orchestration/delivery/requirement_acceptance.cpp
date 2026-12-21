#include "requirement_acceptance.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include <QCryptographicHash>
#include <QSet>
#include <QMap>
#include <QRegularExpression>
#include <QStringList>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
QString digest(const QJsonObject &task) {
    return QString::fromLatin1(QCryptographicHash::hash(task["result"].toString().toUtf8(),
                                                       QCryptographicHash::Sha256).toHex());
}
}
QJsonArray acceptanceSources(const QJsonObject &root, const QJsonObject &flow) {
    QSet<QString> workflows;
    for (const auto &v : root["projectTasks"].toArray()) {
        const auto task = v.toObject();
        if (task["requirement"] == flow["requirement"] && task["requirementVersion"] == flow["revision"])
            workflows.insert(task["current"].toString());
    }
    // 依赖排序不作为交付身份的一部分；固定排序避免账本重排引发重复验收。
    QMap<QString, QJsonObject> sources;
    for (const auto &v : root["tasks"].toArray()) {
        const auto task = v.toObject();
        if (workflows.contains(task["workflow"].toString()))
            sources.insert(task["id"].toString(), {{"task", task["id"]}, {"digest", digest(task)}});
    }
    QJsonArray out;
    for (const auto &source : sources) out.append(source);
    return out;
}
QJsonObject acceptanceTask(const QJsonObject &root, const QJsonObject &flow) {
    const auto rounds = flow["acceptance"].toArray();
    if (rounds.isEmpty()) return {};
    const auto workflow = rounds.last().toObject()["workflow"];
    for (const auto &v : root["tasks"].toArray()) {
        const auto task = v.toObject();
        if (task["workflow"] == workflow && task["plan"].toObject()["key"] == "acceptance") return task;
    }
    return {};
}
bool acceptanceCurrent(const QJsonObject &root, const QJsonObject &flow) {
    const auto rounds = flow["acceptance"].toArray();
    return !rounds.isEmpty() && rounds.last().toObject()["sources"].toArray() == acceptanceSources(root, flow);
}
bool acceptancePassed(const QJsonObject &root, const QJsonObject &flow) {
    if (!flow.contains("acceptance")) return true; // 旧流程保留原有明确验收规则。
    const auto task = acceptanceTask(root, flow);
    QString error;
    return acceptanceCurrent(root, flow) && task["state"] == 4 &&
           requirementVerdict(task["result"].toString(), false, &error)["decision"] == 1;
}
bool validAcceptanceRounds(const QJsonObject &root, const QJsonObject &flow) {
    if (!flow.contains("acceptance")) return true;
    if (!flow["acceptance"].isArray() || flow["acceptance"].toArray().size() > flow["maxRounds"].toInt()) return false;
    static const QRegularExpression hash("^[a-f0-9]{64}$");
    int index = 0;
    for (const auto &v : flow["acceptance"].toArray()) {
        const auto round = v.toObject();
        const auto expected = QUuid::createUuidV5(QUuid(flow["id"].toString()),
            ("acceptance:" + QString::number(index++)).toUtf8()).toString(QUuid::WithoutBraces);
        if (round.size() != 2 || round["workflow"] != expected || !round["sources"].isArray() ||
            round["sources"].toArray().isEmpty() || round["sources"].toArray().size() > 256) return false;
        QSet<QString> seen;
        for (const auto &s : round["sources"].toArray()) {
            const auto source = s.toObject();
            const auto id = source["task"].toString();
            if (source.size() != 2 || seen.contains(id) || !source["digest"].isString() || !hash.match(source["digest"].toString()).hasMatch()) return false;
            seen.insert(id);
            bool found = false;
            for (const auto &t : root["tasks"].toArray()) {
                const auto task = t.toObject();
                if (task["id"] != id) continue;
                for (const auto &p : root["projectTasks"].toArray()) {
                    const auto logical = p.toObject();
                    if (logical["requirement"] == flow["requirement"] && logical["requirementVersion"] == flow["revision"] &&
                        logical["workflows"].toArray().contains(task["workflow"])) found = true;
                }
            }
            if (!found) return false;
        }
    }
    return true;
}
}
