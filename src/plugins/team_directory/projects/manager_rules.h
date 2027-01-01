#pragma once
#include <algorithm>
#include "plugins/team_directory/runtime_helpers.h"
#include <QRegularExpression>

namespace exagent::teams::manager {
// 原句只供预览。传给模型和调度器的内容由宿主从封闭动作集合重建。
enum class Rule { DesignReview=1, Parallel=2, Serial=3, Evidence=4, Escalate=5, RiskFirst=6, DeadlineFirst=7, DemoDecision=8 };
inline QString defaults() { return QStringLiteral("设计先独立评审。无依赖任务并行。验收缺证先补验。业务冲突先问我。"); }
inline QJsonObject compileRules(const QString &input) {
    const auto fail=[](const QString &reason){return QJsonObject{{"error",reason}};};
    if (input.trimmed().isEmpty() || input.size()>512) return fail(QStringLiteral("请填写 1 至 512 字统筹规则。"));
    struct Entry { Rule action; QStringList phrases; QString text; };
    static const QList<Entry> entries{
        {Rule::DesignReview,{"设计先独立评审","先审设计","设计通过后再开发","设计评审通过后再开发"},"设计交接 → 独立评审通过后才能开发"},
        {Rule::Parallel,{"无依赖任务并行","两个无依赖模块并行","独立任务并行","允许并行"},"可独立拆分 → 在资源和授权范围内并行"},
        {Rule::Serial,{"不要并行","禁止并行","无依赖任务串行","按顺序执行"},"可独立拆分 → 子任务按依赖顺序串行"},
        {Rule::Evidence,{"验收缺证先补验","缺证先补验","先补证再返工"},"同版缺证 → 优先补验，达到上限即停"},
        {Rule::Escalate,{"业务冲突先问我","遇到业务冲突先问我","业务冲突上报","不能代签"},"业务冲突 → 暂停并交给用户裁决"},
        // 只有确认时明确列出的演示规则才随摘要冻结。旧批次重新解析仍保持原有语义。
        {Rule::DemoDecision,{"演示细节由经理定"},"仅限合成数据演示。原需求未指定、无冲突且可逆的细节由经理在需求阶段选择并记录依据、边界和示例，独立评审核查一致性与可验证性。此类选择无需用户裁决，遗漏或矛盾退回责任岗。真实业务冲突、不可逆操作、权限变化必须上报，禁止代签或降低验收标准。"},
        {Rule::RiskFirst,{"风险优先","高风险优先","优先处理高风险任务"},"计划拆分 → 高风险项 reason 以【高风险】开头，优先安排"},
        {Rule::DeadlineFirst,{"交期优先","优先交付关键路径"},"计划拆分 → 同等可行时优先安排关键路径"}
    };
    const auto clauses=input.split(QRegularExpression("[，。；,;\\n]+"),Qt::SkipEmptyParts);
    QJsonArray rows;
    QSet<int> seen;
    QStringList lines;
    for (const auto &part: clauses) {
        const auto clause=part.trimmed();
        if (clause.isEmpty()) continue;
        auto it=std::find_if(entries.cbegin(),entries.cend(),[&](const auto &e){return e.phrases.contains(clause);});
        if (it==entries.cend()) return fail(QStringLiteral("无法安全执行，请澄清「%1」").arg(clause));
        const int id=int(it->action);
        if (seen.contains(id)) continue;
        seen.insert(id);
        if ((seen.contains(int(Rule::Serial)) && seen.contains(int(Rule::Parallel))) ||
            (seen.contains(int(Rule::RiskFirst)) && seen.contains(int(Rule::DeadlineFirst))))
            return fail(QStringLiteral("「%1」与前面的执行顺序或优先级冲突，请保留一项。").arg(clause));
        rows.append(QJsonObject{{"action",id},{"source",clause},{"text",it->text}});
        lines.append(it->text);
    }
    if (rows.isEmpty()) return fail(QStringLiteral("未找到可执行规则。"));
    QJsonObject result{{"schema",1},{"input",input},{"rows",rows},{"summary",lines.join("\n")}};
    result["digest"]=runtime_detail::digest(result);
    return result;
}
}
