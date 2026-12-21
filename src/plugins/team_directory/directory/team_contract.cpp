#include "team_contract.h"
#include <QSet>
namespace exagent::teams {
bool resolveExecution(const Member &member, const Position &position, const GradeProfile &profile,
                      const QList<SkillReference> &teamSkills, const QStringList &authorizedTools,
                      ExecutionSnapshot *snapshot, QString *error) {
    auto reject = [error](const QString &reason) {
        if (error)
            *error = reason;
        return false;
    };
    if (error)
        error->clear();
    if (!snapshot)
        return reject(QStringLiteral("执行快照输出不可用。"));
    // 全部验证结束才发布快照，失败时不泄露部分解析结果。
    if (member.id.isEmpty() || member.teamId.isEmpty() || position.id.isEmpty() || profile.id.isEmpty() ||
        member.teamId != position.teamId || member.positionId != position.id ||
        member.gradeProfileId != profile.id || profile.positionId != position.id)
        return reject(QStringLiteral("成员任职、职位和职级的归属不一致。"));
    if (profile.state != ProfileState::Published || profile.revision < 1)
        return reject(QStringLiteral("仅允许使用已发布的有效职级配置。"));
    if (profile.model.adapter.isEmpty() || profile.model.modelId.isEmpty())
        return reject(QStringLiteral("职级尚未绑定有效模型。"));
    ExecutionSnapshot next;
    next.memberId = member.id;
    next.teamId = member.teamId;
    next.positionId = position.id;
    next.gradeProfileId = profile.id;
    next.profileRevision = profile.revision;
    next.model = profile.model;
    QMap<QString, SkillReference> skills;
    const QList<QList<SkillReference>> layers{teamSkills, position.sharedSkills, profile.additionalSkills};
    for (const auto &layer : layers) {
        for (const auto &skill : layer) {
            if (skill.id.isEmpty() || skill.version.isEmpty() || skill.digest.isEmpty())
                return reject(QStringLiteral("技能引用缺少标识、版本或内容摘要。"));
            const auto existing = skills.constFind(skill.id);
            if (existing != skills.cend() &&
                (existing->version != skill.version || existing->digest != skill.digest))
                return reject(QStringLiteral("技能版本或内容冲突：%1").arg(skill.id));
            skills.insert(skill.id, skill);
        }
    }
    next.skills = skills.values();
    // 技能不扩大权限；授权上限由宿主核定，不接受模型自报权限。
    const QSet<QString> ceiling(authorizedTools.begin(), authorizedTools.end());
    for (const auto &tool : profile.allowedTools)
        if (!tool.isEmpty() && ceiling.contains(tool) && !next.allowedTools.contains(tool))
            next.allowedTools.append(tool);
    next.allowedTools.sort();
    *snapshot = std::move(next);
    return true;
}
} // namespace exagent::teams
