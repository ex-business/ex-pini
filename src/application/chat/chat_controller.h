#pragma once
#include <QImage>
#include <QJsonArray>
#include <QSet>

#include "infrastructure/storage/project_repository.h"
#include "application/project/project_navigator.h"
#include "conversation_transfer.h"
#include "application/agent/agent_controller.h"
#include "infrastructure/storage/conversation_resource_repository.h"
#include "presentation/chat/message_list_model.h"
#include "presentation/chat/session_list_model.h"
#include <QObject>
#include "application/services/local_service_process.h"
#include "application/services/content_block_store.h"
#include "application/services/internal_content_task.h"
#include <QTimer>
#include "application/services/media_content_task.h"
#include "presentation/blocks/block_view_registry.h"
#include <QtQml/qqmlregistration.h>

namespace exagent {

class ChatController final : public QObject {
    Q_OBJECT
    QML_NAMED_ELEMENT(ChatController)
    QML_UNCREATABLE("聊天控制器由应用注入")
    Q_PROPERTY(exagent::MessageListModel *messages READ messages CONSTANT)
    Q_PROPERTY(exagent::SessionListModel *sessions READ sessions CONSTANT)
    Q_PROPERTY(exagent::AgentController *agent READ agent CONSTANT)
    Q_PROPERTY(QObject *plugins READ plugins NOTIFY pluginsChanged)
    Q_PROPERTY(QObject *bots READ bots NOTIFY botsChanged)
    Q_PROPERTY(QObject *teamRuntime READ teamRuntime NOTIFY teamRuntimeChanged)
    Q_PROPERTY(QObject *lanNodes READ lanNodes NOTIFY lanNodesChanged)
    Q_PROPERTY(QObject *ssh READ ssh NOTIFY sshChanged)
    Q_PROPERTY(QObject *networkWorkers READ networkWorkers NOTIFY networkWorkersChanged)
    Q_PROPERTY(QObject *mobile READ mobile NOTIFY mobileChanged)
    Q_PROPERTY(QObject *projectGroups READ projectGroups NOTIFY projectGroupsChanged)
    Q_PROPERTY(QString repositoryPath READ repositoryPath NOTIFY workspaceChanged)
    Q_PROPERTY(exagent::ConversationTransfer *transfer READ transfer CONSTANT)
    Q_PROPERTY(exagent::ProjectNavigator *projects READ projects CONSTANT)
    Q_PROPERTY(QString projectName READ projectName NOTIFY workspaceChanged)
    Q_PROPERTY(QString currentProjectId READ currentProjectId NOTIFY workspaceChanged)
    Q_PROPERTY(QString currentWorkspaceId READ currentWorkspaceId NOTIFY workspaceChanged)
    Q_PROPERTY(QVariantList reviewNotes READ reviewNotes NOTIFY reviewNotesChanged)
    Q_PROPERTY(QString workspacePath READ workspacePath NOTIFY workspaceChanged)
    Q_PROPERTY(QString currentResourceId READ currentResourceId NOTIFY sessionChanged)
    Q_PROPERTY(QString currentSessionId READ currentSessionId NOTIFY sessionChanged)
    Q_PROPERTY(QString sessionTitle READ sessionTitle NOTIFY sessionChanged)
    Q_PROPERTY(QVariantMap designSelection READ designSelection NOTIFY designSelectionChanged)
    Q_PROPERTY(bool designCaptureBusy READ designCaptureBusy NOTIFY designSelectionChanged)
    Q_PROPERTY(QString draft READ draft WRITE setDraft NOTIFY draftChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY errorChanged)
    Q_PROPERTY(bool previewMode READ previewMode NOTIFY sessionChanged)
    Q_PROPERTY(QString storagePath READ storagePath CONSTANT)
    Q_PROPERTY(QVariantList resourceConversations READ resourceConversations NOTIFY resourcesChanged)
    Q_PROPERTY(QVariantList navigationEntries READ navigationEntries NOTIFY resourcesChanged)
    Q_PROPERTY(QVariantMap navigationInfo READ navigationInfo NOTIFY resourcesChanged)
    Q_PROPERTY(QString resourcePath READ resourcePath CONSTANT)
    Q_PROPERTY(QVariantMap changeSummary READ changeSummary NOTIFY sessionChanged)
    Q_PROPERTY(int serviceState READ serviceState NOTIFY serviceStateChanged)
    Q_PROPERTY(int backgroundTaskState READ backgroundTaskState NOTIFY backgroundTaskChanged)
    Q_PROPERTY(QString backgroundTaskId READ backgroundTaskId NOTIFY backgroundTaskChanged)
    Q_PROPERTY(int internalTaskState READ internalTaskState NOTIFY backgroundTaskChanged)
    Q_PROPERTY(exagent::BlockViewRegistry *blockViews READ blockViews CONSTANT)
    Q_PROPERTY(int activityStatus READ activityStatus NOTIFY sessionChanged)
public:
    explicit ChatController(QObject *parent = nullptr);
    QString createTeamConversation(const QString &project, const QString &workspace, const QString &title, QString *error, const QVariantMap &initialExtensions = {});
    QString triggerConversation(const QString &identity) const;
    bool triggerSessionMatches(const QString &session, const QString &identity, const QString &trigger, const QString &binding, const QString &project, const QString &workspace) const;
    bool publishTriggerMessage(const QString &session,const QString &event,const QString &text,int role,QString *error);
    QString participationDraftRequest(const QString &session) const;
    bool setParticipationDraft(const QString &session, const QString &request, bool tagged, bool initialize, QString *error);
    QString participationConversation(const QString &request) const;
    bool participationSessionMatches(const QString &session,const QString &request,const QString &binding,const QString &project,const QString &workspace) const;
    QJsonArray participationReplies(const QString &session,const QString &request) const;
    QString employeeConversation(const QString &binding) const;
    QString configurationConversation(int kind, const QString &owner, const QString &binding) const;
    QVariantMap employeeConversationOwners() const;
    bool promoteRequirementConversation(const QString &session, const QString &requirement, const QString &name, QString *error);
    ~ChatController() override;
    BlockViewRegistry *blockViews() { return &m_blockViews; }
    MessageListModel *messages();
    SessionListModel *sessions();
    AgentController *agent() { return &m_agent; }
    QObject *plugins() const { return m_plugins.data(); }
    void setPlugins(QObject *value);
    QObject *bots() const { return m_bots.data(); }
    QObject *lanNodes() const { return m_lanNodes.data(); }
    void setLanNodes(QObject *value) { m_lanNodes=value;emit lanNodesChanged(); }
    QObject *teamRuntime() const { return m_teamRuntime.data(); }
    void setTeamRuntime(QObject *value);
    void setBots(QObject *value);
    Q_INVOKABLE QVariantMap browserContext() const;
    Q_INVOKABLE bool prepareBrowserDraft(const QVariantMap &context, const QString &text);
    Q_INVOKABLE QVariantMap browserDraftReply(const QVariantMap &context, const QString &text) const;
    Q_INVOKABLE bool currentProposalTurn(const QString &session, const QString &message) const;
    const ChatMessage *conversationMessage(const QString &session, const QString &message, QString *error) const;
    QString publishSharedAttachment(const QString &session, const QString &message, const QVariantMap &attachment, QString *error);
    QString conversationDirectory(const QString &session) const;
    bool projectInUse(const QString &project) const;
    QJsonObject conversationRunSnapshot(const QString &session, const QString &run, const QString &after, QString *error, bool anchorOnly = false) const;
    QJsonObject conversationSnapshot(const QString &session, const QString &before, QString *error) const;
    QJsonObject conversationInfo(const QString &session, QString *error) const;
    QJsonArray conversationRows(const QString &session, const QSet<QString> &messages, QString *error) const;
    QObject *ssh() const { return m_ssh.data(); }
    void setSsh(QObject *value);
    QObject *networkWorkers() const { return m_networkWorkers.data(); }
    void setNetworkWorkers(QObject *value);
    QObject *projectGroups() const { return m_projectGroups.data(); }
    void setProjectGroups(QObject *value);
    QString repositoryPath() const;
    QObject *mobile() const { return m_mobile.data(); }
    void setMobile(QObject *value);
    ConversationTransfer *transfer() { return &m_transfer; }
    ProjectNavigator *projects() { return &m_projects; }
    QString projectName() const;
    QString currentProjectId() const { return m_preview ? QString{} : m_current >= 0 ? m_sessions[m_current].projectId : m_projects.catalog.selectedProject; }
    QString currentWorkspaceId() const { return m_preview ? QString{} : m_current >= 0 ? m_sessions[m_current].workspaceId : m_projects.catalog.selectedWorkspace; }
    QString workspacePath() const;
    QVariantList reviewNotes() const;
    Q_INVOKABLE QVariantMap reviewOrigin(const QVariantMap &anchor) const;
    Q_INVOKABLE bool saveReviewNote(const QString &sessionId, QVariantMap anchor, const QString &comment);
    Q_INVOKABLE bool sendReviewNote(const QString &id);
    QString currentResourceId() const { return m_projects.catalog.selectedResource; }
    QString currentSessionId() const;
    Q_INVOKABLE bool importTerminalConversation(const QVariantMap &source);
    Q_INVOKABLE void newGroupSession(const QString &project, const QString &workspace);
    Q_INVOKABLE bool linkWorkspaceTask(const QString &project, const QString &workspace, const QString &url);
    Q_INVOKABLE void openProject(const QString &project, const QString &workspace = {});
    Q_INVOKABLE void openGroup(const QString &project, const QString &workspace);
    Q_INVOKABLE bool moveToGroup(const QString &project, const QString &workspace);
    QString sessionTitle() const;
    QString draft() const;
    QString errorMessage() const;
    QString storagePath() const;
    bool saveNow(QString *error);
    bool previewMode() const;
    QVariantList resourceConversations() const;
    QVariantList navigationEntries() const;
    QVariantMap navigationInfo() const;
    QString resourcePath() const;
    QVariantMap changeSummary() const { return m_preview ? m_changeSummary : m_current < 0 ? QVariantMap{} : m_sessions[m_current].history.value("changeSummary").toMap(); }
    int activityStatus() const { return m_preview ? m_activityStatus : m_current < 0 ? 0 : m_sessions[m_current].history.value("activityStatus").toInt(); }
    QVariantMap designSelection() const;
    bool designCaptureBusy() const;
    Q_INVOKABLE void clearDesignSelection();
    Q_INVOKABLE void captureDesignElement(const QString &session, const QVariantMap &details, const QImage &surface);
    void setDraft(const QString &text);
    Q_INVOKABLE void newSession();
    Q_INVOKABLE QVariantMap relayContext() const;
    Q_INVOKABLE QVariantMap relayModel(const QVariantMap &request, bool confirm);
    Q_INVOKABLE bool returnFromRelay(const QString &session);
    Q_INVOKABLE void selectSession(const QString &id);
    Q_INVOKABLE bool sendMessage();
    Q_INVOKABLE bool sendImageMessage(const QString &session, const QVariantList &images);
    Q_INVOKABLE void showPreview();
    Q_INVOKABLE void showLongPreview();
    Q_INVOKABLE void showLargeChatPreview();
    Q_INVOKABLE void showConversationPreview();
    Q_INVOKABLE void loadResourceConversation(const QString &id);
    Q_INVOKABLE void copyText(const QString &text);
    Q_INVOKABLE void clearError();
    Q_INVOKABLE void setDarkTheme(bool dark);
    void flush();
    int serviceState() const { return int(m_service.state()); }
    int backgroundTaskState() const;
    QString backgroundTaskId() const { return m_preview ? QString{} : m_backgroundTasks.value(currentSessionId()); }
    Q_INVOKABLE void runBackgroundTask();
    Q_INVOKABLE void cancelBackgroundTask();
    int internalTaskState() const;
    Q_INVOKABLE void analyzeLoadedConversation();
    Q_INVOKABLE void cancelInternalTask();
    Q_INVOKABLE void requestBlockExport(const QVariantMap &block) { emit blockExportRequested(block); }
    Q_INVOKABLE void exportBlock(const QVariantMap &block, const QUrl &target);
    Q_INVOKABLE void attachImage(const QUrl &file);
    Q_INVOKABLE void openImageSequence(const QUrl &folder);
    Q_INVOKABLE void saveMedia(const QVariantMap &block, const QString &resourceId, const QUrl &attachment, const QUrl &target);
    Q_INVOKABLE QUrl mediaSource(const QVariantMap &block, const QString &resourceId) const;
signals:
    void conversationRowChanged(QString session, QString message);
    void conversationProjectionReset(QString session);
    void mediaSaved(QString path);
    void blockExportRequested(QVariantMap block);
    void blockExported(QString path);
    void serviceStateChanged();
    void backgroundTaskChanged();
    void sessionChanged();
    void pluginsChanged();
    void botsChanged();
    void teamRuntimeChanged();
    void lanNodesChanged();
    void sshChanged();
    void networkWorkersChanged();
    void mobileChanged();
    void projectGroupsChanged();
    void workspaceChanged();
    void draftChanged();
    void designSelectionChanged();
    void reviewNotesChanged();
    void reviewEvidenceChanged();
    void errorChanged();
    void resourcesChanged();

private:
    bool sendDraft(const QVariantList &images);
    void drainServiceBlocks();
    void applyServiceBlock(const QString &id);
    void dispatchBackgroundTasks();
    void persistCurrent();
    void refreshSessions();
    void setError(const QString &message);
    QString createId() const;
    bool m_projectingRows = false;
    MessageListModel m_messages;
    SessionListModel m_sessionModel;
    ProjectNavigator m_projects;
    ProjectRepository m_repository;
    ConversationResourceRepository m_resources;
    QList<ChatSession> m_sessions;
    QPointer<QObject> m_plugins;
    QPointer<QObject> m_bots;
    QPointer<QObject> m_teamRuntime;
    QPointer<QObject> m_lanNodes;
    QPointer<QObject> m_ssh;
    QPointer<QObject> m_networkWorkers;
    QPointer<QObject> m_mobile;
    QPointer<QObject> m_projectGroups;
    AgentController m_agent{m_sessions, m_projects.catalog, m_repository};
    ConversationTransfer m_transfer{m_sessions, m_projects.catalog, m_repository};
    int m_current = -1;
    bool m_preview = false;
    bool m_storageWritable = true;
    QString m_error;
    QString m_previewDraft;
    QString m_previewTitle;
    QVariantMap m_changeSummary;
    int m_activityStatus = 0;
    QTimer m_saveTimer;
    QTimer m_blockUpdateTimer;
    QList<QString> m_dirtyBlocks;
    LocalServiceProcess m_service;
    ContentBlockStore m_blocks;
    BlockViewRegistry m_blockViews;
    ExternalBlockAdapter m_externalBlocks;
    InternalContentTask m_internalTask;
    MediaCatalog m_mediaCatalog;
    MediaContentTask m_mediaTask;
    QThreadPool m_exporter;
    int m_exportPending = 0;
    QHash<QString, QString> m_designCaptures;
    QHash<QString, QString> m_internalTasks;
    QHash<QString, QString> m_backgroundTasks;
    QList<QJsonObject> m_waitingTasks;
    QHash<QString, QString> m_taskRequests;
};

} // namespace exagent
