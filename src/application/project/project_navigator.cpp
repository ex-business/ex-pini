#include "project_resource_manager.h"
#include "workspace_binding.h"
#include "project_navigator.h"
#include "project_launch_config.h"
#include <QDir>
#include <QFileInfo>
#include <QHash>
#include <QUuid>
#include <algorithm>

namespace exagent {
namespace {
bool folderWorkspace(const WorkspaceBinding *workspace) {
    return workspace && (workspace->launch.value("provider")=="folder.workspace" || workspace->launch.value("provider")=="folder.detached");
}
QString newId() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }
QVariantMap row(ProjectNavigator::RowKind kind, const QString &title, const QString &project,
                const QString &workspace = {}, const QString &session = {})
{
    return {{"kind", int(kind)}, {"title", title}, {"project", project}, {"workspace", workspace}, {"session", session}};
}
}

void ProjectNavigator::registerTaskProvider(TaskWorkspaceProvider *provider)
{
    if (!provider) return;
    for (const auto *existing : m_providers)
        if (existing->id() == provider->id()) return;
    provider->setParent(this);
    m_providers.append(provider);
}

QVariantList ProjectNavigator::taskProviders() const
{
    QVariantList actions;
    for (const auto *provider : m_providers)
        actions.append(QVariantMap{{"id", provider->id()}, {"title", provider->actionTitle()}, {"resources", provider->managesResources()}});
    return actions;
}

void ProjectNavigator::loadTaskFields(const QString &providerId, const QString &projectId, const QString &workspaceId, int request)
{
    const auto *workspace = catalog.workspace(projectId, workspaceId);
    if (workspace && !folderWorkspace(workspace)) for (auto *provider : m_providers) {
        if (provider->id() != providerId) continue;
        provider->loadFields(workspace->path, [this, request](QVariantList fields) { emit taskFieldsReady(request, fields); });
        return;
    }
    emit taskFieldsReady(request, {});
}

namespace {
QString configRoot(const ProjectCatalog &catalog, const QString &project, const WorkspaceBinding &workspace)
{
    // 只接受项目内已有绑定 ID，不从历史元数据读取任意文件路径。
    const auto *source = catalog.workspace(project, workspace.launch.value("source").toString());
    return source ? source->path : workspace.path;
}
}

QVariantMap ProjectNavigator::launchSettings(const QString &providerId, const QString &project, const QString &workspace) const
{
    const auto *binding = catalog.workspace(project, workspace);
    if (!binding) return {{"error","请先绑定项目工作区。"}};
    if(folderWorkspace(binding))return {{"error",QStringLiteral("请从独立仓库项目创建任务工作树或项目配置。")}};
    for (auto *provider : m_providers) {
        if (provider->id() != providerId) continue;
        QString error;
        const auto root = configRoot(catalog, project, *binding);
        auto map = readLaunchDefaults(root, &error);
        map.insert("hosts", provider->readyHosts(binding->path));
        map.insert("configPath", QDir(root).filePath("orca.yaml"));
        map.insert("exists", QFileInfo::exists(map["configPath"].toString()));
        map.insert("error", error);
        return map;
    }
    return {{"error","任务插件不可用。"}};
}

QString ProjectNavigator::createLaunchTemplate(const QString &project, const QString &workspace)
{
    const auto *binding = catalog.workspace(project, workspace);
    if (!writable() || !binding) return QStringLiteral("项目工作区不可写。");
    if(folderWorkspace(binding))return QStringLiteral("请从独立仓库项目创建任务工作树或项目配置。");
    return writeLaunchTemplate(configRoot(catalog, project, *binding));
}

void ProjectNavigator::createTask(const QString &providerId, const QString &projectId,
                                  const QString &workspaceId, const QString &name, const QVariantMap &options)
{
    const auto *workspace = catalog.workspace(projectId, workspaceId);
    if (!writable() || !workspace || !available(projectId, workspaceId) || name.trimmed().isEmpty() || name.size() > 80) {
        emit failure(QStringLiteral("请检查工作区、写入权限及任务名称。"));
        return;
    }
    if(folderWorkspace(workspace)){emit failure(QStringLiteral("请从独立仓库项目创建任务工作树或项目配置。"));return;}
    for (auto *provider : m_providers) {
        if (provider->id() != providerId) continue;
        const auto settings = launchSettings(providerId, projectId, workspaceId);
        const auto host = options.value("host",settings.value("host")).toString();
        const auto task = options.value("task",settings.value("task")).toString().trimmed();
        if (!settings.value("error").toString().isEmpty()) { emit failure(settings.value("error").toString()); return; }
        if (!settings.value("hosts").toMap().contains(host) || task.size() > 2048 || task.contains(QChar::Null)) {
            emit failure(QStringLiteral("运行主机尚未就绪或任务关联无效。")); return;
        }
        auto resolved = options;
        resolved.insert("host",host);
        resolved.insert("task",task);
        if (!resolved.contains("start")) resolved.insert("start",settings.value("start"));
        const QVariantMap launch{{"host",host},{"task",task},{"provider",providerId},{"name",name.trimmed()},
            {"source",workspace->launch.value("source",workspaceId)}};
        const auto sourcePath = workspace->path;
        const auto preparingTask = name.trimmed() + " · " + newId();
        m_preparing[sourcePath].append(preparingTask);
        provider->create(sourcePath, name.trimmed(), resolved, [this, projectId, sourcePath, preparingTask, launch](QString path, QString error) {
            m_preparing[sourcePath].removeOne(preparingTask);
            if (m_preparing[sourcePath].isEmpty()) m_preparing.remove(sourcePath);
            // 异步完成后仍绑定发起任务的项目，避免用户切换会话时串到其他项目。
            if (!error.isEmpty()) emit failure(error);
            else bindCreatedWorkspace(projectId, QUrl::fromLocalFile(path), launch);
        });
        return;
    }
    emit failure(QStringLiteral("任务工作区插件未注册。"));
}

void ProjectNavigator::createProject(const QString &name)
{
    const auto title = name.trimmed();
    if (!writable() || title.isEmpty() || title.size() > 120) {
        emit failure(QStringLiteral("无法创建项目，请检查写入权限和项目名称（1 至 120 个字符）。"));
        return;
    }
    const auto id = newId();
    Project project{id, title, {}};
    QString error;
    if (!saveCatalog || !resources::prepare(catalog, project, &error)) {
        emit failure(error.isEmpty() ? QStringLiteral("项目存储尚未就绪。") : error);
        return;
    }
    // 先持久化目录归属再通知界面，保存失败时保留已发布的目录供核对。
    catalog.projects.append(project);
    if (!saveCatalog()) {
        catalog.projects.removeLast();
        emit failure(QStringLiteral("项目索引写入失败，已保留工作目录：%1").arg(project.workspaces.first().path));
        return;
    }
    emit openGroup(id, project.workspaces.first().id);
}

void ProjectNavigator::bindWorkspace(const QString &projectId, const QUrl &folder)
{
    bindCreatedWorkspace(projectId, folder, {});
}

void ProjectNavigator::bindCreatedWorkspace(const QString &projectId, const QUrl &folder, const QVariantMap &launch)
{
    const QFileInfo info(folder.toLocalFile());
    if (!writable() || !folder.isLocalFile() || !info.isDir() || !info.isReadable()) {
        emit failure(QStringLiteral("请选择可读取的本地工作区文件夹。"));
        return;
    }
    const auto path = info.canonicalFilePath();
    for (auto &project : catalog.projects) {
        if (project.id != projectId) continue;
        for (const auto &existing : project.workspaces) {
            if (existing.path == path) { emit openGroup(projectId, existing.id); return; }
        }
        const auto binding = makeWorkspaceBinding(catalog, path, launch);
        project.workspaces.append(binding);
        emit openGroup(projectId, binding.id);
        return;
    }
    emit failure(QStringLiteral("工作区所属项目不存在。"));
}

void ProjectNavigator::refresh(const QList<ChatSession> &sessions)
{
    QHash<QString, QVariantList> groups;
    for (const auto &session : sessions) {
        // 两类分组使用不同前缀，避免项目和工作区标识意外重合。
        const auto key = session.workspaceId.isEmpty() ? "p/" + session.projectId : "w/" + session.workspaceId;
        auto entry = row(SessionRow, session.title, session.projectId, session.workspaceId, session.id);
        entry.insert("sample", session.history.value("resourceId").toString().startsWith("demo-") || session.projectId == "history.section.examples");
        groups[key].append(entry);
    }
    // 最近列表仅引用现有会话，不复制消息，也不改变持久化归属和更新时间。
    auto ordered = sessions;
    std::stable_sort(ordered.begin(), ordered.end(), [](const auto &a, const auto &b) { return a.updatedAt > b.updatedAt; });
    QVariantList recent;
    for (const auto &session : ordered) {
        // 展示记录保留在独立资源视图，不挤占正式会话的最近列表。
        if (session.history.value("resourceId").toString().startsWith("demo-") || session.projectId == "history.section.examples") continue;
        const auto *project = catalog.find(session.projectId);
        if (!project) continue;
        auto item = row(SessionRow, session.title, session.projectId, session.workspaceId, session.id);
        const auto *workspace = catalog.workspace(session.projectId, session.workspaceId);
        item.insert("context", project->name + (workspace ? QStringLiteral(" › ") + QFileInfo(workspace->path).fileName() : QString()));
        item.insert("updatedAt", session.updatedAt);
        item.insert("depth", 0);
        recent.append(item);
        if (recent.size() == 12) break;
    }
    QVariantList next;
    const auto appendProject=[&](const Project &project,int depth) {
        const bool organized=!project.organization.isEmpty();
        const auto decorate=[&](QVariantMap item,int level) {
            item.insert("depth",level);
            item.insert("sampleGroup", project.id == "history.section.examples");
            if(organized){item.insert("parentGroup",project.groupId());item.insert("organizationKind",int(project.kind()));}
            return item;
        };
        auto header=decorate(row(ProjectRow,project.name,project.id),depth);
        header.insert("groupRoot",project.kind()==ProjectKind::Group?project.rootPath():QString());
        bool detachedFolders=false;for(const auto &w:project.workspaces)if(w.launch.value("provider")=="folder.detached")detachedFolders=true;
        header.insert("detachedFolders",detachedFolders);
        bool taskSources=false;for(const auto &w:project.workspaces)if(!folderWorkspace(&w))taskSources=true;
        header.insert("retainedOnly",detachedFolders && !taskSources);next.append(header);
        const auto unbound = groups.value("p/" + project.id);
        if (!unbound.isEmpty()) {
            // 无工作树会话使用展示节点分组；节点不是实际工作区，不触发目录或资源操作。
            const auto key = "unbound/" + project.id;
            auto section = decorate(row(UnboundRow, QStringLiteral("未绑定工作树"), project.id), depth + 1);
            section.insert("navigationKey", key); next.append(section);
            for (const auto &v : unbound) {
                auto item = decorate(v.toMap(), depth + 2);
                item.insert("parentNavigationKey", key); next.append(item);
            }
        }
        for(const auto &workspace:project.workspaces) {
            const bool folder=workspace.launch.value("provider").toString()=="folder.workspace" || workspace.launch.value("provider")=="folder.detached";
            auto title=folder?workspace.launch.value("name").toString():QFileInfo(workspace.path).fileName();
            if(workspace.state==WorkspaceState::Archived)title+=QStringLiteral("（已归档）");
            if(workspace.state==WorkspaceState::Cleaned)title+=QStringLiteral("（已清理）");
            auto entry=decorate(row(WorkspaceRow,title.isEmpty()?workspace.path:title,project.id,workspace.id),depth+1);
            entry.insert("state",int(workspace.state));entry.insert("path",workspace.path);entry.insert("taskLinks",workspace.taskLinks);
            entry.insert("branch",workspace.branch);entry.insert("projectTitle",project.name);entry.insert("launch",workspace.launch);entry.insert("checkpoint",workspace.checkpoint);
            if(folder){const auto *source=catalog.find(workspace.launch.value("taskSource").toString());entry.insert("taskSourceTitle",source?source->name:QFileInfo(workspace.launch.value("repositoryRoot").toString()).fileName());}
            next.append(entry);
            for(const auto &v:groups.value("w/"+workspace.id))next.append(decorate(v.toMap(),depth+2));
        }
    };
    for(const auto &project:catalog.projects) {
        if(!project.groupId().isEmpty())continue;
        appendProject(project,0);
        if(project.kind()==ProjectKind::Group)for(const auto &member:catalog.projects)if(member.groupId()==project.id)appendProject(member,1);
    }
    // 流式回复只更新时间时，不让每个分片都重建项目树并触发通知归属校验。
    // 两份快照先一起更新，保证同步读取项目和最近会话时看到同一批数据。
    const bool treeChanged = m_rows != next;
    const bool recentChanged = m_recent != recent;
    if (treeChanged) m_rows = std::move(next);
    if (recentChanged) m_recent = std::move(recent);
    if (treeChanged) emit rowsChanged();
    if (recentChanged) emit recentSessionsChanged();
}
}
