#include "project_access.h"
namespace exagent::teams {
QStringList projectCapabilities() {
    // 摘要复用独立于通用知识读取。授权层只识别能力，另由宿主核对具体批次、摘要、节点和期限。
    return {"project.discover",  "repository.read",   "repository.write", "execution.run",
            "conversation.read", "conversation.send", "artifact.read",    "artifact.write",
            "review.create",     "git.stage",         "git.commit",       "git.push",
            "git.merge",         "knowledge.read",    "knowledge.propose", "knowledge.experience"};
}
AccessDecision authorizeProject(const Member &member, const Position &position, const GradeProfile &profile,
                                const TeamProjectBinding &binding, const GradeProjectGrant &grant,
                                const AccessRequest &request, const AccessLimits &limits) {
    auto deny = [](AccessCode code, const QString &reason) {
        AccessDecision result;
        result.code = code;
        result.reason = reason;
        return result;
    };
    if (request.organizationId.isEmpty() || request.teamId.isEmpty() || request.memberId.isEmpty() ||
        request.positionId.isEmpty() || request.gradeProfileId.isEmpty() || request.projectId.isEmpty() ||
        !projectCapabilities().contains(request.capability))
        return deny(AccessCode::InvalidRequest, QStringLiteral("项目访问请求缺少身份或包含未知能力。"));
    // 不依赖职级排序或显示名称；每次按真实任职和项目绑定核对身份。
    if (member.id != request.memberId || member.teamId != request.teamId ||
        member.positionId != request.positionId || member.gradeProfileId != request.gradeProfileId ||
        position.id != request.positionId || position.teamId != request.teamId ||
        profile.id != request.gradeProfileId || profile.positionId != position.id || binding.id.isEmpty() ||
        binding.organizationId != request.organizationId || binding.teamId != request.teamId ||
        binding.projectId != request.projectId || grant.id.isEmpty() || grant.bindingId != binding.id ||
        grant.organizationId != request.organizationId || grant.teamId != request.teamId ||
        grant.positionId != position.id || grant.gradeProfileId != profile.id)
        return deny(AccessCode::IdentityMismatch, QStringLiteral("成员任职、团队或项目授权归属不一致。"));
    if (binding.state != GrantState::Active || grant.state != GrantState::Active ||
        profile.state != ProfileState::Published)
        return deny(AccessCode::InactiveGrant, QStringLiteral("团队项目绑定或职级授权已停用。"));
    if (binding.revision < 1 || grant.revision < 1 || profile.revision < 1 ||
        request.bindingRevision != binding.revision || request.grantRevision != grant.revision)
        return deny(AccessCode::RevisionMismatch, QStringLiteral("项目授权版本已变化，请重新核对。"));
    const QList<QStringList> layers{binding.capabilities, grant.capabilities, limits.hostCapabilities,
                                    limits.projectCapabilities, limits.taskCapabilities};
    // 写入、执行和审查不隐式获得读权限，所有前置能力也逐层检查。
    QStringList required{request.capability};
    if (request.capability == "repository.write" || request.capability == "execution.run" ||
        request.capability == "review.create" || request.capability.startsWith("git."))
        required.append("repository.read");
    for (const auto &layer : layers)
        for (const auto &capability : required)
            if (!layer.contains(capability))
                return deny(AccessCode::CapabilityDenied, QStringLiteral("当前授权范围不允许此项目操作。"));
    if (request.capability != "project.discover") {
        // 首版要求工作区精确匹配，不解析路径或通配符，不承诺 Shell 沙箱。
        if (request.workspaceId.isEmpty() || !binding.workspaceIds.contains(request.workspaceId) ||
            !grant.workspaceIds.contains(request.workspaceId))
            return deny(AccessCode::WorkspaceDenied, QStringLiteral("当前工作区未获得显式授权。"));
    }
    AccessDecision result;
    result.code = AccessCode::Allowed;
    result.bindingId = binding.id;
    result.grantId = grant.id;
    result.bindingRevision = binding.revision;
    result.grantRevision = grant.revision;
    return result;
}
} // namespace exagent::teams
