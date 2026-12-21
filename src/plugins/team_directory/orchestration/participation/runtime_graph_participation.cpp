#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "human_participation.h"
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
bool TeamRuntime::participationReadable(const QJsonObject &request,QString *error) {
    if(request["kind"].toInt()>=4) {
        const auto task=find(m_data,"tasks",request["task"].toString()),binding=find(m_data,"bindings",task["binding"].toString());
        LocalAssignmentContext ctx;
        if(task.isEmpty() || !validateBinding(binding,&ctx,error) || ctx.projectId!=task["project"].toString() || ctx.workspaceId!=task["workspace"].toString())return false;
        for(const auto &cap:{"conversation.read","conversation.send","artifact.read"})
            if(!context(binding["assignment"].toString(),binding["grant"].toString(),ctx.workspaceId,cap,&ctx,error))return false;
        return true;
    }
    if(request["kind"]!=3)return true;
    const auto run=find(m_data,"graphRuns",request["flow"].toString());
    const auto token=request.contains("context")?request["context"].toObject()["token"].toObject():find(run,"tokens",request["task"].toString());
    const auto binding=find(m_data,"bindings",request["binding"].toString());
    LocalAssignmentContext ctx;
    if(run.isEmpty() || token.isEmpty() || !validateBinding(binding,&ctx,error) || ctx.projectId!=run["project"].toString()) {
        if(error->isEmpty())*error=QStringLiteral("人工参与节点或员工归属已变化。");return false;
    }
    // 读取前置成果按接收员工的授权核对，不借用成果生产者的权限。
    for(const auto &capability:{"conversation.read","conversation.send","artifact.read"})
        if(!context(binding["assignment"].toString(),binding["grant"].toString(),ctx.workspaceId,capability,&ctx,error))return false;
    for(const auto &v:token["context"].toArray()) {
        const auto task=find(m_data,"tasks",v.toString());
        LocalAssignmentContext source;
        if(task.isEmpty() || task["project"]!=run["project"] ||
            !context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"artifact.read",&source,error)) {
            if(error->isEmpty())*error=QStringLiteral("当前员工无法读取审批节点的前置成果。");return false;
        }
    }
    return true;
}
QVariantList TeamRuntime::graphParticipationContexts(const QString &id,const QString &tokenId) {
    const auto run=find(m_data,"graphRuns",id),token=find(run,"tokens",tokenId);
    if(run["state"]!=1 || token["state"]!=2)return {};
    QVariantList result;QSet<QString> seen;
    const auto bindings=run["bindings"].toObject();
    for(auto it=bindings.begin();it!=bindings.end();++it) {
        const auto bindingId=it.value().toString();
        if(seen.contains(bindingId))continue;seen.insert(bindingId);
        QString error;
        if(!participationReadable({{"kind",3},{"flow",id},{"task",tokenId},{"binding",bindingId}},&error))continue;
        const auto binding=find(m_data,"bindings",bindingId);
        result.append(QVariantMap{{"binding",bindingId},{"label",binding["name"].toString().isEmpty()?it.key():binding["name"].toString()}});
    }
    return result;
}
QVariantMap TeamRuntime::openGraphParticipation(const QString &id,const QString &tokenId,const QString &bindingId) {
    reload();
    const auto requestId=ensureGraphParticipation(id,tokenId,bindingId);
    if(requestId.isEmpty())return {{"error",m_error}};
    return openParticipationRequest(tokenId,requestId);
}
void TeamRuntime::syncGraphParticipation() {
    // 等待节点主动生成通知来源，不能要求先手动打开审批才能发现待办。
    // 只有唯一可读员工时自动绑定；多员工仍由用户选择，避免隐式转交审批资料。
    for(const auto &value:m_data.value("graphRuns").toArray()) {
        const auto run=value.toObject();if(run["state"]!=1)continue;
        for(const auto &item:run["tokens"].toArray()) {
            const auto token=item.toObject();if(token["state"]!=2)continue;
            bool exists=false;
            for(const auto &v:m_data.value("participations").toArray()) {
                const auto request=v.toObject();
                if(request["kind"]==3 && request["flow"]==run["id"] && request["task"]==token["id"]) {exists=true;break;}
            }
            if(exists)continue;
            const auto contexts=graphParticipationContexts(run["id"].toString(),token["id"].toString());
            if(contexts.size()!=1)continue;
            ensureGraphParticipation(run["id"].toString(),token["id"].toString(),contexts.first().toMap()["binding"].toString());
            // 一轮只补一个请求，下轮从已保存账本继续，避免遍历期间重复写入。
            return;
        }
    }
}
QString TeamRuntime::ensureGraphParticipation(const QString &id,const QString &tokenId,const QString &bindingId) {
    bool eligible=false;
    for(const auto &v:graphParticipationContexts(id,tokenId))if(v.toMap()["binding"]==bindingId)eligible=true;
    if(!eligible){m_error=QStringLiteral("请选择具有当前节点成果读取权限的员工。");return {};}
    const auto run=find(m_data,"graphRuns",id),token=find(run,"tokens",tokenId);
    const auto source=orchestration::graphParticipationSource(run,token,bindingId);
    const auto node=find(run["graph"].toObject(),"nodes",token["node"].toString());
    QString document=run["goal"].toString()+"\n\n"+node["name"].toString()+"\n"+node["prompt"].toString();
    for(const auto &v:token["context"].toArray()) {
        const auto task=find(m_data,"tasks",v.toString());
        document+=(QStringLiteral("\n\n前置任务 ")+v.toString()+"\n"+task["result"].toString()).left(qMax(0,32768-int(document.size())));
    }
    const QJsonObject snapshot{{"token",token},{"document",document.left(32768)}};
    const auto requestId=QUuid::createUuidV5(QUuid(tokenId),source.toUtf8()).toString(QUuid::WithoutBraces);
    if(!find(m_data,"participations",requestId).isEmpty())return requestId;
    if(!commit([&](QJsonObject &root,QString *error){
        const auto current=find(root,"graphRuns",id),currentToken=find(current,"tokens",tokenId);
        if(current["state"]!=1 || currentToken["state"]!=2 || orchestration::graphParticipationSource(current,currentToken,bindingId)!=source) {
            *error=QStringLiteral("审批节点已变化，请重新打开当前节点。");return false;
        }
        if(!find(root,"participations",requestId).isEmpty())return true;
        auto rows=root["participations"].toArray();
        if(rows.size()>=512){*error=QStringLiteral("人工参与记录已达到容量上限，原记录继续保留。");return false;}
        const auto stamp=now();
        rows.append(QJsonObject{{"id",requestId},{"task",tokenId},{"flow",id},{"revision",run["version"]},
            {"source",source},{"context",snapshot},{"binding",bindingId},{"kind",3},{"policy",2},{"state",0},
            {"title",QStringLiteral("流程审批意见")},{"question",QStringLiteral("请在聊天中说明是否继续及具体意见；只有此节点的后续分支等待，其他分支继续执行。明确拒绝并停止将结束整个流程，修改建议先讨论澄清。")},
            {"session",""},{"replies",QJsonArray{}},{"createdAt",stamp},{"updatedAt",stamp}});
        // 只在首次创建审批请求时读取批次固定的时限，保留后续单独调整的提醒。
        auto timing=current["graph"].toObject()["approvalTiming"].toObject();
        if(!timing.isEmpty()) {
            auto request=rows.last().toObject();
            timing["deliveredLevel"]=-1;
            request["attention"]=timing;
            rows[rows.size()-1]=request;
        }
        root["participations"]=rows;root["version"]=5;return true;
    }))return {};
    return requestId;
}
}
