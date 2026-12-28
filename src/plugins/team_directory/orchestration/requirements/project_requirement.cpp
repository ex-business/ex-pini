#include "project_requirement.h"
#include "project_task.h"
#include "plugins/team_directory/projects/project_routes.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include <QJsonArray>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
bool text(const QJsonValue &v, int limit) {
    return v.isString() && !v.toString().trimmed().isEmpty() && v.toString().size() <= limit && !v.toString().contains(QChar::Null);
}
bool integer(const QJsonValue &v, int low, int high) {
    return v.isDouble() && v.toDouble() == v.toInt(-1) && v.toInt() >= low && v.toInt() <= high;
}
}
bool validRequirements(const QJsonObject &root) {
    if (root.contains("requirements") && ((root["version"] != 3 && root["version"] != 4 && root["version"] != 5) || !root["requirements"].isArray() || root["requirements"].toArray().size() > 256)) return false;
    QMap<QString, QJsonObject> parents;
    for (const auto &v : root["requirements"].toArray()) {
        const auto r = v.toObject();
        const auto id = r["id"].toString();
        if (r.size() != 3 || !r.contains("versions") || !text(r["project"],120) ||
            QUuid(id).isNull() || QUuid(id).toString(QUuid::WithoutBraces) != id || parents.contains(id) ||
            !r["versions"].isArray() || r["versions"].toArray().isEmpty() || r["versions"].toArray().size() > 64) return false;
        int revision = 0;
        for (const auto &entry : r["versions"].toArray()) {
            const auto version = entry.toObject();
            ++revision;
            if (version.size() != 6 || !integer(version["revision"],revision,revision) ||
                !text(version["name"],120) || !text(version["description"],8192) || !text(version["acceptance"],4096) ||
                !integer(version["state"],int(RequirementState::Draft),int(RequirementState::Accepted)) || !text(version["createdAt"],64)) return false;
        }
        parents.insert(id,r);
    }
    // 任务冻结需求版本，不因需求修改静默改变已派发的输入或权限。
    for (const auto &v : root["projectTasks"].toArray()) {
        const auto task = v.toObject();
        if (!task.contains("requirement")) continue;
        const auto parent = parents.value(task["requirement"].toString());
        if (parent.isEmpty() || parent["project"] != task["project"] ||
            !integer(task["requirementVersion"],1,parent["versions"].toArray().size())) return false;
    }
    return true;
}
}
namespace exagent::teams {
using namespace runtime_detail;
QString TeamRuntime::saveRequirement(const QVariantMap &request) {
    return storeRequirement(request, {});
}
QString TeamRuntime::storeRequirement(const QVariantMap &request, const QJsonObject &webGraph) {
    const auto input = QJsonObject::fromVariantMap(request);
    const auto id = input["id"].toString().isEmpty() ? uuid() : input["id"].toString();
    if (!commit([&](QJsonObject &root, QString *error) {
        // 即使预览后有其他批次入账，也不能在满载时把草稿升级成无法启动的确认版。
        if (!webGraph.isEmpty()) {
            const auto key = routes::runKey(input["project"].toString(), id, input["revision"].toInt()+1);
            *error = orchestration::graphIdentityIssue(root,key);
            if (error->isEmpty()) *error = orchestration::graphCapacityIssue(root,webGraph,true);
            if (error->isEmpty()) *error = m_store.historyCapacityIssue(root.value("graphRuns").toArray().size());
            if (!error->isEmpty()) return false;
        }
        const QSet<QString> keys{"id","project","revision","name","description","acceptance","state"};
        for (auto it=input.begin();it!=input.end();++it) if (!keys.contains(it.key())) { *error=QStringLiteral("需求包含未知字段。"); return false; }
        const auto *project = m_host.chat.projects()->catalog.find(input["project"].toString());
        if (!project || project->id == ProjectCatalog::inboxId() || project->kind() != ProjectKind::Normal) {
            *error=QStringLiteral("请先选择有效项目，再创建需求。"); return false;
        }
        auto rows = root["requirements"].toArray();
        const auto previous = find(root,"requirements",id);
        auto versions = previous["versions"].toArray();
        if ((!previous.isEmpty() && previous["project"] != input["project"]) ||
            !input["revision"].isDouble() || input["revision"].toDouble() != versions.size()) {
            *error=QStringLiteral("需求版本已变化，请重新打开后编辑。"); return false;
        }
        QJsonObject version{{"revision",versions.size()+1},{"name",input["name"]},{"description",input["description"]},
            {"acceptance",input["acceptance"]},{"state",input["state"]},{"createdAt",now()}};
        versions.append(version);
        QJsonObject record{{"id",id},{"project",input["project"]},{"versions",versions}};
        bool replaced=false;
        for (qsizetype i=0;i<rows.size();++i) if (rows[i].toObject()["id"] == id) { rows[i]=record; replaced=true; break; }
        if (!replaced) rows.append(record);
        root["requirements"]=rows; root["version"]=qMax(3,root["version"].toInt());
        if (!orchestration::validRequirements(root)) { *error=QStringLiteral("需求内容无效：请填写名称、说明、验收标准并检查长度和状态。"); return false; }
        return true;
    })) return {};
    return id;
}
bool TeamRuntime::attachTaskRequirement(const QString &taskId, const QString &requirement) {
    return commit([&](QJsonObject &root, QString *error) {
        auto record=find(root,"projectTasks",taskId);
        const auto parent=find(root,"requirements",requirement);
        if (record.isEmpty() || parent.isEmpty() || record["project"] != parent["project"]) {
            *error=QStringLiteral("任务和需求必须属于同一项目。"); return false;
        }
        // 旧任务只能补齐缺失归属，已绑定的任务不能被静默移到另一需求或新版。
        if (record.contains("requirement")) {
            if (record["requirement"] == requirement) return true;
            *error=QStringLiteral("任务已有需求归属，不能变更。"); return false;
        }
        for (const auto &v : root["tasks"].toArray()) {
            const auto step = v.toObject();
            if (record["workflows"].toArray().contains(step["workflow"]) &&
                (step["state"] == 1 || step["state"] == 2 || step["state"] == 3 || step["state"] == 7)) {
                *error=QStringLiteral("任务正在排队、运行或等待核对，不能修改需求归属。"); return false;
            }
        }
        record["requirement"]=requirement;
        record["requirementVersion"]=parent["versions"].toArray().size();
        return orchestration::organizeProjectTask(root,record,error);
    });
}
}
