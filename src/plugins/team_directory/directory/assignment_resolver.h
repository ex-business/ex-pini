#pragma once
#include "plugins/team_directory/execution/local_endpoint.h"
#include "agent/memory/engine.h"
#include "plugins/team_directory/projects/project_access.h"
#include <QJsonObject>
namespace exagent::teams {
struct LocalAssignmentContext {
    LocalEndpoint endpoint;
    EndpointAssignment assignment;
    ExecutionSnapshot execution;
    AccessDecision access;
    QString projectId, workspaceId, capability;
    bool readKnowledge = false;
    bool proposeKnowledge = false;
    memory::Access memoryAccess(const QString &session = {}) const {
        return {execution.memberId, execution.teamId, projectId, session, readKnowledge, proposeKnowledge};
    }
};
// 一次选择一条任职与一项项目授权，禁止跨团队/跨任职聚合权限。
bool resolveLocalAssignment(const QJsonObject &directory, const QString &assignmentId, const QString &grantId,
                            const QString &workspaceId, const QString &capability, const AccessLimits &,
                            LocalAssignmentContext *, QString *error);
} // namespace exagent::teams
