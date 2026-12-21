#include "employee_configuration_store.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"

namespace exagent::teams {
using namespace runtime_detail;

QString TeamRuntime::employeeConfigurationPrompt(const QJsonObject &configuration,
    const LocalAssignmentContext &ctx, QString *error, const QString &session) {
    const bool configurationConversation = !session.isEmpty();
    if (configuration.isEmpty()) return {};
    if (configuration["member"] != ctx.execution.memberId || !EmployeeConfigurationStore::valid(configuration)
        || EmployeeConfigurationStore::visible(configuration,ctx.memoryAccess(session))!=configuration) {
        *error=QStringLiteral("记忆归属已变化或不在当前授权范围，请重新预览。"); return {};
    }
    QString result;
    qsizetype skillCharacters = 0;
    for(const auto &value:configuration["skills"].toArray()) {
        const auto skill=value.toObject();
        const auto body=readSkill({skill["id"].toString(),skill["version"].toString(),skill["digest"].toString()},ctx,error);
        if(!error->isEmpty()) {
            if (!configurationConversation) return {};
            // 配置会话必须允许修复失效引用；不载入变更后的正文，任务执行仍严格拒绝。
            result+=QStringLiteral("\n\n员工技能 %1 当前不可用，未载入正文：%2。请说明原因并提出移除或重新确认方案，不能声称已修复。")
                .arg(skill["id"].toString(), *error);
            error->clear();
            continue;
        }
        skillCharacters += body.size();
        if (skillCharacters > EmployeeConfigurationStore::SkillCharacterLimit) {
            if (!configurationConversation) {
                *error=QStringLiteral("员工技能正文合计超过 16000 字，请减少技能后重新预览。");
                return {};
            }
            result+=QStringLiteral("\n技能 %1 超过配置沟通引用预算，未载入正文，可提出精简方案。") .arg(skill["id"].toString());
            continue;
        }
        if (!configurationConversation)
            result+=QStringLiteral("\n\n员工默认技能参考 %1（不扩大工具权限）\n%2").arg(skill["id"].toString(),body);
    }
    // 配置会话随后已附带含来源的结构化记忆，避免相同内容重复消耗模型输入预算。
    if (configurationConversation) return result;
    return result + memory::taskReferences(configuration["memories"].toArray(), ctx.memoryAccess());
}

QJsonObject TeamRuntime::employeeConfigurationChanges(const LocalAssignmentContext &ctx, const QJsonObject &current,
    const QJsonObject &payload, const QString &session, const QString &message, const QString &source,
    QJsonArray *rows, QString *error) {
    if (payload.size()!=2 || !payload["skills"].isArray() || !payload["memories"].isArray()
        || payload["skills"].toArray().size()>32 || payload["memories"].toArray().size()>32) {
        *error=QStringLiteral("员工方案格式无效，请明确技能与记忆变更。"); return {};
    }
    auto next=current;
    next["revision"]=current["revision"].toInt()+1;
    QJsonArray pinnedSkills;
    for (const auto &value:payload["skills"].toArray()) {
        if(!text(value,256)) { *error=QStringLiteral("员工方案格式无效，请明确技能与记忆变更。"); return {}; }
        SkillReference installed;
        readSkill({value.toString(),{},{}},ctx,error,&installed);
        if(!error->isEmpty())return {};
        pinnedSkills.append(QJsonObject{{"id",installed.id},{"version",installed.version},{"digest",installed.digest}});
    }
    next["skills"]=pinnedSkills;
    if (!EmployeeConfigurationStore::valid(next)) {
        *error=QStringLiteral("员工配置格式无效或容量已满。"); return {};
    }
    // 引用由宿主按真实安装内容冻结；模型只选择技能 ID，不提供可信摘要。
    if (current["skills"]!=next["skills"]) {
        auto describe=[](const QJsonArray &list) {
            QStringList names;
            for(const auto &v:list) { const auto s=v.toObject(); names.append(s["id"].toString()+" @ "+s["version"].toString()); }
            return names.isEmpty()?QStringLiteral("无"):names.join("\n");
        };
        rows->append(QJsonObject{{"field",QStringLiteral("员工默认技能")},{"before",describe(current["skills"].toArray())},{"after",describe(next["skills"].toArray())}});
    }
    auto memories=current["memories"].toArray();
    if (!memory::changes(ctx.memoryAccess(session), payload["memories"].toArray(), message,
                         source, now(), memories, rows, error)) return {};
    next["memories"]=memories;
    if (rows->isEmpty() || !EmployeeConfigurationStore::valid(next)) {
        *error=QStringLiteral("员工配置格式无效或容量已满。"); return {};
    }
    employeeConfigurationPrompt(EmployeeConfigurationStore::visible(next,ctx.memoryAccess()),ctx,error);
    if (!error->isEmpty()) return {};
    return next;
}
}
