#pragma once
#include <QList>
#include <QMap>
#include <QString>
#include <QStringList>

namespace exagent::teams {
// 组织身份与模型执行配置分开，职级不隐式授予工具权限。
enum class ProfileState : int { Draft = 0, Published = 1, Disabled = 2 };
struct SkillReference {
    QString id, version, digest;
};
struct ModelBinding {
    QString adapter, modelId, credentialRef;
};
struct Position {
    QString id, teamId, title, responsibility;
    QList<SkillReference> sharedSkills;
};
struct GradeProfile {
    QString id, positionId, title;
    int revision = 1;
    int rank = 0;
    ProfileState state = ProfileState::Draft;
    ModelBinding model;
    QList<SkillReference> additionalSkills;
    QStringList allowedTools;
};
struct Member {
    QString id, teamId, name, positionId, gradeProfileId;
};
struct ExecutionSnapshot {
    QString memberId, teamId, positionId, gradeProfileId;
    int profileRevision = 0;
    ModelBinding model;
    QList<SkillReference> skills;
    QStringList allowedTools;
};
// 派发前固定模型、技能和权限；调用方必须传入宿主/项目/任务已核定的权限上限。
bool resolveExecution(const Member &, const Position &, const GradeProfile &,
                      const QList<SkillReference> &teamSkills, const QStringList &authorizedTools,
                      ExecutionSnapshot *snapshot, QString *error);
} // namespace exagent::teams
