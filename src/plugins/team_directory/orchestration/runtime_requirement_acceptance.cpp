#include "../runtime_helpers.h"
#include "../team_runtime.h"
#include "requirement_acceptance.h"
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
bool TeamRuntime::addRequirementAcceptance(QJsonObject &root, QJsonObject &flow, QString *error) {
    auto rounds = flow["acceptance"].toArray();
    if (rounds.size() >= flow["maxRounds"].toInt()) {
        *error = QStringLiteral("整体验收已达轮次上限，已保留报告和原任务，请创建新版需求。");
        return false;
    }
    const auto sources = orchestration::acceptanceSources(root, flow);
    if (sources.isEmpty() || sources.size() > 256) {
        *error = QStringLiteral("整体验收交付集合为空或超过256项，请核对任务范围。");
        return false;
    }
    const auto workflow = QUuid::createUuidV5(QUuid(flow["id"].toString()),
        ("acceptance:" + QString::number(rounds.size())).toUtf8()).toString(QUuid::WithoutBraces);
    const auto parent = find(root, "requirements", flow["requirement"].toString());
    const auto version = parent["versions"].toArray()[flow["revision"].toInt() - 1].toObject();
    // 汇总验收独立于单任务测试。模型只能给出结论，不能替用户完成最终确认。
    const QJsonArray steps{QJsonObject{
        {"key", "acceptance"}, {"binding", flow["bindings"].toArray()[3]},
        {"title", QStringLiteral("整体验收")}, {"kind", 1}, {"dependencies", QJsonArray{}},
        {"prompt", QStringLiteral("根据固定需求版本和本轮交付索引独立核对整体交互、跨任务集成与交付完整性。"
            "各任务测试通过不代表整体验收通过；未实际验证的项目须明确列出，不得编造通过。"
            "保留独立验收报告及问题清单，结尾严格只输出JSON：{\"version\":1,\"decision\":2,"
            "\"summary\":\"实际验证结论、证据文件位置与待处理问题\"}。decision为1通过/2不通过，summary最多4096字符。"
            "JSON之外不输出正文；不得自行批准交付、发布或修改原任务代码。")}}};
    const auto tasks = planRecords(version["name"].toString(), {{"id", workflow}, {"steps", steps}}, root, error);
    if (tasks.isEmpty()) return false;
    auto all = root["tasks"].toArray();
    for (const auto &task : tasks) all.append(task);
    root["tasks"] = all;
    rounds.append(QJsonObject{{"workflow", workflow}, {"sources", sources}});
    flow["acceptance"] = rounds;
    flow["detail"] = "";
    return true;
}
}
