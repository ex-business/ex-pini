#include "assignment_resolver.h"
#include <QJsonArray>
namespace exagent::teams {
namespace {
QJsonObject find(const QJsonObject &root, const QString &collection, const QString &id) {
    for (const auto &v : root[collection].toArray())
        if (v.toObject()["id"] == id)
            return v.toObject();
    return {};
}
QStringList strings(const QJsonValue &v) {
    QStringList result;
    for (const auto &s : v.toArray())
        if (s.isString())
            result.append(s.toString());
    return result;
}
QList<SkillReference> skills(const QJsonValue &v) {
    QList<SkillReference> result;
    for (const auto &s : v.toArray()) {
        const auto r = s.toObject();
        result.append({r["id"].toString(), r["version"].toString(), r["digest"].toString()});
    }
    return result;
}
} // namespace
bool resolveLocalAssignment(const QJsonObject &data, const QString &assignmentId, const QString &grantId,
                            const QString &workspaceId, const QString &capability, const AccessLimits &limits,
                            LocalAssignmentContext *result, QString *error) {
    if (error)
        error->clear();
    auto fail = [error](const QString &reason) {
        if (error)
            *error = reason;
        return false;
    };
    if (!result)
        return fail(QStringLiteral("本地任职上下文输出不可用。"));
    const auto a = find(data, "assignments", assignmentId), g = find(data, "grants", grantId);
    const auto e = find(data, "endpoints", a["endpointId"].toString());
    const auto m = find(data, "members", a["memberId"].toString());
    const auto p = find(data, "positions", m["positionId"].toString());
    const auto grade = find(data, "grades", m["gradeId"].toString());
    const auto binding = find(data, "bindings", g["bindingId"].toString());
    if (a.isEmpty() || g.isEmpty() || e.isEmpty() || m.isEmpty() || p.isEmpty() || grade.isEmpty() ||
        binding.isEmpty() || a["state"] != 1 || e["state"] != 1)
        return fail(QStringLiteral("本地执行节点任职或项目授权不存在、已停用。"));
    Member member{m["id"].toString(), m["teamId"].toString(), m["name"].toString(),
                  m["positionId"].toString(), m["gradeId"].toString()};
    Position position{p["id"].toString(), p["teamId"].toString(), p["name"].toString(),
                      p["responsibility"].toString(), skills(p["skills"])};
    GradeProfile profile;
    profile.id = grade["id"].toString();
    profile.positionId = grade["positionId"].toString();
    profile.title = grade["name"].toString();
    profile.revision = data["revision"].toInt();
    profile.state = ProfileState(grade["state"].toInt(-1));
    profile.model = {grade["adapter"].toString(), grade["model"].toString(), {}};
    profile.additionalSkills = skills(grade["skills"]);
    const int revision = data["revision"].toInt(-1);
    TeamProjectBinding teamBinding{binding["id"].toString(),
                                   "local",
                                   binding["teamId"].toString(),
                                   binding["projectId"].toString(),
                                   revision,
                                   GrantState(binding["state"].toInt(-1)),
                                   strings(binding["capabilities"]),
                                   strings(binding["workspaces"])};
    GradeProjectGrant grant{g["id"].toString(),
                            g["bindingId"].toString(),
                            "local",
                            position.teamId,
                            position.id,
                            g["gradeId"].toString(),
                            revision,
                            GrantState(g["state"].toInt(-1)),
                            strings(g["capabilities"]),
                            strings(g["workspaces"])};
    AccessRequest request{
        "local",     member.teamId, member.id, position.id, profile.id, teamBinding.projectId,
        workspaceId, capability,    revision,  revision};
    LocalAssignmentContext next;
    next.access = authorizeProject(member, position, profile, teamBinding, grant, request, limits);
    if (!next.access.allowed())
        return fail(next.access.reason);
    // 同一份任职和授权快照逐项判定，不能从会话发送或任务执行权限推断项目知识权限。
    request.capability = "knowledge.read";
    next.readKnowledge = authorizeProject(member, position, profile, teamBinding, grant, request, limits).allowed();
    request.capability = "knowledge.propose";
    next.proposeKnowledge = next.readKnowledge &&
        authorizeProject(member, position, profile, teamBinding, grant, request, limits).allowed();
    // 当前仅解析配置；工具授权由实际派发层进一步解析，不在这里从项目能力猜测工具名。
    if (!resolveExecution(member, position, profile, {}, {}, &next.execution, error))
        return false;
    next.endpoint = {e["id"].toString(), e["instanceId"].toString(), e["name"].toString(),
                     EndpointState(e["state"].toInt()), e["capacity"].toInt()};
    next.assignment = {a["id"].toString(), a["endpointId"].toString(), a["memberId"].toString(),
                       EndpointState(a["state"].toInt())};
    next.projectId = teamBinding.projectId;
    next.workspaceId = workspaceId;
    next.capability = capability;
    *result = std::move(next);
    return true;
}
} // namespace exagent::teams
