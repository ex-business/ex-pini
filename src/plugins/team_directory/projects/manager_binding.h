#pragma once
#include "manager_rules.h"
#include "plugins/team_directory/orchestration/delivery/evidence_items.h"
#include "plugins/team_directory/runtime_helpers.h"

namespace exagent::teams::manager {
// 新团队复用只读策划岗位。四人版策划兼设计，独立评审、验收、开发均不能兼任。
inline int planner(int count) { return count == 4 ? 1 : 3; }
// 仅阻断明确要求宿主实测且当前能力不支持的动作，不能把跨班业务、否定句或按钮展示判成实测。
inline QString capabilityGap(const QString &line) {
    // 针对经理提取的逐项验收条件识别实际操作，区分禁用控件说明与强制验收。
    static const QRegularExpression disabled(QStringLiteral("^(?:的)?(?:按钮|入口|选项|功能|控件)(?:应当|应|必须|保持|为|处于|显示为)*(?:不可用|禁用|隐藏|置灰|灰显|关闭)"));
    static const QRegularExpression required(
        QStringLiteral("^(?:(?:还|仍|请|必须|要求|须|应当|应|需要|需|让|由|验收时|验证时|使用|通过|离线宿主|宿主|浏览器|实际|真实|实测|现场|自动|直接|并且|并))*(下载并打开|上传本地文件|读取系统剪贴板|修改系统时间|连接生产服务|连接生产数据库|自然跨夜|等待过夜|下载(?:并核对|并校验)?(?:PDF|XLSX|ZIP)|导出并核对PDF|导出并核对XLSX|连续运行[0-9]+小时)"),
        QRegularExpression::CaseInsensitiveOption);
    // 明确的新增义务与转折单独核对，否定清单不按“和、或”机械拆开。
    static const QRegularExpression boundary(QStringLiteral(
        "[｜|，,。；;：:\\n]|但(?:是)?|随后|然后|再(?=由|请|必须|需|实际|使用|直接)|(?:并且|并|且|同时|还)(?=必须|须|需要|需|要求|应当|由宿主)"));
    const auto parts=line.split(boundary);
    for (auto part:parts) {
        part.remove(QRegularExpression("\\s+"));
        part.remove(QRegularExpression(QStringLiteral("^(?:[（(]?[0-9]+[）).、]|[-*•])")));
        const auto match=required.match(part);
        if (!match.hasMatch()) continue;
        if (disabled.match(part.mid(match.capturedEnd())).hasMatch()) continue;
        return match.captured(1);
    }
    return {};
}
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
        const auto unsupported=capabilityGap(line);
        if (!unsupported.isEmpty())
            return {{"error",QStringLiteral("%1 要求「%2」，离线宿主无法实测。请在原会话明确可验证的验收方式或另行人工验证。").arg(code,unsupported)}};
        goals.append(code);
    }
    if (goals.isEmpty()) return {};
    result["detail"]=result["detail"].toString()+QStringLiteral("\n目标 %1 · %2 实现 → %3 独立验收 → 用户签收")
        .arg(goals.join("、"),staff["developer"].toObject()["person"].toString(),staff["tester"].toObject()["person"].toString());
    result["detail"]=result["detail"].toString()+QStringLiteral("\n取证预检 · 每组最多 63 个动作，跨组续办需声明依赖。%1")
        .arg(recipe["csvCapture"]==1?QStringLiteral("仅允许隔离 CSV 取证。"):QStringLiteral("未授权下载。"));
    if (!shared.isEmpty()) result["exchangeDigest"]=runtime_detail::digest(shared);
    // 高风险编号和用户看到的专项一起纳入确认摘要，不能通过更换推荐改变已启动批次。
    const auto risks=recipe["highRiskPhases"].toArray();
    if (!risks.isEmpty()) {
        QStringList labels;
        const auto phases=recipe["phases"].toArray();
        for (const auto &v:risks) {
            const int number=v.toInt();
            if (number<1 || number>phases.size()) return {{"error",QStringLiteral("请核对高风险专项编号。")}};
            labels<<QStringLiteral("%1 · %2").arg(number).arg(phases.at(number-1).toObject()["code"].toString());
        }
        result["highRiskPhases"]=risks;
        result["detail"]=result["detail"].toString()+QStringLiteral("\n高风险专项 %1。选择风险优先时，仅在依赖满足后优先调度。").arg(labels.join("、"));
    }
    result["rules"]=defaults();
    // 模型只能建议调度顺序和优先级，不能赋予经理演示决策权。
    const auto advice=recipe["managerAdvice"].toArray();
    if (advice.size()==2 && (advice.at(0)==2 || advice.at(0)==3) &&
        (advice.at(1)==6 || advice.at(1)==7)) result["advice"]=advice;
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
