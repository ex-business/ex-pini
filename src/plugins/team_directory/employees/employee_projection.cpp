#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/orchestration/documents/node_outputs.h"
#include "plugins/team_directory/orchestration/participation/human_participation.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "plugins/team_directory/orchestration/documents/task_document_notes.h"
#include <QTextDocument>
#include <QCryptographicHash>
#include <QFileInfo>
#include <QUrl>
#include <algorithm>
namespace exagent::teams {
namespace {
using Index=QHash<QString,QJsonObject>;
Index index(const QJsonObject &root,const QString &key){Index out;for(const auto &v:root[key].toArray()){const auto o=v.toObject();out.insert(o["id"].toString(),o);}return out;}
QString employee(const QJsonObject &task,const Index &bindings,const Index &assignments){
    // 历史按派发快照归属；无快照的待派发任务才读取当前任职，不将共享执行实例合并成员工。
    const auto member=task["executionSnapshot"].toObject()["member"].toString();
    if(!member.isEmpty())return member;
    // 已开始的旧任务没有冻结身份时保留未知，禁止按后来改动的任职追溯归属。
    if(task["state"]!=0 && task["state"]!=1)return {};
    return assignments.value(bindings.value(task["binding"].toString())["assignment"].toString())["memberId"].toString();
}
QHash<QString,int> reviewLimits(const QJsonObject &data){QHash<QString,int> limits;for(const auto &v:data["requirementFlows"].toArray()){const auto flow=v.toObject();for(const auto &w:flow["planning"].toArray())limits.insert(w.toString(),flow["minScore"].toInt());}return limits;}
QVariantMap taskRow(const QJsonObject &task,const Index &bindings,const Index &members,const QHash<QString,int> &limits){
    int verification = 0;
    bool rework=task["state"]==4 && task["kind"]==2 && task["reviewDecision"]==2;
    if(task["state"]==4){const auto key=task["plan"].toObject()["key"].toString();QString error;
        // 验证执行结束不等于验收已通过，缺证不归入员工返工。
        if (key=="validation" || (key=="acceptance" && task["evidencePolicy"]==1)) {
            verification = orchestration::requirementVerdict(task["result"].toString(),false,&error)["decision"].toInt();
            rework = rework || (verification != 1 && verification != int(orchestration::VerificationDecision::Missing));
        }
        if(key=="review" && limits.contains(task["workflow"].toString())){const auto verdict=orchestration::requirementVerdict(task["result"].toString(),true,&error);rework=rework || verdict.isEmpty() || verdict["decision"]!=1 || verdict["score"].toInt()<limits.value(task["workflow"].toString());}
    }
    const auto binding=bindings.value(task["binding"].toString());
    return {{"verification",verification},{"rework",rework?1:0},{"id",task["id"].toString()},{"title",task["plan"].toObject()["goal"].toString().isEmpty()?task["title"].toString():task["plan"].toObject()["goal"].toString().simplified().left(80)+" · "+task["title"].toString()},{"project",task["project"].toString()},
        {"participationSource",orchestration::participationSourceDigest(task)},{"workflow",task["workflow"].toString()},{"run",task["run"].toString()},{"state",task["state"].toInt()},
        {"assignment",binding["assignment"].toString()},{"session",runtime_detail::executionSession(task, binding)},
        {"member",members.value(task["executionSnapshot"].toObject()["member"].toString())["name"].toString()},
        {"createdAt",task["createdAt"].toString()},{"updatedAt",task["updatedAt"].toString()}};
}
}
QVariantList TeamRuntime::employeeOverview(const QString &project,const QString &team) {
    m_directory.reload();
    const auto configuration=QJsonObject::fromVariantMap(m_directory.data());const auto members=index(configuration,"members"),positions=index(configuration,"positions"),teams=index(configuration,"teams"),assignments=index(configuration,"assignments"),bindings=index(m_data,"bindings");
    QHash<QString,int> counts,active;QHash<QString,QJsonObject> latest;
    for(const auto &v:m_data["tasks"].toArray()){const auto t=v.toObject();if((!project.isEmpty() && t["project"]!=project) || !m_host.chat.projects()->catalog.find(t["project"].toString()))continue;const auto member=employee(t,bindings,assignments);++counts[member];if(t["state"]==2 || t["state"]==3)++active[member];if(t["updatedAt"].toString()>latest.value(member)["updatedAt"].toString())latest[member]=t;}
    QVariantList rows;for(auto i=members.cbegin();i!=members.cend();++i){const auto m=i.value();if(!team.isEmpty() && m["teamId"]!=team)continue;
        if(!project.isEmpty()){bool associated=counts.value(i.key())>0;for(const auto &v:configuration["bindings"].toArray()){const auto b=v.toObject();if(b["teamId"]==m["teamId"] && b["projectId"]==project)associated=true;}if(!associated)continue;}
        rows.append(QVariantMap{{"id",i.key()},{"name",m["name"].toString()},{"team",m["teamId"].toString()},{"teamName",teams.value(m["teamId"].toString())["name"].toString()},{"position",positions.value(m["positionId"].toString())["name"].toString()},{"count",counts.value(i.key())},{"active",active.value(i.key())},{"latestTitle",latest.value(i.key())["title"].toString()}});
    }
    std::sort(rows.begin(),rows.end(),[](const QVariant &a,const QVariant &b){return a.toMap()["name"].toString()<b.toMap()["name"].toString();});return rows;
}
QVariantMap TeamRuntime::employeeTasks(const QString &member,const QString &project,const QString &before) {
    m_directory.reload();if(!m_directory.error().isEmpty())return {{"error",m_directory.error()}};
    const auto configuration=QJsonObject::fromVariantMap(m_directory.data());const auto members=index(configuration,"members"),assignments=index(configuration,"assignments"),bindings=index(m_data,"bindings");
    if(!members.contains(member))return {{"error",QStringLiteral("数字员工不存在。")}};
    QList<QJsonObject> tasks;for(const auto &v:m_data["tasks"].toArray()){const auto t=v.toObject();if(employee(t,bindings,assignments)==member && (project.isEmpty() || t["project"]==project) && m_host.chat.projects()->catalog.find(t["project"].toString()))tasks.append(t);}
    std::sort(tasks.begin(),tasks.end(),[](const QJsonObject &a,const QJsonObject &b){return a["createdAt"]==b["createdAt"]?a["id"].toString()>b["id"].toString():a["createdAt"].toString()>b["createdAt"].toString();});
    int start=0;if(!before.isEmpty()){while(start<tasks.size() && tasks[start]["id"]!=before)++start;if(start==tasks.size())return {{"error",QStringLiteral("工作历史位置已变化，请重新加载。")}};++start;}
    const auto limits=reviewLimits(m_data);
    QVariantList rows;for(int i=start;i<tasks.size() && i<start+20;++i){auto row=taskRow(tasks[i],bindings,members,limits);row["memberId"]=member;row["member"]=members.value(member)["name"].toString();rows.append(row);}
    QVariantMap current;for(const auto &task:tasks)if(task["state"]==2 || task["state"]==3){current=taskRow(task,bindings,members,limits);break;}
    if(current.isEmpty())for(const auto &task:tasks)if(task["state"]==0 || task["state"]==1){current=taskRow(task,bindings,members,limits);break;}
    return {{"current",current},{"items",rows},{"next",start+rows.size()<tasks.size() && !rows.isEmpty()?rows.last().toMap()["id"].toString():QString{}}};
}
QVariantMap TeamRuntime::employeeTaskDetails(const QString &member,const QString &taskId,const QString &after) {
    return projectEmployeeTask(member,taskId,after,false);
}

QVariantMap TeamRuntime::projectEmployeeTask(const QString &member, const QString &taskId,
                                            const QString &after, bool targetOnly) {
    m_directory.reload();if(!m_directory.error().isEmpty())return {{"error",m_directory.error()}};
    const auto configuration=QJsonObject::fromVariantMap(m_directory.data());const auto members=index(configuration,"members"),assignments=index(configuration,"assignments"),bindings=index(m_data,"bindings");const auto task=runtime_detail::find(m_data,"tasks",taskId);
    if(!members.contains(member) || task.isEmpty() || employee(task,bindings,assignments)!=member || !m_host.chat.projects()->catalog.find(task["project"].toString()))return {{"error",QStringLiteral("此执行不属于所选数字员工。")}};
    const auto binding=bindings.value(task["binding"].toString());if(binding.isEmpty() || binding["project"]!=task["project"])return {{"error",QStringLiteral("员工执行会话归属不匹配。")}};
    LocalAssignmentContext conversationAccess;QString quoteError;
    const bool conversationReadable=context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"conversation.read",&conversationAccess,&quoteError);
    // 导航和详情必须经过相同的员工、任务、项目和会话授权。只定位时不读取文件、批注和引用权限。
    const auto session = runtime_detail::executionSession(task, binding);
    QString error = conversationReadable ? QString{} : quoteError;
    QJsonObject conversation;
    if (conversationReadable && !task["run"].toString().isEmpty())
        conversation = m_host.chat.conversationRunSnapshot(session, task["run"].toString(), after, &error, targetOnly);
    if (targetOnly)
        return {{"session", conversationReadable ? session : QString{}}, {"conversation", conversation.toVariantMap()},
                {"conversationError", error}};
    auto row=taskRow(task,bindings,members,reviewLimits(m_data));row["memberId"]=member;row["member"]=members.value(member)["name"].toString();
    LocalAssignmentContext artifactAccess;QString accessError;
    // 成果、版本与批注共用实时授权，撤权后的已打开窗口也必须清空旧内容。
    const bool artifactReadable=context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"artifact.read",&artifactAccess,&accessError);
    const bool canQuote=artifactReadable && conversationReadable && context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"conversation.send",&conversationAccess,&quoteError);
    const auto source=task["result"].toString(),digest=QString::fromLatin1(QCryptographicHash::hash(source.toUtf8(),QCryptographicHash::Sha256).toHex());
    QVariantMap document;QVariantList files;
    if(artifactReadable && task["state"]==4 && !source.isEmpty()) {const auto outputs=orchestration::nodeOutputs(runtime_detail::rootPath(),taskId,digest);document={{"id",taskId},{"title",task["plan"].toObject()["goal"].toString().isEmpty()?task["title"].toString():task["plan"].toObject()["goal"].toString().simplified().left(80)+" · "+task["title"].toString()},{"source",source},{"digest",digest},{"outputs",outputs.toVariantMap()}};for(const auto &v:outputs["items"].toArray()){auto file=v.toObject().toVariantMap();file["directory"]=QFileInfo(QUrl(file["url"].toString()).toLocalFile()).canonicalPath();files.append(file);}}
    if (!document.isEmpty()) {
        QString noteError;
        const auto stored=orchestration::TaskDocumentNotes(m_store.directory()).read(&noteError);
        QVariantList notes;
        for(const auto &value:stored["notes"].toArray()) {
            const auto note=value.toObject();
            if(note["task"]==taskId && note["project"]==task["project"] && note["digest"]==digest)
                notes.append(note.toVariantMap());
        }
        // 兼容旧版本看板批注，同一成果从任一入口阅读都能看到已有意见。
        for(const auto &value:m_versionData["annotations"].toArray()) {
            const auto note=value.toObject();
            if(note["task"]==taskId && note["digest"]==digest)notes.append(note.toVariantMap());
        }
        document["canQuote"]=canQuote;document["annotations"]=notes; document["annotationError"]=noteError;
        document["updatedAt"]=task["updatedAt"].toString();
    }
    // 点击目录时才核对最新成果与源码读取权限，不把物理路径缓存到会话摘要。
    const auto tree=task["parallel"].toObject();
    if (artifactReadable && !tree.isEmpty() &&
        context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"repository.read",&artifactAccess,&accessError)) {
        const auto path=tree[tree["state"]==3 ? "conflict" : "candidate"].toString();
        const auto *workspace=m_host.chat.projects()->catalog.workspace(task["project"].toString(),task["workspace"].toString());
        if (workspace && QFileInfo(workspace->path).canonicalFilePath()==tree["source"].toString() &&
            !path.isEmpty() && QFileInfo(path).canonicalFilePath()==path && QFileInfo(path).isDir())
            row["treeUrl"]=QUrl::fromLocalFile(path).toString();
    }
    return {{"task",row},{"document",document},{"files",files},{"conversation",conversation.toVariantMap()},{"conversationError",error},{"session",runtime_detail::executionSession(task, binding)}};
}
// 消息流只判断本次派发本身是否可读，不为每一条报告重复遍历其他版本和需求流程。
// 授权结果只在本次调用内复用；正文、复制和打开会话仍由原详情入口实时核对。
QStringList TeamRuntime::readableReportTasks(const QString &project, const QString &runId,
                                              const QVariantMap &membersByTask) {
    if (membersByTask.isEmpty() || project.isEmpty() || runId.isEmpty() ||
        !m_host.chat.projects()->catalog.find(project) ||
        runtime_detail::find(m_data,"graphRuns",runId)["project"] != project) return {};
    m_directory.reload();
    if (!m_directory.error().isEmpty()) return {};
    const auto configuration = QJsonObject::fromVariantMap(m_directory.data());
    const auto members = index(configuration,"members"), bindings = index(m_data,"bindings");
    QHash<QPair<QString,QString>,bool> permissions;
    QStringList readable;
    for (const auto &value : m_data.value("tasks").toArray()) {
        const auto task = value.toObject();
        if (task["workflow"] != runId || task["project"] != project || task["state"] != int(TeamTaskState::Complete) ||
            task["run"].toString().isEmpty() || task["result"].toString().isEmpty()) continue;
        const auto id = task["id"].toString();
        const auto member = membersByTask.value(id).toString();
        if (member.isEmpty() || !members.contains(member) ||
            task["executionSnapshot"].toObject()["member"] != member) continue;
        const auto bindingId = task["binding"].toString(), workspace = task["workspace"].toString();
        const auto binding = bindings.value(bindingId);
        if (binding.isEmpty() || binding["project"] != project) continue;
        const auto key = qMakePair(bindingId,workspace);
        if (!permissions.contains(key)) {
            LocalAssignmentContext access;
            QString reason;
            const bool allowed = context(binding["assignment"].toString(),binding["grant"].toString(),
                                         workspace,"artifact.read",&access,&reason);
            permissions.insert(key,allowed && access.projectId == project);
        }
        if (permissions.value(key)) readable.append(id);
    }
    return readable;
}

QVariantList TeamRuntime::employeeDocumentVersions(const QString &member,const QString &taskId) {
    m_directory.reload();
    if(!m_directory.error().isEmpty())return {};
    const auto configuration=QJsonObject::fromVariantMap(m_directory.data());
    const auto bindings=index(m_data,"bindings"),assignments=index(configuration,"assignments");
    const auto task=runtime_detail::find(m_data,"tasks",taskId);
    if(task.isEmpty() || employee(task,bindings,assignments)!=member
        || !m_host.chat.projects()->catalog.find(task["project"].toString()))return {};
    QSet<QString> workflows{task["workflow"].toString()};
    // 只有显式归属同一逻辑任务的执行轮次才是成果版本，不能按标题或员工猜测关联。
    auto includeGroup=[&](const QJsonArray &group) {
        bool contains=false;for(const auto &id:group)if(id==task["workflow"])contains=true;
        if(contains)for(const auto &id:group)workflows.insert(id.toString());
    };
    for(const auto &v:m_data.value("projectTasks").toArray()) {
        const auto logical=v.toObject();if(logical["project"]==task["project"])includeGroup(logical["workflows"].toArray());
    }
    // 旧账本可缺少需求流程。只读查询不能插入空键，否则下一次重载会误判变化并反复刷新。
    for(const auto &v:m_data.value("requirementFlows").toArray()) {
        const auto flow=v.toObject();
        const auto requirement=runtime_detail::find(m_data,"requirements",flow["requirement"].toString());
        if(requirement["project"]!=task["project"])continue;
        includeGroup(flow["planning"].toArray());
        for(const auto &job:flow["jobs"].toArray())includeGroup(job.toObject()["attempts"].toArray());
        QJsonArray acceptance;for(const auto &round:flow["acceptance"].toArray())acceptance.append(round.toObject()["workflow"]);
        includeGroup(acceptance);
    }
    QList<QJsonObject> versions;
    for(const auto &v:m_data["tasks"].toArray()) {
        const auto candidate=v.toObject();
        if(candidate["project"]==task["project"] && workflows.contains(candidate["workflow"].toString())
            && (candidate["id"]==task["id"] || (!task["plan"].toObject()["key"].toString().isEmpty() && candidate["plan"].toObject()["key"]==task["plan"].toObject()["key"]))
            && employee(candidate,bindings,assignments)==member && candidate["state"]==4
            && !candidate["result"].toString().isEmpty()) {
            const auto binding=bindings.value(candidate["binding"].toString());LocalAssignmentContext access;QString error;
            if(context(binding["assignment"].toString(),binding["grant"].toString(),candidate["workspace"].toString(),"artifact.read",&access,&error))versions.append(candidate);
        }
    }
    std::sort(versions.begin(),versions.end(),[](const QJsonObject &a,const QJsonObject &b){
        return a["createdAt"]==b["createdAt"]?a["id"].toString()<b["id"].toString():a["createdAt"].toString()<b["createdAt"].toString();
    });
    QVariantList out;int revision=0;
    for(const auto &v:versions)out.append(QVariantMap{{"id",v["id"].toString()},{"revision",++revision},{"updatedAt",v["updatedAt"].toString()}});
    return out;
}
bool TeamRuntime::annotateEmployeeDocument(const QString &member,const QVariantMap &request) {
    m_versionError.clear();
    if(!writable())m_versionError=QStringLiteral("请在可写项目中管理交付版本。");
    const auto runtime=m_versionError.isEmpty()?m_store.read(&m_versionError):QJsonObject{};
    m_directory.reload();
    if(m_versionError.isEmpty())m_versionError=m_directory.error();
    const auto configuration=QJsonObject::fromVariantMap(m_directory.data());
    const auto input=QJsonObject::fromVariantMap(request),task=runtime_detail::find(runtime,"tasks",input["task"].toString());
    const auto bindings=index(runtime,"bindings"),assignments=index(configuration,"assignments");
    const auto *project=m_host.chat.projects()->catalog.find(task["project"].toString());
    const auto source=task["result"].toString();
    const auto digest=QString::fromLatin1(QCryptographicHash::hash(source.toUtf8(),QCryptographicHash::Sha256).toHex());
    // 保存时重新验证员工、项目、冻结内容及读产物授权，不信任已打开窗口的旧快照。
    if(m_versionError.isEmpty() && (input.size()!=5 || !project || project->kind()!=ProjectKind::Normal
        || task.isEmpty() || employee(task,bindings,assignments)!=member || task["state"]!=4
        || source.isEmpty() || input["digest"]!=digest || !input["quote"].isString() || !input["text"].isString()))
        m_versionError=QStringLiteral("文档版本已变化或不属于此版本，请重新打开成果后批注。");
    if(m_versionError.isEmpty()) {
        const auto binding=bindings.value(task["binding"].toString());LocalAssignmentContext access;
        context(binding["assignment"].toString(),binding["grant"].toString(),task["workspace"].toString(),"artifact.read",&access,&m_versionError);
    }
    if(m_versionError.isEmpty()) {
        QTextDocument plain;plain.setMarkdown(source);
        const auto quote = input["quote"].toString();
        if (!quote.isEmpty() && !source.contains(quote) && !plain.toPlainText().contains(quote)) {
            // 结构化评审中的换行、引号会由 JSON 转义。只对原始协议解出的摘要再做一次原文核对。
            QString error;
            auto verdict = orchestration::requirementVerdict(source, false, &error);
            if (verdict.isEmpty()) {
                error.clear();
                verdict = orchestration::requirementVerdict(source, true, &error);
            }
            const auto summary = verdict["summary"].toString();
            plain.setMarkdown(summary);
            if (!summary.contains(quote) && !plain.toPlainText().contains(quote))
                m_versionError=QStringLiteral("文档批注参数无效。");
        }
    }
    bool ok=false;
    if(m_versionError.isEmpty()) {
        auto note=input;note["project"]=task["project"];note["createdAt"]=runtime_detail::now();
        ok=orchestration::TaskDocumentNotes(m_store.directory()).append(note,&m_versionError);
    }
    emit changed();return ok;
}

}
