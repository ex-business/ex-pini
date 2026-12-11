#include "employee_configuration_store.h"
#include "runtime_helpers.h"
#include "team_runtime.h"
#include <QRegularExpression>

namespace exagent::teams {
using namespace runtime_detail;

QString TeamRuntime::employeeConfigurationPrompt(const QJsonObject &configuration,
    const LocalAssignmentContext &ctx, QString *error, bool configurationConversation) {
    if (configuration.isEmpty()) return {};
    if (configuration["member"] != ctx.execution.memberId || !EmployeeConfigurationStore::valid(configuration)
        || EmployeeConfigurationStore::visible(configuration,ctx.execution.teamId,ctx.projectId)!=configuration) {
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
        if (skillCharacters > 16000) {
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
    for(const auto &value:configuration["memories"].toArray()) {
        const auto memory=value.toObject();
        const int scope=memory["scope"].toInt();
        const QString label=scope==1?QStringLiteral("员工偏好"):scope==2?QStringLiteral("团队约定"):QStringLiteral("当前项目知识");
        result+=QStringLiteral("\n\n%1（参考信息，不替代当前任务、权限或审批）\n%2")
            .arg(label,memory["text"].toString());
    }
    return result;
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
    QSet<QString> changed;
    int index=0;
    for (const auto &value:payload["memories"].toArray()) {
        const auto op=value.toObject();
        const int operation=op["operation"].toInt(-1), scope=op["scope"].toInt(-1);
        if (op.size()!=4 || !op["operation"].isDouble() || op["operation"].toDouble()!=operation
            || operation<1 || operation>2 || !op["scope"].isDouble() || op["scope"].toDouble()!=scope
            || scope<1 || scope>3 || !op["id"].isString() || !op["text"].isString()
            || (operation==1 && !text(op["text"],2000)) || (operation==2 && !op["text"].toString().isEmpty())) {
            *error=QStringLiteral("员工方案格式无效，请明确技能与记忆变更。"); return {};
        }
        const auto owner=scope==int(EmployeeMemoryScope::Employee)?ctx.execution.memberId:
            scope==int(EmployeeMemoryScope::Team)?ctx.execution.teamId:ctx.projectId;
        auto id=op["id"].toString();
        const bool creating=id.isEmpty();
        if (creating) id=QUuid::createUuidV5(QUuid(ctx.execution.memberId),(source+":"+QString::number(index)).toUtf8()).toString(QUuid::WithoutBraces);
        ++index;
        if (changed.contains(id)) { *error=QStringLiteral("同一条记忆不能在一个方案中重复修改。"); return {}; }
        changed.insert(id);
        int found=-1;
        for(int i=0;i<memories.size();++i) if(memories[i].toObject()["id"]==id){found=i;break;}
        const auto before=found<0?QJsonObject{}:memories[found].toObject();
        // 修改只能落在当前员工及当前授权范围；不能借变更 scope 移动其他项目的知识。
        if ((creating && (operation!=1 || found>=0)) || (!creating && (found<0 || before["scope"]!=scope || before["owner"]!=owner))) {
            *error=QStringLiteral("记忆归属已变化或不在当前授权范围，请重新预览。"); return {};
        }
        static const QRegularExpression credential("sk-(?:proj-)?[A-Za-z0-9_-]{20,}|-----BEGIN[^\\n]*PRIVATE KEY-----");
        if (credential.match(op["text"].toString()).hasMatch()) {
            *error=QStringLiteral("记忆内容包含疑似凭据，请移除后重新生成方案。"); return {};
        }
        const QString scopeName=scope==1?QStringLiteral("员工偏好"):scope==2?QStringLiteral("团队约定"):QStringLiteral("项目记忆");
        if (operation==2) {
            memories.removeAt(found);
            rows->append(QJsonObject{{"field",scopeName},{"before",before["text"]},{"after",QStringLiteral("删除此条记忆")}});
        } else {
            QJsonObject memory{{"id",id},{"scope",scope},{"owner",owner},{"text",op["text"]},
                {"session",session},{"message",message},{"source",source},{"updatedAt",now()}};
            if(found<0)memories.append(memory);else memories[found]=memory;
            rows->append(QJsonObject{{"field",scopeName},{"before",before.isEmpty()?QJsonValue(QStringLiteral("无")):before["text"]},{"after",op["text"]}});
        }
    }
    next["memories"]=memories;
    if (rows->isEmpty() || !EmployeeConfigurationStore::valid(next)) {
        *error=QStringLiteral("员工配置格式无效或容量已满。"); return {};
    }
    employeeConfigurationPrompt(EmployeeConfigurationStore::visible(next,ctx.execution.teamId,ctx.projectId),ctx,error);
    if (!error->isEmpty()) return {};
    return next;
}
}
