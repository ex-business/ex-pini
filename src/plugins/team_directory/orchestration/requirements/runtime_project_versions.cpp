#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "project_version.h"
#include "plugins/team_directory/orchestration/documents/node_outputs.h"
#include "plugins/team_directory/orchestration/documents/task_document_notes.h"
#include "requirement_flow.h"
#include "plugins/team_directory/orchestration/workflow_control.h"
#include <QtConcurrent/QtConcurrentRun>
#include <QCryptographicHash>
#include <QDateTime>
#include <QJsonDocument>
#include <QSet>
#include <algorithm>
namespace exagent::teams {
using namespace runtime_detail;
namespace {
QString refKey(const QJsonObject &r) {return r["id"].toString()+":"+QString::number(r["revision"].toInt());}
int phaseFor(const QJsonObject &t) {
    const auto key=t["plan"].toObject()["key"].toString();
    if(key=="acceptance")return 6;if(key=="analysis")return 1;if(key=="decomposition")return 2;if(key=="review")return 3;if(key=="validation")return 5;return 4;
}
}
QString TeamRuntime::saveProjectVersion(const QVariantMap &request) {
    const auto input=QJsonObject::fromVariantMap(request);
    const auto *project=m_host.chat.projects()->catalog.find(input["project"].toString());
    if(!writable() || !project || project->id==ProjectCatalog::inboxId() || project->kind()!=ProjectKind::Normal) {m_versionError=QStringLiteral("请在可写项目中管理交付版本。");emit changed();return {};}
    // 与调度共用当前宿主所有权；读取最新账本确认冻结修订和验收结果，不修改原任务状态。
    QString error;const auto runtime=m_store.read(&error);
    const auto id=error.isEmpty()?m_versions.save(input,runtime,&error):QString{};
    m_versionError=error;QString readError;const auto saved=m_versions.read(&readError);if(readError.isEmpty())m_versionData=saved;emit changed();return id;
}
bool TeamRuntime::annotateProjectDocument(const QVariantMap &request) {
    if(!writable()){m_versionError=QStringLiteral("请在可写项目中管理交付版本。");emit changed();return false;}
    QString error;const auto runtime=m_store.read(&error);
    const auto task=find(runtime,"tasks",request.value("task").toString());
    const auto binding=find(runtime,"bindings",task["binding"].toString());
    LocalAssignmentContext access;
    // 旧版本看板保存也重新核权，不能通过旧窗口给已撤权的共享成果追加批注。
    if(error.isEmpty() && !m_host.chat.projects()->catalog.find(task["project"].toString()))error=QStringLiteral("文档批注参数无效。");
    const bool allowed=error.isEmpty() && context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"artifact.read",&access,&error);
    const bool ok=allowed && m_versions.annotate(QJsonObject::fromVariantMap(request),runtime,&error);
    m_versionError=error;QString readError;const auto saved=m_versions.read(&readError);if(readError.isEmpty())m_versionData=saved;emit changed();return ok;
}
QVariantList TeamRuntime::projectVersionBoard(const QString &project) const {
    // 先按需求修订和执行批次建索引，避免看板逐卡反复扫描整个运行账本。
    QHash<QString,QJsonObject> requirements,flows,bindings;
    QHash<QString,QJsonArray> tasks,logicalTasks;
    QHash<QString,QVariantMap> flowDetails;
    for(const auto &v:m_data.value("requirements").toArray()){const auto o=v.toObject();if(o["project"]==project)requirements.insert(o["id"].toString(),o);}
    for(const auto &v:m_data.value("requirementFlows").toArray()){const auto o=v.toObject();if(requirements.contains(o["requirement"].toString()))flows.insert(o["requirement"].toString()+":"+QString::number(o["revision"].toInt()),o);}
    for(const auto &v:m_data["tasks"].toArray()){const auto o=v.toObject();if(o["project"]==project)tasks[o["workflow"].toString()].append(o);}
    for(const auto &v:m_data["bindings"].toArray()){const auto o=v.toObject();bindings.insert(o["id"].toString(),o);}
    for(auto i=flows.cbegin();i!=flows.cend();++i)flowDetails.insert(i.key(),requirementFlowDetails(i.value()["id"].toString()));
    for(const auto &v:m_data.value("projectTasks").toArray()){const auto o=v.toObject();if(o["project"]==project)logicalTasks[o["requirement"].toString()+":"+QString::number(o["requirementVersion"].toInt())].append(o);}
    const auto config=QJsonObject::fromVariantMap(m_directory.data());QHash<QString,QString> names;
    for(const auto &collection:{"positions","members"})for(const auto &v:config[collection].toArray()){const auto o=v.toObject();names.insert(o["id"].toString(),o["name"].toString());}
    QHash<QString,QString> assignmentMembers;for(const auto &v:config["assignments"].toArray()){const auto a=v.toObject();assignmentMembers.insert(a["id"].toString(),a["memberId"].toString());}
    QVariantList out;
    for(const auto &value:m_versionData["releases"].toArray()) {
        auto release=value.toObject();if(release["project"]!=project)continue;
        QJsonArray refs,rows,gates;QList<QJsonObject> orderedRows;QHash<QString,int> flowControls,reviewThresholds;QHash<QString,QString> jobNames;QSet<QString> current,all;int phase=7,accepted=0,blocked=0,paused=0,cancelled=0,missing=0;
        // 展示层按需求中任务的稳定顺序配对开发与测试，不按重试时间重排或改变派发顺序。
        QHash<QString, int> jobOrder;
        int nextJob = 0;
        QSet<QString> acceptanceRuns;
        QString updated=release["updatedAt"].toString();
        for(const auto &v:release["requirements"].toArray()) {
            auto ref=v.toObject();const auto parent=requirements.value(ref["id"].toString());const auto versions=parent["versions"].toArray();
            const int index=ref["revision"].toInt()-1;
            ref["name"]=index>=0 && index<versions.size()?versions[index].toObject()["name"]:QJsonValue(QStringLiteral("需求记录不可用"));
            const auto flow=flows.value(refKey(ref));int p=0;
            if(!flow.isEmpty()) {
                const auto detail=flowDetails.value(refKey(ref));p=detail.value("phase").toInt();
                ref["flow"]=flow["id"];ref["phase"]=p;ref["detail"]=flow["detail"];
                if(flow["state"]==1 && ((flow["jobs"].toArray().size()>0 && flow["deliveryConsent"]==0) || (p==6 && detail.value("acceptanceReady").toBool())))
                    gates.append(QJsonObject{{"requirement",ref["id"]},{"revision",ref["revision"]},{"phase",p==6?6:4},{"title",p==6?QStringLiteral("等待需求验收"):QStringLiteral("等待开发放行")}});
                if(flow["state"]==4)++accepted;if(flow["state"]==5)++blocked;if(flow["state"]==2)++paused;if(flow["state"]==3)++cancelled;
                for(const auto &w:orchestration::requirementFlowWorkflows(flow))flowControls.insert(w.toString(),flow["state"].toInt());
                const auto planning=flow["planning"].toArray();for(const auto &w:planning){all.insert(w.toString());reviewThresholds.insert(w.toString(),flow["minScore"].toInt());}if(!planning.isEmpty())current.insert(planning.last().toString());
                const auto acceptance=flow["acceptance"].toArray();
                for (const auto &r : acceptance) {
                    const auto run = r.toObject()["workflow"].toString();
                    all.insert(run);
                    acceptanceRuns.insert(run);
                }
                if(!acceptance.isEmpty())current.insert(acceptance.last().toObject()["workflow"].toString());
                for (const auto &j : flow["jobs"].toArray()) {
                    const auto attempts = j.toObject()["attempts"].toArray();
                    for (const auto &w : attempts) {
                        all.insert(w.toString());
                        jobNames.insert(w.toString(), j.toObject()["title"].toString());
                        jobOrder.insert(w.toString(), nextJob);
                    }
                    ++nextJob;
                    if (!attempts.isEmpty()) current.insert(attempts.last().toString());
                }
            } else {++missing;ref["phase"]=0;}
            for(const auto &v:logicalTasks.value(refKey(ref))){const auto logical=v.toObject();if(logical["project"]==project && logical["requirement"]==ref["id"] && logical["requirementVersion"]==ref["revision"]) {for(const auto &w:logical["workflows"].toArray()){all.insert(w.toString());jobNames.insert(w.toString(),logical["name"].toString());}current.insert(logical["current"].toString());}}
            // 汇总阶段取尚未完成的最早门槛；并行执行仍在各节点独立显示。
            if(p<8)phase=qMin(phase,p);refs.append(ref);
        }
        int active=0,complete=0,failed=0,pending=0,approvals=0,total=0;
        QJsonArray stages;for(int p=0;p<=7;++p)stages.append(QJsonObject{{"phase",p},{"total",0},{"running",0},{"complete",0},{"waiting",0},{"failed",0}});
        for(const auto &workflow:all)for(const auto &value:tasks.value(workflow)) {
            const auto task=value.toObject();const int state=task["state"].toInt();const int p=phaseFor(task);const bool latest=current.contains(workflow);
            QString wait;
            int approval=0;
            if(latest && state==3) {QString error;const auto info=m_host.chat.agent()->remoteAgentAccess(runtime_detail::executionSession(task,bindings.value(task["binding"].toString())),0,{},&error);if(error.isEmpty() && info["run"]==task["run"] && !info["approvals"].toArray().isEmpty()){approval=1;wait=QStringLiteral("等待工具审批");}}
            if(latest && flowControls.value(workflow,1)==1 && orchestration::workflowControl(m_data,workflow)==0 && task["kind"]==2 && state==4 && task["reviewDecision"]==0){approval=1;wait=QStringLiteral("等待评审放行");}
            if(latest && wait.isEmpty() && (state==0 || state==1))wait=state==0?QStringLiteral("等待启动或流程放行"):QStringLiteral("排队或等待前置任务");
            auto row=QJsonObject{{"id",task["id"]},{"workflow",workflow},{"title",jobNames.value(workflow).isEmpty()?task["title"]:QJsonValue(jobNames.value(workflow)+" · "+task["title"].toString())},{"state",state},{"phase",p},{"current",latest?1:0},{"approval",approval},{"wait",wait},{"updatedAt",task["updatedAt"]},{"run",task["run"]},{"createdAt",task["createdAt"]},{"document",state==4 && !task["result"].toString().isEmpty()?1:0}};
            row["stepTitle"] = task["title"];
            row["jobTitle"] = jobNames.value(workflow);
            if (jobOrder.contains(workflow)) row["jobOrder"] = jobOrder.value(workflow);
            const auto snapshot=task["executionSnapshot"].toObject();row["role"]=names.value(snapshot["position"].toString());row["member"]=names.value(snapshot["member"].toString());row["adapter"]=snapshot["adapter"];row["model"]=snapshot["model"];
            const auto memberId=snapshot["member"].toString().isEmpty() && (state==0 || state==1)?assignmentMembers.value(bindings.value(task["binding"].toString())["assignment"].toString()):snapshot["member"].toString();
            row["memberId"]=memberId;row["project"]=task["project"];if(row["member"].toString().isEmpty())row["member"]=names.value(memberId);
            if(task["updatedAt"].toString()>updated)updated=task["updatedAt"].toString();
            const bool rejected=task["kind"]==2 && state==4 && task["reviewDecision"]==2;
            bool invalidVerification=false;
            int verification = 0;
            if(state==4 && (task["plan"].toObject()["key"]=="validation" || acceptanceRuns.contains(workflow))) {
                QString error;
                verification = orchestration::requirementVerdict(task["result"].toString(),false,&error)["decision"].toInt();
                invalidVerification = verification != 1;
            }
            row["verification"] = verification;
            // 复用汇总判定，避免已结束但未通过的任务被卡片误报为成功。
            bool needsRework=rejected || (invalidVerification && verification != int(orchestration::VerificationDecision::Missing));
            if(state==4 && task["plan"].toObject()["key"]=="review" && reviewThresholds.contains(workflow)) {
                QString error;const auto verdict=orchestration::requirementVerdict(task["result"].toString(),true,&error);
                // 需求评审可由评分协议自动返工，不一定写入人工reviewDecision。
                needsRework=needsRework || verdict.isEmpty() || verdict["decision"]!=1 || verdict["score"].toInt()<reviewThresholds.value(workflow);
            }
            row["rework"]=needsRework?1:0;orderedRows.append(row);
            // 历史轮次保留返工结论，但不重复参与当前版本的进度计数。
            if(!latest)continue;
            auto stage=stages[p].toObject();stage["total"]=stage["total"].toInt()+1;++total;
            if(state==2 || state==3){++active;stage["running"]=stage["running"].toInt()+1;}
            else if(state==4 && !rejected && !invalidVerification && approval==0){++complete;stage["complete"]=stage["complete"].toInt()+1;}
            else if(state==5 || state==7 || state==8 || rejected || invalidVerification){++failed;stage["failed"]=stage["failed"].toInt()+1;}
            else ++pending;
            if(approval){++approvals;stage["waiting"]=stage["waiting"].toInt()+1;}
            stages[p]=stage;
        }
        std::sort(orderedRows.begin(),orderedRows.end(),[](const QJsonObject &a,const QJsonObject &b) {
            if(a["phase"]!=b["phase"])return a["phase"].toInt()<b["phase"].toInt();
            if(a["createdAt"]!=b["createdAt"])return a["createdAt"].toString()<b["createdAt"].toString();
            return a["id"].toString()<b["id"].toString();
        });
        for(const auto &row:orderedRows)rows.append(row);
        const bool allAccepted=!refs.isEmpty() && accepted==refs.size();
        phase=release["state"]==2?7:release["state"]==0?0:allAccepted?6:blocked||failed?8:paused?9:cancelled?10:phase;
        release["gates"]=gates;approvals+=gates.size();
        release["phase"]=phase;release["requirements"]=refs;release["tasks"]=rows;release["stages"]=stages;release["running"]=active;release["complete"]=complete;release["total"]=total;release["failed"]=failed;release["pending"]=pending;release["approvals"]=approvals;release["accepted"]=accepted;release["canDeliver"]=allAccepted?1:0;release["missingFlows"]=missing;release["activityAt"]=updated;
        out.append(release.toVariantMap());
    }
    return out;
}
QVariantMap TeamRuntime::projectVersionDocument(const QString &release,const QString &taskId) {
    // 文档只读原始成果；访问先确认项目、版本和执行归属，批注使用内容摘要冻结引用。
    QJsonObject version;for(const auto &v:m_versionData["releases"].toArray())if(v.toObject()["id"]==release)version=v.toObject();
    if(version.isEmpty())return {};
    bool belongs=false;QString title;for(const auto &v:projectVersionBoard(version["project"].toString()))if(v.toMap()["id"]==release)for(const auto &t:v.toMap()["tasks"].toList())if(t.toMap()["id"]==taskId){belongs=true;title=t.toMap()["title"].toString();}
    if(!belongs)return {};
    const auto task=find(m_data,"tasks",taskId);if(task["state"]!=4 || task["result"].toString().isEmpty())return {};
    const auto source=task["result"].toString();const auto hash=QString::fromLatin1(QCryptographicHash::hash(source.toUtf8(),QCryptographicHash::Sha256).toHex());
    QJsonArray notes;for(const auto &v:m_versionData["annotations"].toArray()){const auto o=v.toObject();if(o["release"]==release && o["task"]==taskId && o["digest"]==hash)notes.append(o);}
    QString annotationError;LocalAssignmentContext access;
    const auto binding=find(m_data,"bindings",task["binding"].toString());
    // 新旧入口共享批注前重新核对成果授权，不能凭交付版本关联越过工作区权限。
    if(!context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"artifact.read",&access,&annotationError))return {};
    const auto shared=orchestration::TaskDocumentNotes(m_store.directory()).read(&annotationError);
    for(const auto &value:shared["notes"].toArray()) {
        const auto note=value.toObject();
        if(note["task"]==taskId && note["project"]==task["project"] && note["digest"]==hash)notes.append(note);
    }
    QString quoteError;LocalAssignmentContext conversationAccess;
    const bool readable = context(binding["assignment"].toString(), binding["grant"].toString(), task["workspace"].toString(), "conversation.read", &conversationAccess, &quoteError);
    const bool canQuote = readable && context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"conversation.send",&conversationAccess,&quoteError);
    const auto versions=employeeDocumentVersions(task["executionSnapshot"].toObject()["member"].toString(),taskId);
    return QJsonObject{{"versions",QJsonArray::fromVariantList(versions)},{"session",readable ? runtime_detail::executionSession(task,binding) : QString{}},{"canQuote",canQuote},{"annotationError",annotationError},{"id",taskId},{"title",title},{"source",source},{"digest",hash},{"updatedAt",task["updatedAt"]},{"annotations",notes},{"outputs",orchestration::nodeOutputs(rootPath(),taskId,hash)}}.toVariantMap();
}
void TeamRuntime::publishProjectDocuments() {
    if(!writable() || m_outputPending || m_outputWatcher.property("retryAfter").toLongLong()>QDateTime::currentMSecsSinceEpoch())return;
    const auto signature=QString::number(m_data["revision"].toInt())+":"+digest(m_versionData);
    if(m_outputQueue.isEmpty() && signature!=m_outputRevision) {
        QSet<QString> projects,ids;
        for(const auto &v:m_versionData["releases"].toArray())projects.insert(v.toObject()["project"].toString());
        for(const auto &project:projects)for(const auto &v:projectVersionBoard(project))for(const auto &t:v.toMap()["tasks"].toList())if(t.toMap()["document"].toInt()==1)ids.insert(t.toMap()["id"].toString());
        // 员工成果不依赖交付版本；仍通过下方原有artifact.read边界收集真实文件。
        // 同一修订内按标识查找，避免每补一组成果都为每个历史任务重扫整张表。
        QHash<QString,QJsonObject> tasks,bindings;
        for(const auto &v:m_data["tasks"].toArray()){
            const auto task=v.toObject();
            const auto id=task["id"].toString();
            if(task["state"]==4 && !task["result"].toString().isEmpty())ids.insert(id);
            if(ids.contains(id))tasks.insert(id,task);
        }
        for(const auto &v:m_data["bindings"].toArray())bindings.insert(v.toObject()["id"].toString(),v.toObject());
        bool more=false;
        for(const auto &id:ids){
            const auto task=tasks.value(id);
            const auto key=id+":"+digest(task);
            if(m_outputSeen.contains(key))continue;
            if(m_outputQueue.size()>=32){more=true;break;}
            const auto binding=bindings.value(task["binding"].toString());
            QString workspace,error;LocalAssignmentContext context;
            if(this->context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"artifact.read",&context,&error))
                if(const auto *w=m_host.chat.projects()->catalog.workspace(task["project"].toString(),task["workspace"].toString()))workspace=w->path;
            // 并行交付仅从原员工工作树取证，路径丢失或授权变化时不得回退到主目录。
            if (task.contains("parallel")) {
                const auto tree=task["parallel"].toObject();
                const auto path=tree["path"].toString();
                workspace=!workspace.isEmpty() && tree["source"]==QFileInfo(workspace).canonicalFilePath() &&
                          QFileInfo(path).canonicalFilePath()==path ? path : QString{};
            }
            auto outputTask=task;
            const auto position=find(QJsonObject::fromVariantMap(m_directory.data()),"positions",task["executionSnapshot"].toObject()["position"].toString());
            outputTask["outputRole"]=position["name"];
            outputTask["outputKey"]=key;
            m_outputQueue.append({outputTask,workspace});m_outputSeen.insert(key);
        }
        m_outputRevision=more?QString{}:signature;
    }
    if(m_outputQueue.isEmpty())return;
    const auto work=m_outputQueue.takeFirst();const auto directory=rootPath();
    // 单后台队列只接收冻结值，不访问QObject；GUI仅发布完成通知，停止与审批不等待磁盘复制。
    // 工作线程完成到主线程接收结果之间仍占用队列，防止定时器覆盖尚未消费的回执。
    m_outputPending = true;
    m_outputWatcher.setProperty("outputKey",work.first["outputKey"].toString());
    m_outputWatcher.setFuture(QtConcurrent::run([directory,work] {
        OutputPublication result;
        orchestration::publishNodeOutputs(directory, work.first, work.second, &result.error, result.reused);
        return result;
    }));
}
} // namespace exagent::teams
