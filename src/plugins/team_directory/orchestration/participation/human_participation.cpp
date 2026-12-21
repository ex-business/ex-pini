#include "human_participation.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "domain/ipc/protocol.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
using namespace runtime_detail;
namespace {
bool boundedText(const QJsonValue &v, int limit, bool empty = false) {
    return v.isString() && (empty || !v.toString().trimmed().isEmpty()) &&
           v.toString().size() <= limit && !v.toString().contains(QChar::Null);
}
bool canonicalId(const QJsonValue &v) {
    const QUuid id(v.toString());
    return v.isString() && !id.isNull() && id.toString(QUuid::WithoutBraces) == v;
}
}
bool validInformationRequest(const QJsonObject &r) {
    if(!ipc::integer(r["kind"],4,5) || !boundedText(r["title"],120) || !boundedText(r["question"],4096) || !r["options"].isArray())return false;
    const auto options=r["options"].toArray();
    if(r["kind"]==4)return options.isEmpty();
    if(options.size()<2 || options.size()>6)return false;
    QSet<QString> labels;
    for(const auto &v:options){if(!boundedText(v,240) || labels.contains(v.toString().trimmed()))return false;labels.insert(v.toString().trimmed());}
    return true;
}
QString participationSourceDigest(const QJsonObject &task) {
    // 请求绑定具体执行与成果；相同标题、同一员工或同一会话均不能替代版本身份。
    const QJsonObject source{{"task",task["id"]},{"workflow",task["workflow"]},
        {"run",task["run"]},{"binding",task["binding"]},{"result",task["result"]}};
    return QString::fromLatin1(QCryptographicHash::hash(QJsonDocument(source).toJson(QJsonDocument::Compact),
                                                       QCryptographicHash::Sha256).toHex());
}
QString graphParticipationSource(const QJsonObject &run,const QJsonObject &token,const QString &binding) {
    return digest({{"run",run["id"]},{"version",run["version"]},{"token",token},{"binding",binding}});
}
QJsonObject participationRecord(const QJsonObject &root,const QJsonObject &request) {
    if(request["kind"]!=3)return find(root,"tasks",request["task"].toString());
    // 通用审批是控制令牌，不伪造Agent执行任务；这里只适配统一会话读取上下文。
    const auto run=find(root,"graphRuns",request["flow"].toString());
    const auto snapshot=request["context"].toObject();
    if(run.isEmpty() || snapshot.isEmpty())return {};
    return {{"id",request["task"]},{"binding",request["binding"]},{"workflow",run["id"]},{"result",snapshot["document"]}};
}
bool validParticipations(const QJsonObject &root) {
    if (!root.contains("participations")) return true;
    const auto rows = root["participations"].toArray();
    if (root["version"] != 5 || !root["participations"].isArray() || rows.size() > 512) return false;
    static const QRegularExpression hash("^[a-f0-9]{64}$");
    QSet<QString> ids, sessions;
    for (const auto &v : rows) {
        const auto r=v.toObject();
        const auto task=participationRecord(root,r);
        const bool graph=r["kind"]==3, general=r["kind"].toInt()>=4;
        const auto flow=find(root,graph?"graphRuns":"requirementFlows",r["flow"].toString());
        // 回执随原请求落盘，旧请求没有回执时不推断操作人或时间。
        if (r.contains("receipt")) {
            const auto receipt=r["receipt"].toObject();
            if(general || r["state"]!=int(ParticipationState::Handled) || receipt.size()!=4 ||
               !ipc::integer(receipt["decision"],1,2) || receipt["actor"]!="local-user" ||
               receipt["at"]!=r["updatedAt"] || !receipt["message"].isString() ||
               receipt["message"].toString()!=r["replies"].toArray().at(r["replies"].toArray().size()-1).toObject()["message"].toString())return false;
        }
        if (r.size()!=(r.contains("receipt")?1:0)+((graph?16:general?15:14)+(r.contains("attention")?1:0)) || !canonicalId(r["id"]) || ids.contains(r["id"].toString()) || task.isEmpty() || (!general && flow.isEmpty()) ||
            r["revision"] != (general?QJsonValue(1):flow[graph?"version":"revision"]) || !boundedText(r["source"],64) || !hash.match(r["source"].toString()).hasMatch() ||
            !ipc::integer(r["kind"],1,5) || !ipc::integer(r["policy"],1,2) || !ipc::integer(r["state"],0,5) ||
            !boundedText(r["title"],120) || !boundedText(r["question"],4096) || !boundedText(r["session"],128,true) ||
            (!r["session"].toString().isEmpty() && (!canonicalId(r["session"]) || sessions.contains(r["session"].toString()))) ||
            !r["replies"].isArray() || r["replies"].toArray().size()>32 ||
            !QDateTime::fromString(r["createdAt"].toString(),Qt::ISODateWithMs).isValid() ||
            !QDateTime::fromString(r["updatedAt"].toString(),Qt::ISODateWithMs).isValid()) return false;
        if(r.contains("attention")) {
            const auto timing=r["attention"].toObject();
            if(timing.size()!=3 || !ipc::integer(timing["remindSeconds"],60,604800) ||
                !ipc::integer(timing["escalateSeconds"],120,1209600) || timing["escalateSeconds"].toInt()<=timing["remindSeconds"].toInt() ||
                !ipc::integer(timing["deliveredLevel"],-1,2))return false;
        }
        // 请求来源必须属于本需求的评审或整体验收，不接受任意任务ID拼接。
        bool belongs=false;
        if(general) {
            if(!validInformationRequest(r) || r["policy"]!=2 || !canonicalId(r["flow"]) || task["workflow"]!=r["flow"])return false;
            belongs=true;
        } else if(graph) {
            const auto snapshot=r["context"].toObject(),token=snapshot["token"].toObject();
            const auto node=find(flow["graph"].toObject(),"nodes",token["node"].toString());
            if(!canonicalId(r["binding"]) || !canonicalId(r["task"]) || snapshot.size()!=2 ||
                !boundedText(snapshot["document"],32768,true) || token["id"]!=r["task"] || token["state"]!=2 ||
                node["kind"]!=5 || !token["context"].isArray() ||
                r["source"]!=graphParticipationSource(flow,token,r["binding"].toString()))return false;
            for(const auto &taskId:token["context"].toArray()) {
                const auto prior=find(root,"tasks",taskId.toString());
                if(!canonicalId(taskId) || prior.isEmpty() || prior["project"]!=flow["project"])return false;
            }
            const auto bindings=flow["bindings"].toObject();
            for(auto it=bindings.begin();it!=bindings.end();++it)if(it.value()==r["binding"])belongs=true;
        } else if(r["kind"]==1) belongs=flow["planning"].toArray().contains(task["workflow"]) && task["plan"].toObject()["key"]=="review";
        else for(const auto &a:flow["acceptance"].toArray())
            if(a.toObject()["workflow"]==task["workflow"] && task["plan"].toObject()["key"]=="acceptance")belongs=true;
        if(!belongs)return false;
        ids.insert(r["id"].toString());
        if(!r["session"].toString().isEmpty())sessions.insert(r["session"].toString());
        QSet<QString> messages;
        for(const auto &entry:r["replies"].toArray()) {
            const auto reply=entry.toObject();
            if(reply.contains("targets")) {
                if(r["kind"]!=int(ParticipationKind::Acceptance) || reply["decision"]!=int(ParticipationDecision::Rework) ||
                   !reply["targets"].isArray() || reply["targets"].toArray().size()>12)return false;
                QSet<QString> targets;
                for(const auto &target:reply["targets"].toArray()){
                    if(!canonicalId(target) || targets.contains(target.toString()))return false;
                    targets.insert(target.toString());
                }
            }
            if(reply.size()!=7+(reply.contains("targets")?1:0) || !canonicalId(reply["message"]) || messages.contains(reply["message"].toString()) ||
                !boundedText(reply["text"],8192) || !ipc::integer(reply["state"],0,5) ||
                !ipc::integer(reply["decision"],0,2) || !boundedText(reply["result"],4096,true) ||
                !boundedText(reply["run"],128,true) || (!reply["run"].toString().isEmpty() && !canonicalId(reply["run"])) ||
                !QDateTime::fromString(reply["createdAt"].toString(),Qt::ISODateWithMs).isValid())return false;
            messages.insert(reply["message"].toString());
        }
    }
    return true;
}
QJsonObject participationVerdict(const QString &textValue,const QString &request,QString *error) {
    error->clear();
    auto content=textValue.trimmed();
    if(content.startsWith("```json\n") && content.endsWith("\n```"))content=content.mid(8,content.size()-12);
    QJsonParseError parse;
    const auto doc=QJsonDocument::fromJson(content.toUtf8(),&parse);
    const auto r=doc.object();
    if(content.size()>8192 || parse.error!=QJsonParseError::NoError || !doc.isObject() || (r.size()!=4 && r.size()!=5) ||
        r["version"]!=1 || r["request"]!=request || !ipc::integer(r["decision"],0,2) || !boundedText(r["summary"],4096)) {
        *error=QStringLiteral("人工意见处理结果格式无效，请继续澄清；未改变流程状态。");return {};
    }
    if(r.size()==5) {
        if(!r["tasks"].isArray() || r["tasks"].toArray().size()>12) { *error=QStringLiteral("返工任务范围无效。");return {}; }
        QSet<QString> tasks;
        for(const auto &v:r["tasks"].toArray()) {
            if(!canonicalId(v) || tasks.contains(v.toString())) { *error=QStringLiteral("返工任务标识无效或重复。");return {}; }
            tasks.insert(v.toString());
        }
    }
    return r;
}
}
