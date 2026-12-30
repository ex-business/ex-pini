#pragma once
#include "manager_rules.h"
#include "plugins/team_directory/orchestration/delivery/evidence_items.h"
#include "plugins/team_directory/runtime_helpers.h"

namespace exagent::teams::manager {
// 新团队复用只读策划岗位。四人版策划兼设计，独立评审、验收、开发均不能兼任。
inline int planner(int count) { return count == 4 ? 1 : 3; }
inline QJsonObject option(const QJsonObject &plan) {
    const auto prepared = plan["prepared"].toObject();
    const auto recipe = prepared["recipe"].toObject();
    if (plan["initial"] != 1 || plan["state"] != 0 || plan["recovering"] == 1 ||
        recipe["initial"] != 1) return {};
    // 复用时经理来自已授权的实际团队，摘要绑定原任职和本次经验范围。
    const auto shared=recipe["exchange"].toObject();
    const bool reuse=shared["mode"]==2;
    const auto staff = (reuse?shared:recipe)["staff"].toObject();
    const auto team = reuse?shared["teamName"]:recipe["team"];
    const auto person = staff[staff.size()==4 ? "productDesigner" : "planner"].toObject();
    if (person.isEmpty() || plan["project"].toString().isEmpty()) return {};
    QJsonObject result{{"person",person["person"]},{"job",person["job"]},{"team",team},
                       {"project",plan["project"]},{"source",plan["source"]},{"scope",plan["before"]},
                       {"mode",3},{"revision",0}};
    if (reuse) {
        if (shared["managerState"]!=1 || shared["managerMode"]!=3 || shared["managerRevision"].toInt(-1)<0)
            return {{"error",QStringLiteral("原团队经理未启用全自主模式或档案不可用，请核对经理配置。")}};
        result["revision"]=shared["managerRevision"];
    }
    result["label"] = QStringLiteral("由 %1 的 %2（%3）担任本批项目经理").arg(
        team.toString(),person["person"].toString(),person["job"].toString());
    result["detail"] = QStringLiteral("全自主 · 仅限下列工作区。跟踪目标、协调依赖和返工。只读，不代评、不签收、不扩权。业务冲突和未知派发上报。");
    // 经理计划须在派发前得到稳定目标，禁止用行号猜测缺失或重复的编号。
    QStringList goals;
    for (const auto &line:recipe["criteria"].toString().split('\n')) {
        if (line.trimmed().isEmpty()) continue;
        const auto code=delivery::gapId(line);
        if (code.isEmpty() || goals.contains(code)) {
            result["error"]=QStringLiteral("验收目标编号缺失或重复，请修订后再绑定经理。");
            return result;
        }
        goals.append(code);
    }
    if (goals.isEmpty()) return {};
    result["detail"]=result["detail"].toString()+QStringLiteral("\n目标 %1 · %2 实现 → %3 独立验收 → 用户签收")
        .arg(goals.join("、"),staff["developer"].toObject()["person"].toString(),staff["tester"].toObject()["person"].toString());
    if (!shared.isEmpty()) result["exchangeDigest"]=runtime_detail::digest(shared);
    result["rules"]=defaults();
    result["digest"] = runtime_detail::digest(result);
    return result;
}
// 冻结身份只用于比对。每次使用仍经原有任职、项目和目录校验，不能拼接不同授权。
inline bool authorized(TeamRuntime &runtime, const QJsonObject &binding, const LocalAssignmentContext &ctx) {
    if (binding["team"] != ctx.execution.teamId || binding["member"] != ctx.execution.memberId ||
        binding["project"] != ctx.projectId || binding["workspace"] != ctx.workspaceId ||
        binding["grant"] != ctx.access.grantId || !ctx.access.allowed() || binding["mode"] != 3) return false;
    // 已确认批次保留原职责快照。改文案不会取消运行，停用或降低管理模式立即拦截。
    const auto profile = runtime.managerProfile(ctx.execution.teamId,ctx.execution.memberId,{});
    return !profile.contains("error") && profile.value("state").toInt() == 1 &&
        profile.value("mode").toInt() == binding["mode"].toInt() &&
        profile.value("revision").toInt() >= binding["revision"].toInt();
}
}
