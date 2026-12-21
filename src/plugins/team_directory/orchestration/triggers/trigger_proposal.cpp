#include "trigger_router.h"
#include "trigger_ingress.h"
#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "domain/ipc/protocol.h"
#include <QRegularExpression>
#include <QUuid>
namespace exagent::teams::orchestration {
using namespace runtime_detail;
QJsonObject TriggerRouter::proposalContext(const QString &session,QString *error) {
    const auto extension=m_host.chat.agent()->sessionExtension(session,"configuration-chat");
    if(extension["kind"]!=2){*error=QStringLiteral("触发方案只能在流程配置会话中确认。");return {};}
    m_runtime.reload();
    const auto binding=find(m_runtime.m_data,"bindings",extension["binding"].toString());
    LocalAssignmentContext ctx;
    if(!m_runtime.validateBinding(binding,&ctx,error))return {};
    const auto location=m_host.chat.agent()->networkSessionIdentity(session);
    if(location["project"]!=ctx.projectId || location["workspace"]!=ctx.workspaceId || extension["owner"]!=ctx.projectId){*error=QStringLiteral("流程配置会话归属已变化。");return {};}
    const QJsonObject scope{{"binding",binding["id"]},{"project",ctx.projectId},{"flowVersion",0}};
    if(!authorize(scope,error))return {};
    return scope;
}
QVariantMap TriggerRouter::preview(const QString &session,const QString &message) {
    QString error;
    const auto *source=m_host.chat.conversationMessage(session,message,&error);
    if(!source || !source->content.contains("```pini-trigger"))return {};
    const auto failure=[](const QString &why){return QVariantMap{{"kind",6},{"state",2},{"error",why}};};
    if(source->role!=MessageRole::Assistant || source->status!=MessageStatus::Complete || m_host.chat.agent()->activeSession(session))return failure(QStringLiteral("请等待触发方案生成完成。"));
    const auto content=source->content;
    if(content.contains("```pini-config"))return failure(QStringLiteral("请将流程图方案与触发方案分成两条消息，分别预览确认。"));
    if(content.size()>32768)return failure(QStringLiteral("触发方案过长，请分开配置。"));
    const auto scope=proposalContext(session,&error);if(scope.isEmpty())return failure(error);
    static const QRegularExpression expression(QStringLiteral("(?:^|\\n)```pini-trigger[ \\t]*\\r?\\n([\\s\\S]*?)\\r?\\n```[ \\t]*(?=\\n|$)"));
    auto matches=expression.globalMatch(content);
    if(!matches.hasNext())return failure(QStringLiteral("触发方案格式不完整。"));
    QJsonParseError parse;const auto doc=QJsonDocument::fromJson(matches.next().captured(1).toUtf8(),&parse);
    if(matches.hasNext() || parse.error!=QJsonParseError::NoError || !doc.isObject())return failure(QStringLiteral("每条消息只能包含一个有效触发方案。"));
    const auto input=doc.object();
    if(input.keys()!=QStringList({"id","payload","revision","schema"}) || input["schema"]!=1 || !ipc::integer(input["revision"],0,999999999) || !input["id"].isString() || !input["payload"].isObject())return failure(QStringLiteral("触发方案字段无效。"));
    auto payload=input["payload"].toObject();
    const QStringList keys{"aggregationMs","capacity","condition","connection","flowVersion","kind","name","routeMode","schedule","state"};
    auto base=payload;
    base.remove("resultOutlet");
    if(base.keys()!=keys)return failure(QStringLiteral("触发规则字段不完整或存在未知字段。"));
    reload();if(!m_error.isEmpty())return failure(m_error);
    const auto id=input["id"].toString().isEmpty()?QUuid::createUuidV5(QUuid("ed563c33-4253-4a48-bdb5-91f46a8427e6"),(session+":"+message).toUtf8()).toString(QUuid::WithoutBraces):input["id"].toString();
    const auto old=find(m_data,"triggers",id);const int expected=input["revision"].toInt();
    if(old.isEmpty() && payload["state"]!=0)return failure(QStringLiteral("新触发器必须先保存草稿，再单独确认启用。"));
    if(!old.isEmpty() && (old["project"]!=scope["project"] || old["binding"]!=scope["binding"]))return failure(QStringLiteral("方案不能修改其他上下文的触发器。"));
    // 已配置主动投递时，改变查询范围也会改变回调正文，需从展示目标的出口预览确认。
    if(!old["deliveryTarget"].toString().isEmpty() && payload.contains("resultOutlet")
       && payload["resultOutlet"]!=old.value("resultOutlet").toInt(2))
        return failure(QStringLiteral("请在输出与回复中核对投递目标后修改范围。"));
    QJsonObject record=payload;
    record["id"]=id;record["project"]=scope["project"];record["binding"]=scope["binding"];
    record["revision"]=expected+1;record["createdAt"]=old.isEmpty()?QJsonValue(now()):old["createdAt"];record["updatedAt"]=now();
    if(!TriggerStore::validTrigger(record,&error) || !authorize(record,&error))return failure(error);
    // 重启后通过确定性ID和完整字段比较识别已应用方案，不能仅凭UI内存回执判断。
    bool applied=!old.isEmpty() && old["revision"]==expected+1;
    for(auto it=payload.begin();it!=payload.end();++it)applied=applied && old[it.key()]==it.value();
    if(!applied && (old.isEmpty()?0:old["revision"].toInt())!=expected)return failure(QStringLiteral("触发配置已变化，请重新生成方案。"));
    QVariantList rows;
    const auto shown=[](const QJsonValue &v){return v.isObject()?QString::fromUtf8(QJsonDocument(v.toObject()).toJson(QJsonDocument::Compact)):v.isString()?v.toString():v.isUndefined()?QStringLiteral("—"):QString::number(v.toInt());};
    for(auto it=payload.begin();it!=payload.end();++it)if(old[it.key()]!=it.value() || applied)rows.append(QVariantMap{{"field",it.key()},{"before",it.key()=="resultOutlet" && !old.isEmpty() && !old.contains("resultOutlet") ? QString::number(int(ResultOutlet::Source)) : shown(old[it.key()])},{"after",shown(it.value())}});
    // 兼容旧规则缺省的全文查询，同时让预览和回执都显示真实可读范围。
    if(record["kind"]==int(TriggerKind::Message) && !payload.contains("resultOutlet")) {
        const auto effective=old.value("resultOutlet").toInt(int(ResultOutlet::Source));
        rows.append(QVariantMap{{"field","resultOutlet"},{"before",old.isEmpty()?QStringLiteral("—"):QString::number(effective)},
                                {"after",QString::number(effective)}});
    }
    const auto token=digest({{"session",session},{"message",message},{"content",content},{"before",old}});
    if(m_proposals.size()>=64)m_proposals.clear();
    m_proposals.insert(token,{{"session",session},{"message",message},{"record",record},{"revision",expected}});
    return {{"kind",6},{"revision",expected},{"state",applied?1:0},{"scope",record["name"].toString()},{"rows",rows},{"token",token}};
}
QVariantMap TriggerRouter::apply(const QString &token) {
    const auto prior=m_proposals.value(token);
    if(prior.isEmpty())return {{"error",QStringLiteral("预览已失效，请重新检查方案。")}};
    const auto fresh=preview(prior["session"].toString(),prior["message"].toString());
    if(fresh["state"]==1)return {{"ok",true}};
    if(fresh.contains("error") || fresh["token"]!=token)return {{"error",fresh.value("error",QStringLiteral("配置或方案已变化，请重新预览。"))}};
    const auto plan=m_proposals.value(token);
    if(!save(plan["record"].toObject().toVariantMap(),plan["revision"].toInt()))return {{"error",m_error}};
    return {{"ok",true}};
}
QVariantMap TriggerRouter::configureOutlet(const QString &session,const QString &id,int revision,int outlet,int document,const QString &target,bool apply) {
    // 预览和确认均重新校验当前会话归属；只允许改出口，不在此启用监听、切换连接或重放事件。
    QString error;
    const auto scope=proposalContext(session,&error);
    if(scope.isEmpty())return {{"error",error}};
    reload();
    if(!m_error.isEmpty())return {{"error",m_error}};
    auto record=find(m_data,"triggers",id);
    if(record.isEmpty() || record["binding"]!=scope["binding"] || record["project"]!=scope["project"]
       || record["revision"]!=revision || record["kind"]!=int(TriggerKind::Message))
        return {{"error",QStringLiteral("触发配置已变化，请重新读取后确认。")}};
    record["resultOutlet"]=outlet;
    record["document"]=document;
    record["deliveryTarget"]=target;
    if(!target.isEmpty()) {
        bool found=false;
        for(const auto &choice:deliveryTargets(record))
            if(choice.toMap()["key"].toString()==target){
                if(choice.toMap().contains("channel") && outlet==1)return {{"error",QStringLiteral("仅本地保留，不能外发。")}};
                found=true;
            }
        if(!found)return {{"error",QStringLiteral("投递目标已变化或未授权，请重新读取。")}};
    }
    record["revision"]=revision+1;
    record["updatedAt"]=now();
    if(!TriggerStore::validTrigger(record,&error) || !authorize(record,&error))return {{"error",error}};
    if(apply && !save(record.toVariantMap(),revision))return {{"error",m_error}};
    return {{"ok",true}};
}
QVariantMap TriggerRouter::overview(const QString &session) {
    QString error;const auto scope=proposalContext(session,&error);
    if(scope.isEmpty())return {{"error",error}};
    reload();if(!m_error.isEmpty())return {{"error",m_error}};
    QVariantList triggers,events;QSet<QString> ids;
    for(const auto &v:m_data["triggers"].toArray()) {
        const auto t=v.toObject();if(t["project"]!=scope["project"] || t["binding"]!=scope["binding"])continue;
        auto display=t.toVariantMap();
        if(t["kind"]==int(TriggerKind::Message)) {
            display["deliveryTargets"]=deliveryTargets(t);
            const auto listener=m_ingress?m_ingress->status():QJsonObject{};
            // 仅为当前授权触发器显示连接状态，其他项目的监听地址不跨上下文暴露。
            display["listener"]=listener.value("trigger")==t["id"]?listener.toVariantMap():QVariantMap{{"state",0}};
        }
        ids.insert(t["id"].toString());triggers.append(display);
    }
    const auto all=m_data["events"].toArray();
    for(int i=all.size()-1;i>=0 && events.size()<32;--i) {
        auto event=all[i].toObject();if(!ids.contains(event["trigger"].toString()))continue;
        QString resultError;
        if(!resultReadable(event,&resultError))event["result"]=resultError;
        auto route=find(m_data,"routes",event["route"].toString());
        // 接管期间新消息尚未派发，仍应显示既有对象会话的恢复入口；只投影，不伪造派发记录。
        if(route.isEmpty() && event["state"]==int(TriggerEventState::Queued)) {
            const auto snapshot=event["snapshot"].toObject();
            const auto object=snapshot["routeMode"]==int(RouteMode::NewGoal)?event["id"]:event["object"];
            for(const auto &value:m_data["routes"].toArray()) {
                const auto candidate=value.toObject();
                if(candidate["trigger"]==event["trigger"] && candidate["project"]==snapshot["project"] &&
                   candidate["connection"]==snapshot["connection"] && candidate["object"]==object) {
                    route=candidate;event["route"]=route["id"];break;
                }
            }
        }
        event.remove("snapshot");event.remove("fingerprint");event.remove("prompt");
        event["takeover"]=route.value("state").toInt(0);
        events.append(event.toVariantMap());
    }
    return {{"project",scope["project"].toString()},{"triggers",triggers},{"events",events}};
}
QVariantMap TriggerRouter::openRoute(const QString &session,const QString &id) {
    QString error;const auto scope=proposalContext(session,&error);
    if(scope.isEmpty())return {{"error",error}};
    reload();const auto route=find(m_data,"routes",id),t=find(m_data,"triggers",route["trigger"].toString());
    if(t["project"]!=scope["project"] || t["binding"]!=scope["binding"] || !sessionMatches(t,route,&error))return {{"error",error.isEmpty()?QStringLiteral("路由不属于当前上下文。"):error}};
    m_host.chat.selectSession(route["session"].toString());
    emit conversationOpened();
    return {{"session",route["session"].toString()}};
}
bool TriggerRouter::acknowledge(const QString &id,const QString &note) {
    if(note.trimmed().isEmpty() || note.size()>4096){m_error=QStringLiteral("请填写人工核对结果。");emit changed();return false;}
    return write([&](QJsonObject &root,QString *error){
        auto e=find(root,"events",id);
        if(e["state"]!=4 || !authorize(e["snapshot"].toObject(),error)){if(error->isEmpty())*error=QStringLiteral("事件不在待核对状态。");return false;}
        const auto route=find(root,"routes",e["route"].toString());
        if(!route.isEmpty() && m_host.chat.agent()->activeSession(route["session"].toString())){*error=QStringLiteral("会话仍在执行，请先结束运行。");return false;}
        if(e["snapshot"].toObject()["flowVersion"].toInt()>0 && !e["run"].toString().isEmpty()) {
            const auto graph=find(m_runtime.m_data,"graphRuns",e["run"].toString());
            if(graph.isEmpty() || (graph["state"]!=4 && graph["state"]!=5 && graph["state"]!=6)){*error=QStringLiteral("图流程仍在执行或待核对，请先在原批次结束运行。");return false;}
            for(const auto &v:m_runtime.m_data["tasks"].toArray()) {
                const auto task=v.toObject();if(task["workflow"]!=e["run"])continue;
                if((task["state"]!=4 && task["state"]!=5 && task["state"]!=6) || m_host.chat.agent()->activeSession(find(m_runtime.m_data,"bindings",task["binding"].toString())["session"].toString())){*error=QStringLiteral("图流程仍有在途或未知任务，请先核对原任务。");return false;}
            }
        }
        e["state"]=5;e["result"]=QStringLiteral("人工核对，结束本次派发；未自动重放。\n")+note;e["updatedAt"]=now();
        return replace(root,"events",e);
    });
}

}
