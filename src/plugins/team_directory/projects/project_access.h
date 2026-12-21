#pragma once
#include "plugins/team_directory/directory/team_contract.h"

namespace exagent::teams {
enum class GrantState : int { Disabled = 0, Active = 1 };
enum class AccessCode : int {
    Allowed = 0,
    InvalidRequest = 1,
    IdentityMismatch = 2,
    InactiveGrant = 3,
    RevisionMismatch = 4,
    CapabilityDenied = 5,
    WorkspaceDenied = 6
};
struct TeamProjectBinding {
    QString id, organizationId, teamId, projectId;
    int revision = 1;
    GrantState state = GrantState::Disabled;
    QStringList capabilities, workspaceIds;
};
struct GradeProjectGrant {
    QString id, bindingId, organizationId, teamId, positionId, gradeProfileId;
    int revision = 1;
    GrantState state = GrantState::Disabled;
    QStringList capabilities, workspaceIds;
};
struct AccessRequest {
    QString organizationId, teamId, memberId, positionId, gradeProfileId;
    QString projectId, workspaceId, capability;
    int bindingRevision = 0, grantRevision = 0;
};
// 各层均须显式授权；空集合代表拒绝，不使用空集合表示全部。
struct AccessLimits {
    QStringList hostCapabilities, projectCapabilities, taskCapabilities;
};
struct AccessDecision {
    AccessCode code = AccessCode::InvalidRequest;
    QString reason, bindingId, grantId;
    int bindingRevision = 0, grantRevision = 0;
    bool allowed() const {
        return code == AccessCode::Allowed;
    }
};
// 每次实际操作传入当前绑定/授权；执行快照只作审计，不能替代撤权检查。
AccessDecision authorizeProject(const Member &, const Position &, const GradeProfile &,
                                const TeamProjectBinding &, const GradeProjectGrant &, const AccessRequest &,
                                const AccessLimits &);
QStringList projectCapabilities();
} // namespace exagent::teams
