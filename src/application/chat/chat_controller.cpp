#include <QJsonArray>
#include <QJsonDocument>
#include "chat_controller.h"
#include "../../../apps/pini-agent-browser/protocol.h"
#include "plugins/session_sharing/shared_content.h"
#include "plugins/session_history/terminal_backend.h"
#include <QSettings>
#include "plugins/design_mode/design_selection.h"
#include "infrastructure/storage/conversation_image.h"
#include "application/project/project_resource_manager.h"
#include "application/services/media_file_exporter.h"

#include <QClipboard>
#include <QFileInfo>
#include <QCryptographicHash>
#include <QGuiApplication>
#include <QLoggingCategory>
#include <QStandardPaths>
#include <QDebug>
#include <QStyleHints>
#include <QUuid>
#include <algorithm>
#include <QFutureWatcher>
#include <QJsonDocument>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QtConcurrentRun>

Q_LOGGING_CATEGORY(chatLog, "exagent.chat")

namespace exagent {
namespace {
QJsonObject sharedRow(const ChatMessage &m,int position) {
    auto preview=m.content.left(16384);
    if(preview.size()<m.content.size() && !preview.isEmpty() && preview.back().isHighSurrogate() && m.content[preview.size()].isLowSurrogate())preview.chop(1);
    return {{"id",m.id},{"role",int(m.role)},{"status",int(m.status)},
        {"text",preview},{"truncated",m.content.size()>preview.size()?1:0},
        {"time",m.timestamp().left(128)},{"position",position},
        {"revision",sharing::contentRevision(m)},{"length",m.content.size()},{"attachments",sharing::attachmentSummary(m)}};
}
}

ChatController::ChatController(QObject *parent)
    : QObject(parent), m_messages(this), m_sessionModel(this),
      m_repository(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)), m_service(this), m_blocks(this), m_blockViews(m_blocks, this), m_externalBlocks(m_blocks), m_internalTask(m_blocks, this), m_mediaCatalog(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation), this), m_mediaTask(m_blocks, m_mediaCatalog, this)
{
    connect(this, &ChatController::sessionChanged, this, &ChatController::designSelectionChanged);
    connect(this, &ChatController::workspaceChanged, this, &ChatController::reviewNotesChanged);
    connect(this,&ChatController::sessionChanged,this,[this] {
        m_agent.select(m_preview ? QString{} : currentSessionId(),m_storageWritable && !m_preview);
    });
    connect(&m_agent,&AgentController::failure,this,&ChatController::setError);
    connect(&m_agent,&AgentController::terminalHistoryChanged,this,[this](const QString &session) {
        // 导入先在后台转换，现有富文本列表只接收一次批量投影。
        if(!m_preview && currentSessionId()==session && m_current>=0)m_messages.replace(m_sessions[m_current].messages);
        refreshSessions();emit conversationRowChanged(session,{});
    });
    // 消息已按行投递，仅同步会话列表的排序和项目摘要。
    connect(&m_agent, &AgentController::historyAppended, this, &ChatController::refreshSessions);
    connect(&m_agent,&AgentController::saved,this,[this] {
        refreshSessions(); emit sessionChanged(); emit draftChanged();
    });
    connect(&m_agent,&AgentController::rowChanged,this,[this](const QString &session,const ChatMessage &row) {
        if (!m_preview && currentSessionId() == session) {
            QScopedValueRollback<bool> publishing(m_projectingRows,true);
            m_messages.upsertServiceMessage(row);
            if (row.status != MessageStatus::Running
                && row.activity.value("blockKind").toInt() == int(content::BlockKind::Diff))
                emit reviewEvidenceChanged();
        }
        // 事件按会话写入；后台输出同样需要在空闲时保存。
        m_saveTimer.start();
        emit conversationRowChanged(session,row.id);
    });
    m_exporter.setMaxThreadCount(1);
    connect(this, &ChatController::sessionChanged, this, &ChatController::workspaceChanged);
    m_service.setEventSink([this](const QString &method, const QJsonObject &event, QString *error) { return m_externalBlocks.apply(method, event, error); });
    m_blockUpdateTimer.setSingleShot(true); m_blockUpdateTimer.setInterval(16);
    connect(&m_blockUpdateTimer, &QTimer::timeout, this, &ChatController::drainServiceBlocks);
    connect(&m_blocks, &ContentBlockStore::blockChanged, this, [this](const QString &id) {
        const auto *block = m_blocks.find(id);
        if (!block || block->mode == content::ContentMode::Static) return;
        // 协议逐事件归约，界面每16ms按块合并刷新，不让输出频率决定整段排版频率。
        if (!m_dirtyBlocks.contains(id)) m_dirtyBlocks.append(id);
        if (!m_blockUpdateTimer.isActive()) m_blockUpdateTimer.start();
    });
    connect(&m_service, &LocalServiceProcess::stateChanged, this, &ChatController::serviceStateChanged);
    connect(&m_service, &LocalServiceProcess::ready, this, &ChatController::dispatchBackgroundTasks);
    connect(&m_service, &LocalServiceProcess::failure, this, [this](const QString &reason) {
        m_waitingTasks.clear(); m_taskRequests.clear(); m_blocks.interrupt(reason); setError(reason);
    });
    connect(&m_service, &LocalServiceProcess::response, this, [this](const QString &id, const QJsonValue &) { m_taskRequests.remove(id); });
    connect(&m_service, &LocalServiceProcess::requestFailed, this, [this](const QString &id, int code, const QString &reason) {
        const auto taskId = m_taskRequests.take(id);
        if (!taskId.isEmpty()) m_blocks.interrupt(reason, taskId, code == -32001 || code == -32002 ? ipc::TaskState::Interrupted : ipc::TaskState::Failed);
        setError(reason);
    });
    connect(&m_mediaTask, &MediaContentTask::failure, this, &ChatController::setError);
    connect(&m_mediaCatalog, &MediaCatalog::failure, this, &ChatController::setError);
    connect(&m_blockViews, &BlockViewRegistry::failure, this, &ChatController::setError);
    connect(&m_internalTask, &InternalContentTask::failure, this, &ChatController::setError);
    connect(&m_transfer, &ConversationTransfer::failure, this, &ChatController::setError);
    connect(&m_transfer, &ConversationTransfer::published, this, [this](const QString &selected) {
        emit conversationProjectionReset(selected);
        if (!m_preview && m_current >= 0) selectSession(selected);
        else if (m_preview) {
            // 异步复制期间用户已进入只读历史。新会话插入首位后重新定位后台会话下标。
            for (int i = 0; i < m_sessions.size(); ++i)
                if (m_sessions[i].id == selected) { m_current = i; break; }
            refreshSessions();
        } else refreshSessions();
    });
    QString error;
    m_sessions = m_repository.load(m_projects.catalog, &error);
    // 必须先持久化恢复后的绑定，再交给执行器，写入失败时继续保留原索引。
    if (error.isEmpty()) {
        auto restored = m_projects.catalog;
        if (resources::restoreLocations(restored) && m_repository.save(restored, m_sessions, &error))
            m_projects.catalog = std::move(restored);
    }
    m_agent.indexWorkspaceActivity();
    m_storageWritable = error.isEmpty();
    m_projects.setWritable(m_storageWritable);
    m_agent.accountStorageWritable=[this]{return m_storageWritable;};
    m_agent.workspaceAvailable = [this](const ChatSession &s) { return m_projects.available(s.projectId,s.workspaceId); };
    m_projects.runningTasks = [this](const QString &path) {
        QStringList active;
        for (const auto &s : m_sessions) {
            const auto *w = m_projects.catalog.workspace(s.projectId, s.workspaceId);
            if (!w || w->path != path) {
                // 项目助手保持原会话归属，归档/清理还须保护已排队和在途回合实际使用的目录。
                const auto cwd = m_agent.activeDirectory(s.id);
                if (!cwd.isEmpty() && (cwd == path || cwd.startsWith(path + '/')))
                    active.append(s.title + " · " + s.id);
                continue;
            }
            if(m_networkWorkers) {
                bool busy=true;
                if(!QMetaObject::invokeMethod(m_networkWorkers,"workspaceBusy",Qt::DirectConnection,Q_RETURN_ARG(bool,busy),Q_ARG(QString,s.workspaceId)) || busy) {
                    active.append(QStringLiteral("网络协作仍在执行或等待回传 · ")+s.id);
                }
            }
            const auto running = [this](const QString &id) {
                const auto state = m_blocks.taskState(id);
                return state == int(content::TaskState::Created) || state == int(content::TaskState::Running);
            };
            if (m_agent.activeSession(s.id) || running(m_backgroundTasks.value(s.id)) || running(m_internalTasks.value(s.id)))
                active.append(s.title + " · " + s.id);
        }
        // 终端可能在后台或其他窗口存活，核对持久绑定及全部分屏，未知后端状态也阻止清理。
        const auto tabs = QSettings().value("terminal/tabs").toList();
        for (const auto &value : tabs) {
            const auto tab = value.toMap();
            const auto cwd = tab.value("cwd").toString();
            if (cwd != path && !cwd.startsWith(path + '/')) continue;
            const auto panes = terminalCommand({"list-panes", "-s", "-t", "=" + tab.value("id").toString(), "-F", "#{pane_dead}"});
            if (!panes.ok || panes.output.split('\n').contains("0"))
                active.append(QStringLiteral("终端仍在使用或存活状态待核对 · ") + tab.value("title").toString());
        }
        return active;
    };
    m_projects.saveCatalog = [this] {
        QString error;
        if (m_repository.save(m_projects.catalog, m_sessions, &error)) return true;
        setError(error);
        return false;
    };
    connect(&m_projects, &ProjectNavigator::catalogChanged, this, [this] {
        // 删除空项目组或解绑工作树后，项目工作台不能继续持有已失效的导航目标。
        if (!m_preview && m_current < 0) {
            const auto project = m_projects.catalog.find(currentProjectId());
            if (!project) { openProject(ProjectCatalog::inboxId()); return; }
            if (!currentWorkspaceId().isEmpty() && !m_projects.catalog.workspace(project->id, currentWorkspaceId())) {
                openProject(project->id); return;
            }
        }
        refreshSessions(); emit workspaceChanged();
    });
    connect(&m_projects, &ProjectNavigator::openGroup, this, &ChatController::openProject);
    connect(&m_projects, &ProjectNavigator::failure, this, &ChatController::setError);
    // 仅持有仓库写锁的宿主执行重启恢复；只读窗口看到的任务可能仍由另一实例运行。
    if (m_storageWritable) {
        m_agent.restore();
        for (auto &session : m_sessions) for (auto &message : session.messages) {
            const auto serviceId = message.activity.value("serviceId").toString();
            if ((serviceId != "local-service" && serviceId != "internal-analysis") || message.status != MessageStatus::Running) continue;
            message.status = MessageStatus::Failed;
            message.activity.insert("taskState", int(ipc::TaskState::Interrupted));
            message.activity.insert("summary", message.title + QStringLiteral(" · 结果待确认"));
            message.content += QStringLiteral("\n应用已重新启动，原后台任务不自动恢复，已有内容保留。\n");
        }
    }
    if (!error.isEmpty()) setError(error);
    m_saveTimer.setSingleShot(true);
    m_saveTimer.setInterval(500);
    connect(&m_saveTimer, &QTimer::timeout, this, &ChatController::flush);
    connect(&m_messages, &MessageListModel::pageFailure, this, &ChatController::setError);
    connect(&m_messages, &MessageListModel::contentUpdated, this, &ChatController::persistCurrent);
    connect(&m_messages, &MessageListModel::presentationChanged, this, [this] {
        // 展开、选区等纯显示状态不改变共享消息投影，不能让远端无故丢弃阅读位置。
        QScopedValueRollback<bool> publishing(m_projectingRows,true);persistCurrent();
    });
    const auto previousResource = m_projects.catalog.selectedResource;
    const bool firstOpen = m_sessions.isEmpty();
    const bool developerMode = QSettings().value("Workbench/developerMode", 0).toInt() == 1;
    // 项目与会话独立恢复：旧索引可从上次会话推导项目，但进入项目不创建聊天。
    auto project = m_projects.catalog.selectedProject;
    auto workspace = m_projects.catalog.selectedWorkspace;
    const auto ordinary = [](const ChatSession &session) { return !session.history.value("resourceId").toString().startsWith("demo-") && session.projectId != "history.section.examples"; };
    if (!m_projects.catalog.find(project) || (!developerMode && project == "history.section.examples")) {
        auto next = std::find_if(m_sessions.begin(), m_sessions.end(), [&](const auto &session) { return session.id == m_projects.catalog.selectedSession && (developerMode || ordinary(session)); });
        if (next == m_sessions.end()) next = std::find_if(m_sessions.begin(), m_sessions.end(), [&](const auto &session) { return developerMode || ordinary(session); });
        project = next == m_sessions.end() ? ProjectCatalog::inboxId() : next->projectId;
        workspace = next == m_sessions.end() ? QString{} : next->workspaceId;
    }
    if (!m_projects.catalog.workspace(project, workspace)) workspace.clear();
    openProject(project, workspace);
    // 默认不恢复只读展示页；关闭开发者模式不会删除历史资源。
    if (developerMode && !previousResource.isEmpty()) loadResourceConversation(previousResource);
    else if (developerMode && firstOpen) {
        for (const auto &entry : resourceConversations())
            if (entry.toMap().value("id") == "webchat-go") { loadResourceConversation("webchat-go"); break; }
    }
}

// 桌面与后台一次核对整份绑定。账号、权限或工作区变化后旧快照不得继续使用。
QVariantMap ChatController::browserContext() const {
    if (!m_storageWritable || !m_projects.writable() || m_preview) return {};
    const auto session = currentSessionId();
    const int account = m_agent.account();
    const auto *workspace = m_projects.catalog.workspace(currentProjectId(), currentWorkspaceId());
    // 仅普通本机会话支持单步协作。远程、归档和终端入口仍可独立浏览。
    const bool local = currentWorkspaceId().isEmpty() ||
        (workspace && workspace->launch.value("host", "local").toString() == "local");
    const int mode = session.isEmpty() || !local || !m_agent.terminalAgent().isEmpty() ||
        !m_projects.available(currentProjectId(), currentWorkspaceId()) ? browser::Manual
        : account || m_agent.nativeAvailable() ? browser::AgentSession : browser::LocalDraft;
    const int access = m_agent.fullAccess() ? browser::FullAccess
        : m_agent.workspaceWrite() ? browser::WorkspaceWrite : browser::ReadOnly;
    return {{"project", currentProjectId()}, {"workspace", currentWorkspaceId()}, {"session", session},
            {"profile", m_agent.selectedProfile()}, {"account", account}, {"model", m_agent.model()},
            {"mode", mode}, {"access", access}};
}

bool ChatController::prepareBrowserDraft(const QVariantMap &context, const QString &text) {
    // 原子检查并只写空草稿，不替换已有输入或进入人工参与、审批、设计选区等特殊回合。
    if (context.value("mode").toInt() == browser::Manual || context != browserContext() ||
        m_agent.busy() || !m_agent.approval().isEmpty() || !draft().isEmpty() ||
        !participationDraftRequest(currentSessionId()).isEmpty() ||
        designCaptureBusy() || !designSelection().value("selector").toString().isEmpty() ||
        text.size() > 8192 || !text.startsWith(QStringLiteral("[Pini Browser "))) return false;
    setDraft(text);
    return draft() == text;
}

QVariantMap ChatController::browserDraftReply(const QVariantMap &context, const QString &text) const {
    const auto state = [](browser::Reply phase) { return QVariantMap{{"phase", int(phase)}}; };
    if (context.value("mode").toInt() == browser::Manual || context != browserContext() ||
        text.size() > 8192 || !text.startsWith(QStringLiteral("[Pini Browser "))) return state(browser::Changed);
    if (!m_agent.approval().isEmpty() || !participationDraftRequest(currentSessionId()).isEmpty() ||
        designCaptureBusy() || !designSelection().value("selector").toString().isEmpty())
        return state(browser::Blocked);
    if (m_agent.busy()) return state(browser::Working);
    // 只读取原草稿对应的最近回合。新消息或不同草稿都不能替上一轮授权。
    if (!draft().isEmpty() && draft() != text) return state(browser::Changed);
    const auto &rows = m_sessions[m_current].messages;
    const ChatMessage *reply = nullptr;
    const ChatMessage *run = nullptr;
    for (auto it = rows.crbegin(); it != rows.crend(); ++it) {
        if (it->role == MessageRole::User) {
            if (it->content != text) break;
            // 单条输出完成不代表整轮成功。只认可原用户消息后紧邻的派发标记和本轮最终回执。
            if (context.value("mode").toInt() != browser::AgentSession ||
                it->status != MessageStatus::Complete || !run || run != &*it + 1 ||
                run->id.isEmpty())
                return state(browser::Interrupted);
            // 只向浏览器报告本轮连接失败的分类。未取得回合编号也不授予重发权。
            if (run->status == MessageStatus::Failed && !reply &&
                run->activity.value("taskState").toInt() == int(content::TaskState::Interrupted) &&
                run->activity.value("turnId").toString().isEmpty() &&
                run->content.startsWith(QStringLiteral("引擎应答超时（")) &&
                (run->content.contains(QStringLiteral("thread/start")) ||
                 run->content.contains(QStringLiteral("thread/resume"))))
                return state(browser::ThreadTimeout);
            if (run->status != MessageStatus::Complete || !reply || reply->status != MessageStatus::Complete ||
                reply->activity.value("serviceId") != "codex-agent" ||
                reply->activity.value("runId").toString() != run->id)
                return state(browser::Interrupted);
            if (reply->content.size() > 1024 || reply->id.isEmpty()) return state(browser::InvalidAnswer);
            return {{"phase", int(browser::Answered)}, {"message", reply->id}, {"content", reply->content}};
        }
        if (it->role == MessageRole::Notice && it->activity.value("serviceId") == "codex-agent") {
            if (run) return state(browser::Changed);
            run = &*it;
        }
        if (it->role == MessageRole::Assistant && !reply) reply = &*it;
    }
    return state(draft() == text ? browser::WaitingForSend : browser::Changed);
}

bool ChatController::currentProposalTurn(const QString &session, const QString &message) const {
    // 新用户回合可能已撤销或修订操作。只允许最近一轮的方案提交，历史回执仍可读。
    for (const auto &s : m_sessions) {
        if (s.id != session) continue;
        for (auto it = s.messages.crbegin(); it != s.messages.crend(); ++it) {
            if (it->role == MessageRole::User) return false;
            if (it->id == message) return true;
        }
        break;
    }
    return false;
}

const ChatMessage *ChatController::conversationMessage(const QString &session,const QString &message,QString *error) const {
    for(const auto &s:m_sessions)if(s.id==session) {
        for(const auto &m:s.messages)if(m.id==message)return &m;
        break;
    }
    *error=QStringLiteral("授权会话内没有此消息。");return nullptr;
}
bool ChatController::projectInUse(const QString &project) const {
    // 网络任务仍需回填原会话，未确认完成前保留项目归属。
    if(m_networkWorkers) { bool busy=true; if(!QMetaObject::invokeMethod(m_networkWorkers,"projectBusy",Qt::DirectConnection,Q_RETURN_ARG(bool,busy),Q_ARG(QString,project)) || busy) return true; }
    for(const auto &s:m_sessions)if(s.projectId==project) {
        const auto running=[this](const QString &id){const auto state=m_blocks.taskState(id);return state==int(content::TaskState::Created)||state==int(content::TaskState::Running);};
        // 无工作区的聊天也可能正在执行或被交互终端接管，不能只按文件目录检查。
        if(m_agent.activeSession(s.id) || !m_agent.canTransferInput(s.id) || running(m_backgroundTasks.value(s.id)) || running(m_internalTasks.value(s.id)))return true;
    }
    return false;
}
QString ChatController::conversationDirectory(const QString &session) const {
    for(const auto &s:m_sessions)if(s.id==session)return m_repository.sessionDirectory(s.projectId,s.id);
    return {};
}
QJsonObject ChatController::conversationSnapshot(const QString &id, const QString &before, QString *error) const
{
    for (const auto &session : m_sessions) {
        if (session.id != id) continue;
        qsizetype end = session.messages.size();
        if (!before.isEmpty()) {
            end = 0;
            while (end < session.messages.size() && session.messages[end].id != before) ++end;
            if (end == session.messages.size()) { *error = QStringLiteral("历史位置已变化，请重新加载。"); return {}; }
        }
        QJsonArray rows; qsizetype bytes = 0, first = end;
        // 快照只读取授权会话，不切换桌面当前聊天；每页同时限制条数及编码后的体积。
        for (qsizetype i = end; i > 0 && rows.size() < 30; --i) {
            const auto &m = session.messages[i - 1];
            const auto row=sharedRow(m,int(i-1));
            const auto size = QJsonDocument(row).toJson(QJsonDocument::Compact).size();
            if (!rows.isEmpty() && bytes + size > 200 * 1024) break;
            rows.prepend(row); bytes += size; first = i - 1;
        }
        return {{"session",id},{"title",session.title},{"items",rows},{"older",first>0?QJsonValue(rows.first().toObject()["id"]):QJsonValue()},
            {"running",m_agent.activeSession(id)?1:0}};
    }
    *error = QStringLiteral("会话不存在。"); return {};
}
QJsonObject ChatController::conversationRunSnapshot(const QString &id,const QString &run,const QString &after,QString *error,bool anchorOnly) const {
    // 只发布指定执行的真实消息；下轮输入不属于当前节点，不按时间猜测归属。
    for(const auto &session:m_sessions)if(session.id==id) {
        qsizetype marker=-1;
        for(qsizetype i=0;i<session.messages.size();++i)if(session.messages[i].id==run && session.messages[i].role==MessageRole::Notice && session.messages[i].activity.value("serviceId")=="codex-agent"){marker=i;break;}
        if(marker<0)break;
        qsizetype first=marker>0 && session.messages[marker-1].role==MessageRole::User?marker-1:marker,end=session.messages.size();
        for(qsizetype i=marker+1;i<end;++i)if(session.messages[i].role==MessageRole::Notice && session.messages[i].activity.value("serviceId")=="codex-agent") {end=i>first && session.messages[i-1].role==MessageRole::User?i-1:i;break;}
        if(!after.isEmpty()) {bool found=false;for(qsizetype i=first;i<end;++i)if(session.messages[i].id==after){first=i+1;found=true;break;}if(!found){*error=QStringLiteral("讨论位置已变化，请重新加载。");return {};}}
        // 跳转沿用原执行边界和消息 ID，只返回起点，不构造长消息预览。
        if (anchorOnly && first < end)
            return {{"items", QJsonArray{QJsonObject{{"id",session.messages[first].id},{"position",int(first)}}}}};
        QJsonArray rows;qsizetype bytes=0,next=first;
        for(;next<end && rows.size()<20;++next){const auto &message=session.messages[next];auto row=sharedRow(message,int(next));
            // 单条超长内容保留明确截断提示，完整消息仍可在原执行会话查看。
            auto preview=message.content.left(65536);if(preview.size()<message.content.size() && !preview.isEmpty() && preview.back().isHighSurrogate() && message.content[preview.size()].isLowSurrogate())preview.chop(1);
            row["text"]=preview;row["truncated"]=message.content.size()>preview.size()?1:0;
            // 跨会话只传图片存在标记，原执行会话重新校验访问权限并提供预览。
            for (const auto &attachment : row.take("attachments").toArray()) {
                if (attachment.toObject().value("kind").toInt() == 1) {
                    row["hasImages"] = true;
                    break;
                }
            }
            row["title"]=message.title.left(512);const auto size=QJsonDocument(row).toJson(QJsonDocument::Compact).size();if(!rows.isEmpty() && bytes+size>512*1024)break;bytes+=size;rows.append(row);}
        return {{"items",rows},{"next",next<end && !rows.isEmpty()?rows.last().toObject()["id"]:QJsonValue()}, {"session",id},{"run",run}};
    }
    *error=QStringLiteral("此执行暂无可读取的会话记录。");return {};
}
QJsonObject ChatController::conversationInfo(const QString &id,QString *error) const {
    for(const auto &session:m_sessions)if(session.id==id)return {{"session",id},{"title",session.title.left(512)},
        {"running",m_agent.activeSession(id)?1:0},{"count",int(session.messages.size())}};
    *error=QStringLiteral("会话不存在。");return {};
}
QJsonArray ChatController::conversationRows(const QString &id,const QSet<QString> &messages,QString *error) const {
    for(const auto &session:m_sessions)if(session.id==id){
        QJsonArray rows;
        // 一帧内的多个更新共用一次顺序扫描，避免逐条查找放大长历史的遍历成本。
        for(qsizetype i=0;i<session.messages.size();++i){
            if(messages.contains(session.messages[i].id))rows.append(sharedRow(session.messages[i],int(i)));
            if(rows.size()==messages.size())return rows;
        }
        if(rows.size()!=messages.size())*error=QStringLiteral("消息位置已变化。");
        return rows;
    }
    *error=QStringLiteral("会话不存在。");return {};
}
void ChatController::setProjectGroups(QObject *value) {
    m_projectGroups=value;if(value)connect(value,&QObject::destroyed,this,[this]{if(!m_projectGroups)emit projectGroupsChanged();});emit projectGroupsChanged();
}
QString ChatController::repositoryPath() const {
    const auto *w=m_projects.catalog.workspace(currentProjectId(),currentWorkspaceId());
    if(!w)return workspacePath();
    if(w->launch.value("provider")=="folder.detached") {
        const auto path=w->launch.value("repositoryRoot").toString();
        return QFileInfo(path).canonicalFilePath()==path?path:QString();
    }
    if(w->launch.value("provider").toString()!="folder.workspace")return workspacePath();
    const auto *source=m_projects.catalog.find(w->launch.value("taskSource").toString());
    if(!source || source->groupId()!=currentProjectId())return {};
    // 文件和执行根仍为父目录；Git操作只定位到创建时确认的任务来源仓库。
    const auto canonical = QFileInfo(source->rootPath()).canonicalFilePath();
    return canonical == source->rootPath() ? canonical : QString();
}
void ChatController::setMobile(QObject *value)
{
    m_mobile = value;
    if (value) connect(value, &QObject::destroyed, this, [this] { if (!m_mobile) emit mobileChanged(); });
    emit mobileChanged();
}

void ChatController::setSsh(QObject *value)
{
    m_ssh = value;
    if (value) connect(value, &QObject::destroyed, this, [this] { if (!m_ssh) emit sshChanged(); });
    emit sshChanged();
}

void ChatController::setBots(QObject *value)
{
    m_bots = value;
    if (value) connect(value, &QObject::destroyed, this, [this] { if (!m_bots) emit botsChanged(); });
    emit botsChanged();
}

void ChatController::setPlugins(QObject *value)
{
    m_plugins = value;
    if (value) connect(value, &QObject::destroyed, this, [this] { if (!m_plugins) emit pluginsChanged(); });
    emit pluginsChanged();
}

ChatController::~ChatController()
{
    // 先断开后台回调再销毁成员，避免等待子进程退出时访问已销毁的内容仓库。
    disconnect(&m_service, nullptr, this, nullptr);
    m_service.setEventSink({});
    m_mediaTask.stopAll();
    m_internalTask.stopAll();
    m_blocks.interrupt(QStringLiteral("应用正在退出，后台任务不自动重新执行"));
    drainServiceBlocks();
    flush();
    disconnect(&m_blocks, nullptr, this, nullptr);
    m_service.stop();
}

MessageListModel *ChatController::messages() { return &m_messages; }
SessionListModel *ChatController::sessions() { return &m_sessionModel; }
QString ChatController::currentSessionId() const { return m_current < 0 ? QString() : m_sessions[m_current].id; }
QString ChatController::sessionTitle() const { return m_preview ? m_previewTitle : m_current < 0 ? QStringLiteral("新聊天") : m_sessions[m_current].title; }
QString ChatController::draft() const { return m_preview ? m_previewDraft : m_current < 0 ? QString() : m_sessions[m_current].draft; }
QString ChatController::errorMessage() const { return m_error; }
QString ChatController::storagePath() const { return m_repository.filePath(); }
bool ChatController::previewMode() const { return m_preview; }
QString ChatController::createId() const { return QUuid::createUuid().toString(QUuid::WithoutBraces); }

void ChatController::setDraft(const QString &text)
{
    if (!m_storageWritable) return;
    if (m_preview) {
        if (m_previewDraft != text) { m_previewDraft = text; emit draftChanged(); }
        return;
    }
    if (m_current < 0 || text == draft()) return;
    m_sessions[m_current].draft = text;
    emit draftChanged();
    m_saveTimer.start();
}

QString ChatController::projectName() const
{
    const auto *project = m_projects.catalog.find(currentProjectId());
    return project ? project->name : QString{};
}

QString ChatController::workspacePath() const
{
    if (m_preview) return {};
    const auto *workspace = m_projects.catalog.workspace(currentProjectId(), currentWorkspaceId());
    return workspace ? workspace->path : QString{};
}

void ChatController::openProject(const QString &project, const QString &workspace)
{
    if (!m_projects.catalog.find(project) || (!workspace.isEmpty() && !m_projects.catalog.workspace(project, workspace))) {
        setError(QStringLiteral("项目或工作区不存在。")); return;
    }
    // 先保留活动会话再解除界面选择；Agent按会话继续运行，不取消或重放后台回合。
    m_current = -1;
    m_preview = false;
    m_previewDraft.clear();
    m_projects.catalog.selectedProject = project;
    m_projects.catalog.selectedWorkspace = workspace;
    m_projects.catalog.selectedResource.clear();
    m_messages.setContentContext({}, &m_blocks);
    m_messages.replace({});
    refreshSessions();
    emit sessionChanged();
    emit backgroundTaskChanged();
    emit draftChanged();
    m_saveTimer.start();
}

void ChatController::openGroup(const QString &project, const QString &workspace)
{
    for (const auto &session : m_sessions) {
        if (session.projectId == project && session.workspaceId == workspace) {
            selectSession(session.id);
            return;
        }
    }
    newGroupSession(project, workspace);
}

bool ChatController::moveToGroup(const QString &project, const QString &workspace)
{
    if (m_preview || m_current < 0 || !m_storageWritable) return false;
    auto &session = m_sessions[m_current];
    if (session.projectId != project || (!workspace.isEmpty() && !m_projects.catalog.workspace(project, workspace))) return false;
    if (!m_projects.available(project,workspace) || (!workspacePath().isEmpty() && !m_projects.runningTasks(workspacePath()).isEmpty()))
        return false;
    session.workspaceId = workspace;
    refreshSessions();
    // 只更新导航和文件区，移动会话时保留正文的阅读位置和选区。
    emit workspaceChanged();
    m_saveTimer.start();
    return true;
}

void ChatController::newSession()
{
    if (m_current >= 0 && !m_preview) {
        const auto session = m_sessions.at(m_current);
        newGroupSession(session.projectId, session.workspaceId);
    } else newGroupSession(currentProjectId().isEmpty() ? ProjectCatalog::inboxId() : currentProjectId(), currentWorkspaceId());
}

void ChatController::newGroupSession(const QString &project, const QString &workspace)
{
    if (!m_projects.catalog.find(project) || (!workspace.isEmpty() && !m_projects.catalog.workspace(project, workspace))) return;
    if (!m_storageWritable && !m_sessions.isEmpty()) { setError(QStringLiteral("项目目录只读，无法新建聊天。")); return; }
    ChatSession session;
    session.projectId = project;
    session.workspaceId = workspace;
    session.id = createId();
    session.title = QStringLiteral("新聊天");
    m_sessions.prepend(session);
    m_current = 0;
    m_projects.catalog.selectedProject = project;
    m_projects.catalog.selectedWorkspace = workspace;
    m_projects.catalog.selectedSession = session.id;
    m_projects.catalog.selectedResource.clear();
    m_preview = false;
    m_messages.setContentContext(session.id, &m_blocks);
    m_messages.replace({});
    refreshSessions();
    emit sessionChanged();
    emit backgroundTaskChanged();
    emit draftChanged();
    m_saveTimer.start();
}

void ChatController::selectSession(const QString &id)
{
    for (int i = 0; i < m_sessions.size(); ++i) {
        if (m_sessions[i].id != id) continue;
        m_current = i;
        m_projects.catalog.selectedProject = m_sessions[i].projectId;
        m_projects.catalog.selectedWorkspace = m_sessions[i].workspaceId;
        m_projects.catalog.selectedSession = id;
        m_projects.catalog.selectedResource.clear();
        m_saveTimer.start();
        m_preview = false;
        m_messages.setContentContext(id, &m_blocks);
        m_messages.replace(m_sessions[i].messages);
        refreshSessions();
        emit sessionChanged();
        emit backgroundTaskChanged();
        emit draftChanged();
        return;
    }
}

bool ChatController::sendMessage()
{
    return sendDraft({});
}

bool ChatController::sendImageMessage(const QString &session, const QVariantList &images)
{
    // 图片由桌面在点击发送时显式提供。纯文本 CLI、审批和自动派发无法顺带消费。
    if (images.isEmpty() || session != currentSessionId() || (!m_preview && session.isEmpty())) {
        setError(QStringLiteral("图片或目标会话已变化，请重新确认。"));
        return false;
    }
    if (draft().trimmed().startsWith('/') || (!m_preview && (!designSelection().isEmpty() ||
        !m_agent.approval().isEmpty() || !m_agent.inputMessageMetadata(m_sessions[m_current]).isEmpty()))) {
        setError(QStringLiteral("本地指令、审批、人工参与或页面附件不能同时携带图片。"));
        return false;
    }
    return sendDraft(images);
}

bool ChatController::sendDraft(const QVariantList &images)
{
    const auto text = images.isEmpty() ? draft().trimmed() : imageMessageText(draft());
    if (!m_storageWritable) { setError(QStringLiteral("项目目录只读，无法保存消息。")); return false; }
    if ((!m_preview && m_current < 0) || text.isEmpty()) return false;
    if (!m_preview && !m_agent.nativeAvailable() && !m_sessions[m_current].history.value("terminalSource").toMap().isEmpty()) {
        setError(QStringLiteral("此会话请在终端续接并输入；草稿已保留，尚未发送给Agent。"));return false;
    }
    if (designCaptureBusy()) { setError(QStringLiteral("正在准备页面截图，请稍后发送。")); return false; }
    if (text.size() > 64 * 1024) {
        setError(QStringLiteral("单条消息不能超过 64K 字符，请拆分后发送。"));
        return false;
    }
    if (!m_preview && (m_agent.account() || m_agent.nativeAvailable())) {
        if (!images.isEmpty()) return m_agent.submitImages(currentSessionId(), text, workspacePath(), images);
        return m_agent.submit(text,workspacePath());
    }
    if (m_preview) {
        // 预览输入只创建新的本地会话，样例不混入真实聊天历史。
        const auto previewText = draft();
        newSession();
        if (m_preview || m_current < 0) return false;
        if (!images.isEmpty()) setDraft(previewText);
    }
    ChatMessage message;
    QString imagePath;
    auto &session = m_sessions[m_current];
    const auto error = design::apply(design::pending(session), m_repository.sessionDirectory(session.projectId,session.id), message, imagePath);
    if (!error.isEmpty()) { setError(error); return false; }
    if (!images.isEmpty()) {
        QStringList paths;
        if (!imagePath.isEmpty()) paths.append(imagePath);
        const auto issue = appendMessageImages(m_repository.sessionDirectory(session.projectId, session.id),
                                               images, message.attachments, paths);
        if (!issue.isEmpty()) { setError(issue); return false; }
    }
    message.id = createId();
    message.content = text;
    // 仅本地模式只保存本条聊天；用户选择执行账号后由 Agent 模块处理派发。
    ChatMessage notice;
    notice.id = createId();
    notice.role = MessageRole::Notice;
    notice.content = QStringLiteral("消息已保存在本地。可在会话执行设置中选择 Codex。");
    // 纯文字和设计选区保留原有的通知顺序及保存路径。
    if (images.isEmpty()) {
        design::setPending(session, {});
        emit designSelectionChanged();
        if (m_messages.count() == 0) {
            session.title = text.simplified().left(32);
            emit sessionChanged();
        }
        session.draft.clear();
        emit draftChanged();
        m_messages.append(message);
        m_messages.append(notice);
        flush();
        return true;
    }
    const auto before = session;
    design::setPending(session, {});
    if (session.messages.isEmpty()) session.title = text.simplified().left(32);
    session.draft.clear();
    session.messages.append(message);
    session.messages.append(notice);
    session.updatedAt = notice.createdAt;
    // 本地图片先持久化，成功后才通知桌面清空该会话的图片草稿。
    QString issue;
    if (!saveNow(&issue)) {
        session = before;
        setError(issue);
        return false;
    }
    {
        QScopedValueRollback<bool> publishing(m_projectingRows, true);
        m_messages.append(message);
        m_messages.append(notice);
    }
    emit designSelectionChanged();
    emit sessionChanged();
    emit draftChanged();
    emit conversationProjectionReset(currentSessionId());
    return true;
}

QVariantList ChatController::resourceConversations() const
{
    // 已转为可写会话的历史只显示在项目树内，老版未迁移的资源仍可直接预览。
    QSet<QString> imported;
    for (const auto &session : m_sessions) imported.insert(session.history.value("resourceId").toString());
    auto entries = m_resources.list();
    entries.removeIf([&imported](const QVariant &entry) { return imported.contains(entry.toMap().value("id").toString()); });
    return entries;
}
QVariantList ChatController::navigationEntries() const { return m_resources.navigation(); }
QVariantMap ChatController::navigationInfo() const { return m_resources.navigationInfo(); }
QString ChatController::resourcePath() const { return m_resources.rootPath(); }
void ChatController::showPreview() { loadResourceConversation("demo-basic"); }
void ChatController::showLongPreview() { loadResourceConversation("demo-code"); }
void ChatController::showLargeChatPreview() { loadResourceConversation("demo-long-chat"); }
void ChatController::showConversationPreview() { loadResourceConversation("qt-discussion"); }

void ChatController::loadResourceConversation(const QString &id)
{
    QString error;
    const auto resource = m_resources.manifest(id, &error);
    if (!error.isEmpty()) { setError(error); return; }
    auto latest = m_resources.page(resource, resource.pageCount - 1, &error);
    if (!error.isEmpty()) { setError(error); return; }
    // 导入的历史是只读资源，不写回原始 Codex 会话，也不覆盖本地聊天。
    m_preview = true;
    m_projects.catalog.selectedResource = id;
    m_saveTimer.start();
    m_previewTitle = resource.title;
    m_changeSummary = resource.changeSummary;
    m_activityStatus = resource.activityStatus;
    m_previewDraft.clear();
    m_messages.setContentContext(QStringLiteral("resource.") + QString::fromLatin1(QCryptographicHash::hash(id.toUtf8(), QCryptographicHash::Sha256).toHex()), &m_blocks);
    m_messages.replacePaged(std::move(latest), resource.messageCount, resource.pageCount - 2,
        [repository = m_resources, resource](int number) {
            MessageListModel::OlderPage result;
            result.messages = repository.page(resource, number, &result.error);
            return result;
        });
    emit sessionChanged();
    emit backgroundTaskChanged();
    emit draftChanged();
}

int ChatController::backgroundTaskState() const
{
    return m_blocks.taskState(backgroundTaskId());
}
void ChatController::runBackgroundTask()
{
    if (!m_projects.available(currentProjectId(),currentWorkspaceId())) { setError(QStringLiteral("工作区当前不可执行任务。")); return; }
    if (backgroundTaskState() == int(ipc::TaskState::Created) || backgroundTaskState() == int(ipc::TaskState::Running)) return;
    if (m_service.state() == ipc::ServiceState::Failed && m_service.processId() > 0) {
        setError(QStringLiteral("后台进程正在结束，请稍后重试。")); return;
    }
    if (m_waitingTasks.size() >= 16) { setError(QStringLiteral("待派发后台任务已满，请稍后重试。")); return; }
    if (m_preview) newSession();
    if (m_current < 0 || !m_storageWritable) { setError(QStringLiteral("会话无法保存，未启动后台任务。")); return; }
    if (m_sessions[m_current].messages.isEmpty()) {
        m_sessions[m_current].title = QStringLiteral("后台通信任务");
        emit sessionChanged();
    }
    ContentBlock block;
    block.id = createId(); block.taskId = createId(); block.conversationId = currentSessionId();
    block.title = QStringLiteral("后台通信任务"); block.text = QStringLiteral("等待独立后台进程接收任务。\n");
    QString error;
    if (!m_blocks.prepare(block, &error)) { setError(error); return; }
    m_backgroundTasks.insert(block.conversationId, block.taskId);
    m_waitingTasks.append({{"conversationId", block.conversationId}, {"taskId", block.taskId}, {"blockId", block.id}, {"kind", 1}, {"title", block.title}});
    emit backgroundTaskChanged();
    if (m_service.state() == ipc::ServiceState::Ready) dispatchBackgroundTasks();
    else m_service.start();
}
void ChatController::dispatchBackgroundTasks()
{
    const auto tasks = m_waitingTasks; m_waitingTasks.clear();
    for (const auto &task : tasks) {
        const auto taskId = task.value("taskId").toString();
        const auto id = m_service.request("task.start", task);
        if (id.isEmpty()) m_blocks.interrupt(QStringLiteral("后台请求队列未接受任务"), taskId, ipc::TaskState::Failed);
        else m_taskRequests.insert(id, taskId);
    }
}
void ChatController::cancelBackgroundTask()
{
    const auto taskId = backgroundTaskId();
    if (taskId.isEmpty()) return;
    // 尚未派发的任务直接在宿主取消，不因点击取消而额外启动工作进程。
    for (int i = 0; i < m_waitingTasks.size(); ++i) if (m_waitingTasks[i].value("taskId").toString() == taskId) {
        m_waitingTasks.removeAt(i); m_blocks.interrupt(QStringLiteral("任务在派发前被用户取消"), taskId, ipc::TaskState::Cancelled); return;
    }
    const auto id = m_service.request("task.cancel", {{"taskId", taskId}});
    if (id.isEmpty()) setError(QStringLiteral("后台暂不可达，无法确认取消结果；不会自动重跑任务。"));
    else m_taskRequests.insert(id, taskId);
}
int ChatController::internalTaskState() const
{
    if (m_preview) return -1;
    return m_blocks.taskState(m_internalTasks.value(currentSessionId()));
}
void ChatController::analyzeLoadedConversation()
{
    if (!m_projects.available(currentProjectId(),currentWorkspaceId())) { setError(QStringLiteral("工作区当前不可执行任务。")); return; }
    if (internalTaskState() == int(content::TaskState::Created) || internalTaskState() == int(content::TaskState::Running)) return;
    // 只复制已加载消息的共享字符串快照，统计本身在线程池执行，不读取额外历史页。
    QStringList texts;
    for (int row = 0; row < m_messages.count(); ++row) texts.append(m_messages.data(m_messages.index(row), MessageListModel::ContentRole).toString());
    const auto sourceTitle = sessionTitle();
    if (m_preview) newSession();
    if (m_current < 0 || !m_storageWritable) { setError(QStringLiteral("会话无法保存，未启动内部任务。")); return; }
    if (m_sessions[m_current].messages.isEmpty()) {
        m_sessions[m_current].title = QStringLiteral("会话内容统计"); emit sessionChanged();
    }
    ContentBlock block;
    block.id = createId(); block.taskId = createId(); block.conversationId = currentSessionId();
    block.title = QStringLiteral("已加载会话内容统计");
    const auto conversationId = block.conversationId, taskId = block.taskId;
    QString error;
    if (!m_internalTask.start(std::move(block), std::move(texts), sourceTitle, &error)) { setError(error); return; }
    m_internalTasks.insert(conversationId, taskId); emit backgroundTaskChanged();
}
void ChatController::cancelInternalTask()
{
    if (!m_preview) {
        const auto id = m_internalTasks.value(currentSessionId()); m_internalTask.cancel(id); m_mediaTask.cancel(id);
    }
}
void ChatController::exportBlock(const QVariantMap &block, const QUrl &target)
{
    if (!target.isLocalFile() || m_exportPending > 0) { setError(QStringLiteral("请选择本机导出位置，并等待已有导出任务完成")); return; }
    auto snapshot = m_blocks.snapshot(block.value("blockId").toString());
    if (snapshot.isEmpty()) snapshot = block;
    ++m_exportPending;
    auto *watcher = new QFutureWatcher<bool>(this);
    const auto path = target.toLocalFile();
    connect(watcher, &QFutureWatcher<bool>::finished, this, [this, watcher, path] {
        --m_exportPending;
        bool success = false;
        try { success = watcher->result(); } catch (...) {}
        if (success) emit blockExported(path);
        else setError(QStringLiteral("内容导出失败，原始内容已保留"));
        watcher->deleteLater();
    });
    // 用户选择目标后才写文件，序列化和落盘均离开GUI线程；导出不改变块或任务状态。
    watcher->setFuture(QtConcurrent::run(&m_exporter, [snapshot, path] {
        const auto bytes = QJsonDocument::fromVariant(snapshot).toJson();
        QSaveFile file(path);
        if (!file.open(QIODevice::WriteOnly)) return false;
        file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        return file.write(bytes) == bytes.size() && file.commit();
    }));
}
QString ChatController::publishSharedAttachment(const QString &id, const QString &messageId,
    const QVariantMap &attachment, QString *error)
{
    if (!m_storageWritable) {
        *error = QStringLiteral("会话存储不可写。");
        return {};
    }
    for (auto &session : m_sessions) {
        if (session.id != id) continue;
        for (const auto &message : session.messages) {
            if (message.id != messageId) continue;
            if (message.attachments != QVariantList{attachment}) {
                *error = QStringLiteral("附件发布标识冲突。");
                return {};
            }
            return message.id;
        }
        const auto before = session;
        ChatMessage message;
        message.id = messageId;
        message.role = MessageRole::Tool;
        message.title = QStringLiteral("共享附件");
        message.content = attachment.value("name").toString();
        message.attachments = {attachment};
        message.expanded = true;
        session.messages.append(message);
        session.updatedAt = QDateTime::currentDateTimeUtc();
        // 先持久化再通知订阅者；上传成功不等于已经向模型派发。
        if (!m_repository.save(m_projects.catalog, m_sessions, error)) {
            session = before;
            return {};
        }
        if (!m_preview && currentSessionId() == id) m_messages.append(message);
        emit conversationRowChanged(id, message.id);
        refreshSessions();
        qInfo() << "共享附件已保存，会话：" << id << "消息：" << messageId;
        return message.id;
    }
    *error = QStringLiteral("目标会话不存在。");
    return {};
}

void ChatController::attachImage(const QUrl &file)
{
    if (!m_storageWritable || !file.isLocalFile() || m_exportPending) {
        setError(QStringLiteral("请选择本地图片，并等待当前文件操作完成。"));
        return;
    }
    if (m_preview) newSession();
    // 创建失败时仍停留在只读预览，不能将图片加入背后的旧会话。
    if (m_preview || m_current < 0) return;
    const auto id = currentSessionId();
    const auto directory = m_repository.sessionDirectory(currentProjectId(), id);
    ++m_exportPending;
    auto *watcher = new QFutureWatcher<ImageImport>(this);
    connect(watcher, &QFutureWatcher<ImageImport>::finished, this, [this, watcher, id] {
        --m_exportPending;
        const auto imported = watcher->result();
        watcher->deleteLater();
        if (!imported.error.isEmpty()) { setError(imported.error); return; }
        // 导入完成时用户可能已切换聊天；始终按选择图片时的会话身份发布。
        for (auto &session : m_sessions) {
            if (session.id != id) continue;
            ChatMessage image;
            image.id = createId();
            image.role = MessageRole::Tool;
            image.title = QStringLiteral("图片");
            image.activity = {{"kind", 3}, {"summary", imported.attachment.value("name")}};
            image.expanded = true;
            image.attachments = {imported.attachment};
            session.messages.append(image);
            emit conversationProjectionReset(id);
            session.updatedAt = QDateTime::currentDateTimeUtc();
            if (!m_preview && currentSessionId() == id) m_messages.append(image);
            refreshSessions();
            flush();
            break;
        }
    });
    watcher->setFuture(QtConcurrent::run(&m_exporter, [path = file.toLocalFile(), directory] {
        return importConversationImage(path, directory, QFileInfo(path).fileName());
    }));
}

void ChatController::openImageSequence(const QUrl &folder)
{
    if (!m_projects.available(currentProjectId(),currentWorkspaceId())) { setError(QStringLiteral("工作区当前不可执行任务。")); return; }
    if (!folder.isLocalFile()) { setError(QStringLiteral("请选择本机图片目录")); return; }
    if (internalTaskState() == 0 || internalTaskState() == 1) { setError(QStringLiteral("请先等待或取消当前内部任务")); return; }
    if (m_preview) newSession();
    if (m_current < 0 || !m_storageWritable) { setError(QStringLiteral("会话无法保存，未加载图片")); return; }
    if (m_sessions[m_current].messages.isEmpty()) { m_sessions[m_current].title = QStringLiteral("图片序列"); emit sessionChanged(); }
    ContentBlock block; block.id = createId(); block.taskId = createId(); block.conversationId = currentSessionId();
    const auto taskId = block.taskId, conversation = block.conversationId;
    QString error;
    if (!m_mediaTask.start(std::move(block), folder.toLocalFile(), &error)) { setError(error); return; }
    m_internalTasks.insert(conversation, taskId); emit backgroundTaskChanged();
}
void ChatController::saveMedia(const QVariantMap &block, const QString &resourceId, const QUrl &attachment, const QUrl &target)
{
    QUrl source;
    if (!attachment.isEmpty()) {
        for (const auto &message : m_messages.messages()) for (const auto &entry : message.attachments)
            if (QUrl(entry.toMap().value("url").toString()) == attachment) source = attachment;
    } else source = mediaSource(block, resourceId);
    const auto path = source.toLocalFile();
    if (!source.isLocalFile() || !target.isLocalFile() || path.isEmpty() || m_exportPending > 0
        || QFileInfo(path).canonicalFilePath() != path || QFileInfo(target.toLocalFile()).absoluteFilePath() == path
        || QFileInfo(target.toLocalFile()).canonicalFilePath() == path || block.value("sourceKind").toInt() == int(content::BlockSource::External)) {
        setError(QStringLiteral("图片未授权、目标不可用或已有导出正在进行")); return;
    }
    ++m_exportPending;
    auto *watcher = new QFutureWatcher<QString>(this);
    connect(watcher, &QFutureWatcher<QString>::finished, this, [this, watcher, savedPath = target.toLocalFile()] {
        --m_exportPending;
        QString error;
        try { error = watcher->result(); } catch (...) { error = QStringLiteral("后台复制发生异常"); }
        if (!error.isEmpty()) {
            qWarning().noquote() << "原始图片保存失败，目标：" << savedPath << "原因：" << error;
            setError(QStringLiteral("原始图片保存失败：") + error);
        } else {
            qInfo().noquote() << "原始图片已保存，目标：" << savedPath;
            emit mediaSaved(savedPath);
        }
        watcher->deleteLater();
    });
    // 复制原始字节而非缩小纹理，耗时IO交给独立后台模块。
    watcher->setFuture(QtConcurrent::run(&m_exporter, [path, destination = target.toLocalFile()] {
        return MediaFileExporter::copyOriginal(path, destination);
    }));
}
QUrl ChatController::mediaSource(const QVariantMap &view, const QString &resourceId) const
{
    const auto id = view.value("blockId").toString();
    const auto current = m_blocks.snapshot(id);
    const auto block = current.isEmpty() ? view : current;
    // 外部协议尚未协商资源授权，不允许外部事件借已知资源ID读取宿主文件。
    if (block.value("sourceKind").toInt() == int(content::BlockSource::External)) return {};
    const auto data = block.value("data").toMap();
    bool allowed = data.value("resourceId").toString() == resourceId;
    for (const auto &frame : data.value("frames").toList()) if (frame.toMap().value("resourceId").toString() == resourceId) { allowed = true; break; }
    return allowed ? m_mediaCatalog.source(resourceId) : QUrl{};
}
void ChatController::drainServiceBlocks()
{
    m_blockUpdateTimer.stop();
    const auto ids = m_dirtyBlocks; m_dirtyBlocks.clear();
    for (const auto &id : ids) applyServiceBlock(id);
}
void ChatController::applyServiceBlock(const QString &id)
{
    const auto *block = m_blocks.find(id);
    if (!block || block->mode != content::ContentMode::Dynamic) return;
    int sessionIndex = -1;
    for (int i = 0; i < m_sessions.size(); ++i) if (m_sessions[i].id == block->conversationId) { sessionIndex = i; break; }
    if (sessionIndex < 0) return;
    auto &session = m_sessions[sessionIndex];
    ChatMessage message;
    const auto found = std::find_if(session.messages.cbegin(), session.messages.cend(), [&](const ChatMessage &entry) { return entry.id == id; });
    if (found != session.messages.cend()) message = *found;
    message.id = block->id; message.role = MessageRole::Tool; message.title = block->title;
    message.content = block->text;
    // 外部任务状态显式映射，不能把完成2、失败3误当成已有消息状态。
    switch (block->state) {
    case ipc::TaskState::Complete: message.status = MessageStatus::Complete; break;
    case ipc::TaskState::Cancelled: message.status = MessageStatus::Cancelled; break;
    case ipc::TaskState::Failed:
    case ipc::TaskState::Interrupted: message.status = MessageStatus::Failed; break;
    default: message.status = MessageStatus::Running; break;
    }
    const auto stateLabel = block->state == ipc::TaskState::Created ? QStringLiteral("等待接收") : block->state == ipc::TaskState::Running ? QStringLiteral("运行中")
        : block->state == ipc::TaskState::Complete ? QStringLiteral("已完成") : block->state == ipc::TaskState::Cancelled ? QStringLiteral("已取消")
        : block->state == ipc::TaskState::Interrupted ? QStringLiteral("结果待确认") : QStringLiteral("未能执行");
    message.activity = {{"kind", 2}, {"summary", block->title + " · " + stateLabel}, {"serviceId", block->source == content::BlockSource::Internal ? "internal-analysis" : "local-service"}, {"taskId", block->taskId}, {"blockId", block->id},
        {"blockKind", int(block->kind)}, {"contentMode", int(block->mode)}, {"sourceKind", int(block->source)}, {"taskState", int(block->state)}, {"revision", block->revision}};
    if (!block->data.isEmpty()) message.activity.insert("data", block->data.toVariantMap());
    if (found == session.messages.cend()) { message.expanded = true; session.messages.append(message); }
    else session.messages[std::distance(session.messages.cbegin(), found)] = message;
    session.updatedAt = QDateTime::currentDateTimeUtc();
    if (!m_preview && m_current == sessionIndex) { QScopedValueRollback<bool> publishing(m_projectingRows,true); m_messages.upsertServiceMessage(message); }
    else { refreshSessions(); m_saveTimer.start(); }
    emit conversationRowChanged(session.id,message.id);
    emit backgroundTaskChanged();
}

void ChatController::copyText(const QString &text) { QGuiApplication::clipboard()->setText(text); }
void ChatController::clearError() { setError({}); }
void ChatController::setDarkTheme(bool dark)
{
    m_messages.setDark(dark);
    QGuiApplication::styleHints()->setColorScheme(dark ? Qt::ColorScheme::Dark : Qt::ColorScheme::Light);
}

void ChatController::persistCurrent()
{
    if (m_preview || m_current < 0) return;
    auto &session = m_sessions[m_current];
    session.messages = m_messages.messages();
    if(!m_projectingRows)emit conversationProjectionReset(session.id);
    session.updatedAt = QDateTime::currentDateTimeUtc();
    refreshSessions();
    m_saveTimer.start();
}

void ChatController::refreshSessions() { m_sessionModel.replace(m_sessions); m_projects.refresh(m_sessions); }
void ChatController::setError(const QString &message)
{
    if (message == m_error) return;
    m_error = message;
    if (!message.isEmpty()) qCWarning(chatLog).noquote() << message;
    emit errorChanged();
}
bool ChatController::saveNow(QString *error)
{
    m_saveTimer.stop();
    if (!m_storageWritable) { *error = QStringLiteral("项目目录只读。"); return false; }
    return m_repository.save(m_projects.catalog, m_sessions, error);
}
void ChatController::flush()
{
    m_saveTimer.stop();
    if (!m_storageWritable) return;
    QString error;
    if (!saveNow(&error)) setError(error);
}

} // namespace exagent

void exagent::ChatController::setNetworkWorkers(QObject *value) {
    m_networkWorkers=value;
    if(value) connect(value,&QObject::destroyed,this,[this]{if(!m_networkWorkers) emit networkWorkersChanged();});
    emit networkWorkersChanged();
}
