#pragma once
#include "plugins/team_directory/configuration/configuration_defaults.h"
#include <QRegularExpression>

namespace exagent::teams::runtime_detail {
enum class NodeEffort { Automatic = 0, Low = 1, Medium = 2, High = 3 };

// 预览与派发共用同一规则。显式档位优先，自动分级只在批次创建时解析一次。
inline int nodeEffort(const QJsonObject &node, const ExecutionSnapshot &execution,
                      const QString &position, bool verifier, QString *error) {
    const int requested = node.value("effort").toInt();
    if (execution.model.adapter != "codex") {
        if (requested) *error = QStringLiteral("当前执行器不支持指定推理强度，请改用自动或选择 Codex。");
        return int(NodeEffort::Automatic);
    }
    if (requested) return requested;
    if (verifier) return int(NodeEffort::High);
    if (execution.model.modelId != configuration::model()) return int(NodeEffort::Medium);

    // 旧流程没有档位。先识别节点承担的工作，再以岗位补足，不能把“针对评审重做设计”判为评审。
    static const QRegularExpression review(
        QStringLiteral(R"(审核|审查|评审|复审|初审|终审|验收|复验|补验|复核|审计|\breview\b|\baudit\b)"),
        QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression design(
        QStringLiteral(R"(设计|视觉稿|原型|需求分析|\bdesign(?:er)?\b)"),
        QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression development(
        QStringLiteral(R"(开发|前端|后端|编程|编码|实现|修复|联调|\b(?:developer|implementation|frontend|backend)\b)"),
        QRegularExpression::CaseInsensitiveOption);
    const auto name = node["name"].toString().trimmed();
    // 返工标题常引用上一轮审核结果。只用返工动作及其对象判断本轮职责。
    static const QRegularExpression rework(QStringLiteral("重做|返工|整改|修复|修改|调整|改进|优化|完善|重绘"));
    const auto action = rework.match(name);
    const auto prior = review.match(name);
    const bool responding = action.hasMatch() && prior.hasMatch() && prior.capturedEnd() <= action.capturedStart() &&
        (prior.capturedStart() > 0 || name.mid(prior.capturedEnd(),action.capturedStart()-prior.capturedEnd()).contains(
            QRegularExpression(QStringLiteral("后|反馈|意见|建议|结果"))));
    const auto work = responding ? name.mid(action.capturedStart()) : name;
    if (review.match(work).hasMatch()) return int(NodeEffort::High);
    if (development.match(work).hasMatch()) return int(NodeEffort::Low);
    if (design.match(work).hasMatch()) return int(NodeEffort::Medium);
    if (review.match(position).hasMatch() || position.contains(QStringLiteral("测试工程师")))
        return int(NodeEffort::High);
    if (design.match(position).hasMatch()) return int(NodeEffort::Medium);
    return int(development.match(position).hasMatch() ? NodeEffort::Low : NodeEffort::Medium);
}
} // namespace exagent::teams::runtime_detail
