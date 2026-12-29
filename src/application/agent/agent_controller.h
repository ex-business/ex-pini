#pragma once
#include <QSet>
#include <QElapsedTimer>
#include "application/services/local_service_process.h"
#include "infrastructure/storage/project_repository.h"
#include "agent/codex/model_catalog.h"
#include <QtQml/qqmlregistration.h>
#include <QUrl>
#include "plugins/account_profiles/account_profiles.h"

namespace exagent {
class AgentController final : public QObject {
    Q_OBJECT
    QML_NAMED_ELEMENT(AgentController)
    QML_UNCREATABLE("由宿主注入")
    Q_PROPERTY(int account READ account NOTIFY changed)
    Q_PROPERTY(QString model READ model NOTIFY changed)
    Q_PROPERTY(bool fullAccess READ fullAccess NOTIFY changed)
    Q_PROPERTY(bool workspaceWrite READ workspaceWrite NOTIFY changed)
    Q_PROPERTY(bool stopping READ stopping NOTIFY changed)
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    Q_PROPERTY(QVariantMap approval READ approval NOTIFY changed)
    Q_PROPERTY(int pendingApprovalCount READ pendingApprovalCount NOTIFY changed)
    Q_PROPERTY(QStringList models READ models NOTIFY changed)
    Q_PROPERTY(QString contextLabel READ contextLabel NOTIFY changed)
    Q_PROPERTY(bool authenticating READ authenticating NOTIFY changed)
public:
    Q_PROPERTY(QObject *accounts READ accountProfiles CONSTANT)
    QObject *accountProfiles(){return &m_profiles;}
    Q_PROPERTY(QString selectedProfile READ selectedProfile NOTIFY changed)
    QString selectedProfile()const{return accounts::reference(config());}
    Q_PROPERTY(QString runningProfile READ runningProfile NOTIFY changed)
    QString runningProfile()const{return m_active.value(m_selected).snapshot.value("profileId").toString();}
    Q_PROPERTY(bool autoAccountSwitch READ autoAccountSwitch NOTIFY changed)
    bool autoAccountSwitch()const{return config().value("autoAccountSwitch").toInt()==1;}
    Q_INVOKABLE bool useProfile(const QString &id,const QString &model,bool automatic);
    Q_INVOKABLE void loginProfile(const QString &id);
    AgentController(QList<ChatSession> &sessions, ProjectCatalog &catalog, ProjectRepository &repository);
    ~AgentController() override;
    void select(const QString &session, bool writable);
    void restore();
    Q_PROPERTY(QVariantList followUps READ followUps NOTIFY mailChanged)
    Q_PROPERTY(QVariantMap guidance READ guidance NOTIFY mailChanged)
    Q_PROPERTY(bool canQueue READ canQueue NOTIFY changed)
    bool canQueue() const;
    Q_INVOKABLE bool editPending(const QString &session, const QString &id);
    Q_PROPERTY(bool canGuide READ canGuide NOTIFY mailChanged)
    QVariantList followUps() const;
    QVariantMap guidance() const;
    bool canGuide() const;
    Q_INVOKABLE bool appendInstruction(const QString &session, const QString &text, bool guide);
    Q_INVOKABLE bool queueImageInstruction(const QString &session, const QString &text, const QVariantList &images);
    Q_INVOKABLE bool changeInstruction(const QString &session, const QString &id, const QString &text, bool withdraw);
    Q_INVOKABLE bool resumeInstructions(const QString &session);
    Q_PROPERTY(QVariantList correspondents READ correspondents NOTIFY mailChanged)
    Q_PROPERTY(QVariantList correspondence READ correspondence NOTIFY mailChanged)
    QVariantList correspondents() const;
    QVariantList correspondence() const;
    Q_INVOKABLE bool sendMail(const QString &target, const QString &text);
    void indexWorkspaceActivity();
    Q_PROPERTY(bool nativeAvailable READ nativeAvailable NOTIFY changed)
    Q_PROPERTY(QVariantMap nativeSettings READ nativeSettings NOTIFY changed)
    bool nativeAvailable() const;
    QVariantMap nativeSettings() const;
    Q_INVOKABLE bool configureNative(const QString &program,const QString &model,bool write,bool full);
    Q_PROPERTY(QString terminalAgent READ terminalAgent NOTIFY changed)
    QString terminalAgent() const;
    Q_PROPERTY(bool terminalSyncing READ terminalSyncing NOTIFY changed)
    bool terminalSyncing() const {return m_syncing.contains(m_selected);}
    Q_INVOKABLE void syncTerminalConversation(const QVariantMap &binding);
    Q_INVOKABLE QVariantMap terminalBinding(const QString& workspace) const;
    QStringList models() const { return m_models; }
    QString contextLabel() const;
    Q_INVOKABLE void listModels(int account);
    Q_INVOKABLE QVariantMap previewHistory(int first, int last) const;
    Q_INVOKABLE void includeHistory(int first, int last);
    int account() const;
    QString model() const;
    bool fullAccess() const { return config().value("fullAccess").toBool(); }
    bool workspaceWrite() const;
    bool busy() const;
    bool automationBusy() const;
    QJsonObject automationRunAction(const QString &session,const QString &run,const QString &action,const QString &token,bool allow,QString *error);
    // 只公开当前运行的等待时长，避免把上一轮审批计入新任务。
    bool awaitingApproval(const QString &session, const QString &run) const {
        const auto it = m_active.constFind(session);
        return it != m_active.cend() && it->id == run && !it->approvals.isEmpty();
    }
    qint64 approvalWaitMs(const QString &session, const QString &run) const {
        const auto it = m_active.constFind(session);
        return it != m_active.cend() && it->id == run ? it->waitMs() : 0;
    }
    // 与 Engine::command 的 8 路硬上限一致。普通会话和对账也占用共享的本机执行器。
    quint64 teamDispatchConnection(quint64 pending = 0) { return m_worker.teamDispatchConnection(pending); }
    bool teamWorkerAvailable() const { return m_active.size() < 8; }
    bool activeSession(const QString &id) const { return m_active.contains(id); }
    QVariantMap executionInfo(const QString &session, const QString &run) const;
    std::function<bool(const ChatSession &)> workspaceAvailable;
    // 仅桌面配置对话的直接输入允许插件提供本回合的工作区，后台和批注不继承。
    std::function<bool(const QString &, QString &, bool &, QString *)> planningDirectory;
    QString activeDirectory(const QString &id) const {
        const auto run = m_active.constFind(id);
        return run == m_active.cend() ? QString{} : run->snapshot.value("cwd").toString();
    }
    std::function<bool()> accountStorageWritable;
    bool stopping() const {
        const auto run = m_active.constFind(m_selected);
        return run != m_active.cend() && run->stopping;
    }
    QVariantMap approval() const;
    int pendingApprovalCount() const;
    Q_INVOKABLE QVariantList workspaceActivity(bool waitingOnly) const;
    Q_INVOKABLE bool requestPending(const QString &session, const QString &run, const QString &token) const;
    bool authenticating() const { return m_login.state() != QProcess::NotRunning; }
    bool submit(const QString &text, const QString &cwd, const QVariantMap &reviewNote = {});
    bool submitImages(const QString &session, const QString &text, const QString &cwd, const QVariantList &images);
    QString submitWorker(const QString &session, const QString &text);
    // 2 仅标识本机绑定确认后的只读续接，仍沿用后台输入的权限。
    enum class InputOrigin { Background = 0, InteractiveControl = 1, IntakeContinuation = 2 };
    QString submitIndependent(const QString &session, const QString &text, InputOrigin origin = InputOrigin::Background);
    QJsonObject remoteAgentAccess(const QString &session,int action,const QJsonObject &params,QString *error);
    QString botExecutionKind(const QString &session) const;
    QVariantMap networkSessionIdentity(const QString &session) const;
    QVariantMap teamSessionSettings(const QString &session) const;
    bool configureTeamConversation(const QString &session, const QString &adapter, const QString &model,
                                   const QString &profile, bool write, bool tools, QString *error);
    QString submitTeamDispatch(const QString &session, const QString &text, const QString &dispatch, const QString &tree = {}, int effort = 0, bool planning = false,
                               const QJsonObject &reuse = {});
    QHash<QString, QVariantMap> teamRunMetrics(const QString &session, const QSet<QString> &runs) const;
    QString teamDispatchRun(const QString &session, const QString &dispatch, bool *conflict = nullptr) const;
    QVariantMap networkWorkerDescriptor(const QString &session) const;
    QVariantMap networkWorkerReport(const QString &session,const QString &run, int *lastAssistantStart = nullptr) const;
    bool publishNetworkResult(const QString &session,const QString &dispatch,const QString &label,const QString &text,int state);
    enum InputChannel { ChatInput = 1, TerminalInput = 2, MailInput = 3 };
    using InputMetadata = std::function<QVariantMap(const ChatSession &)>;
    using InputPolicy = std::function<bool(const ChatSession &, int, QString &, QString *)>;
    struct HistoryScope {
        enum Level { Ordinary = 0, Restricted = 1, Exposed = 2 };
        Level current = Ordinary;
        bool isolate(const ChatSession &session) const;
        void record(ChatSession &session) const;
    };
    using ScopedPolicy = std::function<bool(const ChatSession &, int, QString &, QString *, bool &)>;
    void registerScopedPolicy(const QString &plugin, QObject *owner, ScopedPolicy policy);
    bool canTransferInput(const QString &session) const;
    void reconsiderSessionInput(const QString &session);
    void registerInputPolicy(const QString &plugin, QObject *owner, InputPolicy policy, bool global = false, InputMetadata metadata = {});
    QVariantMap inputMessageMetadata(const ChatSession &session) const;
    bool applyInputPolicies(const ChatSession &session, int channel, QString &text, QString *error, HistoryScope *scope = nullptr) const;
    QVariantMap sessionExtension(const QString &session, const QString &plugin) const;
    bool setSessionExtension(const QString &session, const QString &plugin, const QVariantMap &value, QString *error);
    Q_PROPERTY(QVariantList supervisedTasks READ supervisedTasks NOTIFY supervisionChanged)
    QVariantList supervisedTasks() const;
    Q_PROPERTY(QString workerHost READ workerHost CONSTANT)
    QString workerHost() const;
    Q_INVOKABLE bool exportSupervisedTask(const QString &task, const QString &host, const QUrl &directory);
    Q_INVOKABLE bool importSupervisedExchange(const QUrl &file, const QString &worker);

    Q_INVOKABLE bool createSupervisedTask(const QString &target, const QString &text, bool decisionRequired);
    Q_INVOKABLE bool dispatchSupervisedTask(const QString &task);
    Q_INVOKABLE bool resolveSupervisedTask(const QString &task, bool allow);


    Q_INVOKABLE void configure(int account, const QString &model, bool write, bool fullAccess = false);
    Q_PROPERTY(QString credentialFile READ credentialFile NOTIFY changed)
    QString credentialFile() const { return config().value("credentialFile").toString(); }
    Q_PROPERTY(int apiTerminalPolicy READ apiTerminalPolicy NOTIFY changed)
    int apiTerminalPolicy() const { return config().value("terminalPolicy",0).toInt(); }
    Q_INVOKABLE bool configureApi(const QString &model, const QString &file, bool write, int terminalPolicy = 0);
    Q_INVOKABLE void login(QString key);
    Q_INVOKABLE void logout();
    Q_INVOKABLE void stop();
    Q_INVOKABLE void reconcile();
    bool reconcileTeamTurn(const QString &session, const QString &run, const QString &dispatch);
    Q_INVOKABLE void decide(const QString &token, bool allow);
signals:
    void teamHealthConfirmed();
    void approvalArrived(QString session, QString run, QString token, QString title);
    void runEnded(QString session, QString run, int state, QString title);
    void changed();
    void mailChanged();
    void supervisionChanged();
    void failure(QString reason);
    void accountUpdated(bool loggedIn);
    void rowChanged(QString session, exagent::ChatMessage message);
    void terminalHistoryChanged(QString session);
    void saved();
    void historyAppended();

private:
    QHash<QString,QString> m_teamDispatches;
    QHash<QString,int> m_teamEfforts;
    QHash<QString,QJsonObject> m_teamReuse;
    QSet<QString> m_teamPlanning;
    bool submitTo(const QString &session, const QString &text, const QString &cwd,
        const QVariantMap &reviewNote, bool worker, const QString &queuedId = {}, InputOrigin origin = InputOrigin::Background,
        const QVariantList &images = {});
    bool appendInstructionImpl(const QString &session, const QString &text, bool guide, const QVariantList &images);
    static bool supportsImages(const QJsonObject &spec);
    QHash<QString, QString> m_editingInstructions;
    QVariantMap instructionScope(const ChatSession &s, bool withImages) const;
    bool deliverNext(const QString &session, const QString &completedRun);
    bool consumeNext(ChatSession &s, const QString &id, const QString &run);
    ChatSession *find(const QString &id) const;
    QVariantMap config() const;
    QSet<QString> m_syncing, m_pendingTerminalSync;
    bool submitNative(const QString &session,const QString &text,const QVariantMap &review,bool worker,InputOrigin origin);
    bool save();
    void changeCredential(QString key, bool signIn);
    void dispatch();
    bool enqueueMail(const QString &source, const QString &target, const QString &text, const QString &id);
    void deliverMail(const QString &session);
    void settleMail(const QString &session, const QString &run, const QString &id, int state);
    void recoverMail(ChatSession &session);
    void finishSupervised(const QString &worker, const QString &run, int state);
    void deliverSupervisedResults();
    void updateProfileBinding(ChatSession &session,const QString &id,const QVariantMap &binding);
    QString m_loginProfile;
    QTimer m_supervisionPump;
    QHash<QString, QString> m_mailRequests;
    bool consume(const QString &method, const QJsonObject &frame, QString *error);
    void end(const QString &session, int state, const QString &detail);
    void put(ChatSession &session, ChatMessage msg);
    struct Active {
        QString id;
        QJsonObject queued;
        QVariantList approvals;
        bool stopping = false;
        QString turn, mail;
        bool reconciliation = false;
        QJsonObject snapshot;
        QJsonObject usage = {};
        // 同一轮可能并发请求多次授权，从首个请求计到最后一个关闭，重叠部分只扣一次。
        QElapsedTimer approvalClock{};
        qint64 approvedWait = 0;
        qint64 waitMs() const {
            return approvedWait + (approvalClock.isValid() ? approvalClock.elapsed() : 0);
        }
        void finishApprovalWait() {
            if (!approvals.isEmpty() || !approvalClock.isValid()) return;
            approvedWait += approvalClock.elapsed();
            approvalClock.invalidate();
        }
        void removeApproval() {
            approvals.removeFirst();
            finishApprovalWait();
        }
        void clearApprovals() {
            approvals.clear();
            finishApprovalWait();
        }
    };
    struct Policy { QPointer<QObject> owner; InputPolicy apply; bool global = false; InputMetadata metadata; ScopedPolicy scoped; };
    QHash<QString, Policy> m_inputPolicies;
    QList<ChatSession> &m_sessions;
    ProjectCatalog &m_catalog;
    ProjectRepository &m_repository;
    accounts::Profiles m_profiles;
    QString m_selected;
    QString m_workerHost;
    bool m_writable = false;
    QHash<QString, Active> m_active;
    QHash<QString, qsizetype> m_latestMarker;
    QHash<QString, QString> m_starts;
    LocalServiceProcess m_worker;
    QHash<QString, QVariantMap> m_contexts;
    QPointer<codex::ModelCatalog> m_catalogQuery;
    QStringList m_models;
    QProcess m_login;
    QByteArray m_key;
};
}
