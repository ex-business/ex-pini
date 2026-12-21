#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "human_participation.h"
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
QString TeamRuntime::createInformationRequest(const QVariantMap &record) {
    if(!writable())return {};
    reload();
    const auto input=QJsonObject::fromVariantMap(record);
    const auto id=input["id"].toString(),taskId=input["task"].toString();
    const auto task=find(m_data,"tasks",taskId),binding=find(m_data,"bindings",task["binding"].toString());
    LocalAssignmentContext ctx;
    // 请求必须携带观察到的成果摘要；重试使用相同请求ID，不根据标题合并不同事项。
    if(input.size()!=7 || QUuid(id).isNull() || QUuid(id).toString(QUuid::WithoutBraces)!=id ||
       !orchestration::validInformationRequest(input) || task.isEmpty() || (task["state"]!=3 && task["state"]!=4) ||
       input["source"]!=orchestration::participationSourceDigest(task)) {
        m_error=QStringLiteral("人工参与请求或来源版本无效，请重新打开当前任务。");emit changed();return {};
    }
    if(!validateBinding(binding,&ctx,&m_error) || ctx.projectId!=task["project"].toString() || ctx.workspaceId!=task["workspace"].toString())return {};
    for(const auto &cap:{"conversation.read","conversation.send","artifact.read"})
        if(!context(binding["assignment"].toString(),binding["grant"].toString(),ctx.workspaceId,cap,&ctx,&m_error))return {};
    const bool saved=commit([&](QJsonObject &root,QString *error){
        const auto current=find(root,"tasks",taskId);
        if(orchestration::participationSourceDigest(current)!=input["source"] || (current["state"]!=3 && current["state"]!=4)) {
            *error=QStringLiteral("人工参与请求已过期。");return false;
        }
        const auto prior=find(root,"participations",id);
        if(!prior.isEmpty()) {
            for(const auto &key:{"task","source","kind","title","question","options"})if(prior[key]!=input[key]){
                *error=QStringLiteral("人工参与请求标识已用于其他事项。");return false;
            }
            return true;
        }
        auto rows=root["participations"].toArray();
        if(rows.size()>=512){*error=QStringLiteral("人工参与记录已达到容量上限，原记录继续保留。");return false;}
        auto request=input;const auto stamp=now();
        request["flow"]=current["workflow"];request["revision"]=1;request["policy"]=2;request["state"]=0;
        request["session"]="";request["replies"]=QJsonArray{};request["createdAt"]=stamp;request["updatedAt"]=stamp;
        rows.append(request);root["participations"]=rows;root["version"]=5;return true;
    });
    return saved?id:QString{};
}
QVariantList TeamRuntime::taskParticipationRequests(const QString &taskId) {
    QVariantList out;
    const auto task=find(m_data,"tasks",taskId),binding=find(m_data,"bindings",task["binding"].toString());
    LocalAssignmentContext ctx;QString error;
    if(task.isEmpty() || !validateBinding(binding,&ctx,&error) ||
       !context(binding["assignment"].toString(),binding["grant"].toString(),ctx.workspaceId,"conversation.read",&ctx,&error))return out;
    for(const auto &entry:m_data.value("participations").toArray()) {
        auto request=entry.toObject();if(request["task"]!=taskId || !participationReadable(request,&error))continue;
        if(request["kind"].toInt()>=4 && request["state"]!=3 &&
           (request["source"]!=orchestration::participationSourceDigest(task) || (task["state"]!=3 && task["state"]!=4)))request["state"]=4;
        out.append(request.toVariantMap());
    }
    return out;
}
bool TeamRuntime::prepareParticipationChoice(const QString &session,const QString &id,int option) {
    // 选择候选只准备聊天草稿，用户仍需确认发送；不会直接完成请求或授予权限。
    const auto request=participationContext(session);
    const auto options=request.value("options").toList();
    if(!writable() || request.value("id").toString()!=id || request.value("kind").toInt()!=5 ||
       (request.value("state").toInt()!=0 && request.value("state").toInt()!=5) || option<0 || option>=options.size())return false;
    if (!resumeParticipationTag(session,id)) return false;
    m_host.chat.setDraft(m_host.chat.draft()+(m_host.chat.draft().isEmpty()?QString{}:QStringLiteral("\n"))+options[option].toString());
    emit changed();return true;
}
}
