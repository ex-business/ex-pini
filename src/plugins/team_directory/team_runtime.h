#include <QUrl>
#pragma once
#include "plugins/team_directory/directory/assignment_resolver.h"
#include "plugins/workbench_control/control_host.h"
#include "plugins/team_directory/execution/runtime_repository.h"
#include "plugins/team_directory/orchestration/requirements/project_version.h"
#include "team_directory.h"
#include <QHash>
#include <QFutureWatcher>
#include <QSet>
#include <QLockFile>
#include <QTimer>
namespace exagent::teams {
namespace orchestration { class TriggerRouter; }
enum class TeamTaskState : int {
    Decision = 0,
    Queued = 1,
    Starting = 2,
    Running = 3,
    Complete = 4,
    Failed = 5,
    Cancelled = 6,
    Uncertain = 7,
    Blocked = 8
};
// 主会话归属使用数字契约，员工主会话保持现有独立协议。
enum class ConfigurationConversationKind : int { Team = 1, Workflow = 2, Requirement = 3, RequirementDraft = 4 };
class TeamRuntime final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QObject *triggers READ triggers CONSTANT)
    Q_PROPERTY(QVariantMap data READ data NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(QString versionError READ versionError NOTIFY changed)
    Q_PROPERTY(bool writable READ writable NOTIFY changed)
  public:
    explicit TeamRuntime(control::Host &host);
    QObject *triggers() const { return m_triggers; }
    QVariantMap data() const;
    QJsonObject publicSnapshot() const;
    QString error() const {
        return m_error;
    }
    bool writable() const {
        return m_owner.isLocked() && m_host.chat.projects()->writable();
    }
    QString versionError() const { return m_versionError; }
    Q_INVOKABLE QVariantMap skillCenter(const QVariantMap &request);
    Q_INVOKABLE QVariantList graphParticipationContexts(const QString &run,const QString &token);
    Q_INVOKABLE QVariantMap openGraphParticipation(const QString &run,const QString &token,const QString &binding);
    Q_INVOKABLE QVariantList pendingParticipationNotices();
    Q_INVOKABLE bool acknowledgeParticipationNotice(const QString &id,int level);
    Q_INVOKABLE QVariantMap openParticipationNotice(const QString &id);
    Q_INVOKABLE bool configureParticipationTiming(const QString &id,int remindSeconds,int escalateSeconds);
    Q_INVOKABLE QString createInformationRequest(const QVariantMap &record);
    Q_INVOKABLE QVariantList taskParticipationRequests(const QString &task);
    Q_INVOKABLE bool prepareParticipationChoice(const QString &session, const QString &request, int option);
    Q_INVOKABLE QVariantMap humanParticipation(const QString &task);
    Q_INVOKABLE QVariantMap openHumanParticipation(const QString &task);
    Q_INVOKABLE bool confirmParticipation(const QString &session, const QString &request, const QString &source,
                                           int revision, const QString &message, int decision);
    Q_INVOKABLE QVariantMap participationContext(const QString &session);
    Q_INVOKABLE QVariantMap participationTag(const QString &session) const;
    Q_INVOKABLE bool clearParticipationTag(const QString &session);
    Q_INVOKABLE bool resumeParticipationTag(const QString &session, const QString &id);
    Q_INVOKABLE QString saveProjectVersion(const QVariantMap &record);
    Q_INVOKABLE bool annotateProjectDocument(const QVariantMap &record);
    Q_INVOKABLE QString newRequirementNoteRequestId() const;
    Q_INVOKABLE QVariantMap requirementDocumentNotes(const QString &requirement, int revision) const;
    Q_INVOKABLE bool annotateRequirementDocument(const QVariantMap &record);
    Q_INVOKABLE QVariantList projectVersionBoard(const QString &project) const;
    Q_INVOKABLE QVariantMap previewManagerRules(const QString &input) const;
    Q_INVOKABLE QVariantMap managerProfile(const QString &team, const QString &member, const QVariantMap &changes);
    Q_INVOKABLE QVariantList employeeOverview(const QString &project = {},const QString &team = {});
    Q_INVOKABLE QVariantMap employeeTasks(const QString &member,const QString &project = {},const QString &before = {});
    Q_INVOKABLE bool annotateEmployeeDocument(const QString &member, const QVariantMap &record);
    Q_INVOKABLE QVariantMap employeeThreadAccess(const QString &session, const QString &artifact);
    Q_INVOKABLE QVariantMap taskMessageIndex();
    Q_INVOKABLE bool canQuoteDocument(const QString &target, const QString &version);
    Q_INVOKABLE QVariantList acceptanceReportVersions(const QString &request);
    Q_INVOKABLE QVariantList acceptanceFiles(const QString &request);
    Q_INVOKABLE QVariantMap verifiedAcceptanceFile(const QString &request, const QVariantMap &entry);
    Q_INVOKABLE bool taskMessageAccessCurrent(int directoryRevision);
    Q_INVOKABLE QVariantMap verifiedDeliveryFile(const QString &batch, const QString &task,
                                               const QString &version, const QString &digest,
                                               const QString &file, const QString &sha256);
    Q_INVOKABLE QVariantMap verifiedTaskFile(const QString &message, const QString &version,
                                            const QString &digest, const QString &file, const QString &sha256);
    Q_INVOKABLE QStringList readableReportTasks(const QString &project, const QString &runId,
                                                const QVariantMap &membersByTask);
    Q_INVOKABLE QVariantList employeeDocumentVersions(const QString &member, const QString &task);
    Q_INVOKABLE QVariantMap employeeTaskDetails(const QString &member,const QString &task,const QString &after = {});
    Q_INVOKABLE QVariantList employeeConversationContexts(const QString &member, const QString &project = {});
    Q_INVOKABLE QVariantMap openEmployeeConversation(const QString &member, const QString &binding);
    Q_INVOKABLE QVariantMap employeeNotificationContexts() const;
    Q_INVOKABLE QVariantMap employeeInboxContexts(const QVariantList &notices);
    Q_INVOKABLE QVariantMap planningAccess(const QString &session);
    Q_INVOKABLE QVariantMap bindPlanningFolder(const QString &session, const QUrl &folder);
    Q_INVOKABLE QVariantMap selectPlanningAccess(const QString &session, int mode, const QString &workspace, const QString &path);
    Q_INVOKABLE QVariantList configurationConversationContexts(int kind, const QString &owner, const QString &project = {});
    Q_INVOKABLE QVariantMap openConfigurationConversation(int kind, const QString &owner, const QString &binding);
    Q_INVOKABLE QVariantMap previewConfigurationProposal(const QString &session, const QString &message);
    Q_INVOKABLE QVariantMap applyConfigurationProposal(const QString &token);
    Q_INVOKABLE QVariantMap applyReviewedProposal(const QString &token, const QVariantMap &review);
    Q_INVOKABLE QString configurationRequirement(const QString &session) const;
    Q_INVOKABLE QStringList validateWorkflowGraph(const QVariantMap &graph) const;
    Q_INVOKABLE QVariantMap workflowGraphTaskDetails(const QString &run, const QString &task);
    // 只读查看当前项目的宿主实拍，不接受文件名或外部 URL。
    Q_INVOKABLE QVariantMap browserPlanImages(const QString &task, const QString &message,
                                              const QString &source, int group, int step);
    QJsonObject experienceCommand(const QJsonObject &request, QString *error);
    Q_INVOKABLE QVariantMap workflowGraphRunDetails(const QString &id) const;
    bool configureHandoff(const QString &run, const QString &project, const QString &workspace,
                          bool enabled, QString *error);
    Q_INVOKABLE QVariantList workflowGraphRuns(const QString &project) const;
    QVariantMap previewProjectBinding(const QString &project, int revision, const QJsonObject &config);
    Q_INVOKABLE QString deliveryPreflight(const QString &project,const QString &requirement);
    Q_INVOKABLE QVariantMap previewAutonomousProject(const QString &project,const QString &input);
    Q_INVOKABLE QVariantMap confirmAutonomousProject(const QString &token);
    Q_INVOKABLE QVariantMap projectRouting(const QString &project);
    Q_INVOKABLE QString shareWorkflow(const QString &project,int version,const QString &name,int revision,const QVariantMap &roles);
    Q_INVOKABLE QString bindProjectRoutes(const QString &project,int revision,const QVariantMap &config);
    Q_INVOKABLE QVariantMap requirementRoute(const QString &project,const QString &requirement,int intent);
    QJsonArray collaborationInbox(const QString &runId,const QString &member,QString *error);
    QString resolveCollaboration(const QJsonObject &request);
    QString reviseLocalWeb(const QJsonObject &request);
    QJsonObject startLocalWeb(const QJsonObject &request, QString *error);
    Q_INVOKABLE QString runRequirementRoute(const QString &project,const QString &requirement,int intent,const QString &stamp);
    Q_INVOKABLE QString runLocalWebRoute(const QString &project,const QString &requirement,int intent,const QString &stamp);
    bool pendingDeliveryInput(const QString &request) const;
    bool recheckDelivery(const QString &id, const QString &task, const QString &path, bool reconcileOnly = false,
                         const QVariantMap &review = {});
    Q_INVOKABLE QVariantMap previewEvidenceRecheck(const QVariantMap &request);
    Q_INVOKABLE bool submitEvidenceRecheck(const QVariantMap &request);
    Q_INVOKABLE QString startEvidenceGraph(const QString &project, int version, const QString &goal, const QString &run, const QString &task, bool focused = false);
    Q_INVOKABLE QString startWorkflowGraph(const QString &project, int version, const QString &goal);
    Q_INVOKABLE QVariantMap graphRecovery(const QString &id, const QString &task = {});
    Q_INVOKABLE bool resolveGraphRecovery(const QString &id, int decision, const QString &stamp, const QString &task = {});
    Q_INVOKABLE bool workflowGraphAction(const QString &run, int operation, const QString &approvalToken = {});
    Q_INVOKABLE QVariantMap workflowGraph(const QString &project) const;
    Q_INVOKABLE QVariantMap workflowSkillReview(const QString &project, const QVariantMap &request);
    Q_INVOKABLE bool saveWorkflowGraph(const QString &project, const QVariantMap &record, int expectedRevision);
    Q_INVOKABLE QVariantMap projectNodeDetails(const QString &release,const QString &task,const QString &after = {});
    Q_INVOKABLE QVariantMap projectVersionDocument(const QString &release, const QString &task);
    Q_INVOKABLE void reload();
    Q_INVOKABLE QString bind(const QVariantMap &request);
    Q_INVOKABLE bool bindingAction(const QString &binding, int state);
    Q_INVOKABLE QString createTask(const QVariantMap &request);
    Q_INVOKABLE QVariantMap previewPlan(const QString &goal, const QString &json);
    Q_INVOKABLE QString createPlan(const QString &goal, const QString &json, const QString &projectTask = {}, const QString &requirement = {});
    Q_INVOKABLE QString createRequirementFlow(const QVariantMap &request);
    Q_INVOKABLE bool requirementFlowAction(const QString &id, int operation);
    Q_INVOKABLE QVariantMap requirementConversationDetails(const QString &flowId) const;
    Q_INVOKABLE QStringList requirementPlanTitles(const QString &flowId);
    Q_INVOKABLE QVariantMap conversationDelivery(const QString &project, const QString &requirement, int revision) const;
    Q_INVOKABLE QVariantMap requirementMetrics(const QString &id) const;
    Q_INVOKABLE QVariantMap requirementFlowDetails(const QString &id) const;
    Q_INVOKABLE QString saveRequirement(const QVariantMap &record);
    Q_INVOKABLE bool attachTaskRequirement(const QString &task, const QString &requirement);
    Q_INVOKABLE bool organizeTask(const QVariantMap &record);
    Q_INVOKABLE QVariantMap taskError(const QString &id) const;
    Q_INVOKABLE bool approvePlan(const QString &workflow);
    Q_INVOKABLE QString requestPlan(const QString &binding, const QString &goal);
    Q_INVOKABLE QString planTemplate() const;
    Q_INVOKABLE QVariantList workflows() const;
    Q_INVOKABLE bool configureReplanning(const QString &workflow, const QString &planner, int limit, int state);
    Q_INVOKABLE bool workflowAction(const QString &workflow, int operation);
    Q_INVOKABLE QVariantMap workflowDetails(const QString &workflow) const;
    Q_INVOKABLE bool requestChanges(const QString &task, const QString &feedback);
    Q_INVOKABLE bool action(const QString &task, int action);
    Q_INVOKABLE QString sendMessage(const QVariantMap &request);
    Q_INVOKABLE bool acknowledge(const QString &message, const QString &recipient);
    // 导航按需解析单个目标，不向桌面发送整份成果、会话历史或其他员工的任职。
    Q_INVOKABLE QVariantMap workflowGraphTaskTarget(const QString &run, const QString &task);
    Q_INVOKABLE bool taskSessionReadable(const QString &session, const QString &project, const QString &task);
    Q_INVOKABLE bool hasSessionParticipation(const QString &session) const;
  signals:
    void projectRoutesChanged();
    void planningAccessChanged();
    void changed();
    void participationOpened();

  private:
    QVariantMap projectEmployeeTask(const QString &member, const QString &task, const QString &after, bool targetOnly);
    QVariantList conversationContexts(const QString &member, const QString &project, const QString &onlyBinding);
    QJsonObject capabilityContext(const QString &project,const QString &workspace,const QString &team,bool local);
    QJsonObject resolveRoute(const QString &project,const QJsonObject &config,int intent,QString *error);
    QVariantMap buildRequirementRoute(const QString &project,const QString &requirement,int intent,bool previewWeb);
    QString launchResolvedGraph(const QString &project,int version,const QString &goal,const QJsonObject &graph,const QString &team,const QString &key,const QJsonObject &source = {},bool focused = false,const QString &webWorkspace = {});
    friend class orchestration::TriggerRouter;
    QObject *m_triggers = nullptr;
    QJsonObject configurationProposalPlan(const QString &session, const QString &message, QString *error, bool exchange = false);
    QJsonObject employeeConfigurationChanges(const LocalAssignmentContext &context, const QJsonObject &current,
        const QJsonObject &payload, const QString &session, const QString &message, const QString &source,
        QJsonArray *rows, QString *error);
    QString readSkill(const SkillReference &skill, const LocalAssignmentContext &context, QString *error,
        SkillReference *installed = nullptr);
    QString employeeConfigurationPrompt(const QJsonObject &configuration, const LocalAssignmentContext &context, QString *error, const QString &session = {});
    QHash<QString,QJsonObject> m_configurationPreviews;
    void publishProjectDocuments();
    QString m_outputRevision;
    struct OutputPublication { QString error; bool reused = false; };
    QFutureWatcher<OutputPublication> m_outputWatcher;
    bool m_outputPending = false;
    QList<QPair<QJsonObject,QString>> m_outputQueue;
    QSet<QString> m_outputSeen;
    void pumpGraphRuns();
    void pollDeliveryWaits();
    qint64 m_deliveryPoll = 0;
    QHash<QString,qint64> m_deliveryRetryAt;
    QJsonObject batchTelemetry(const QSet<QString> &workflows, const QJsonArray &jobs, const QString &project, const QSet<QString> *dispatched = nullptr) const;
    QJsonObject flowTelemetry(const QJsonObject &flow) const;
    void pumpRequirementFlows();
    bool queuePlan(QJsonObject &root,const QString &workflow,QString *error);
    static bool currentRequest(const QJsonObject &root, const QJsonObject &request);
    void syncHumanParticipation();
    QString participationSession(const QJsonObject &request, const QJsonObject &binding, QString *error);
    void syncGraphParticipation();
    QString ensureGraphParticipation(const QString &run,const QString &token,const QString &binding);
    void reconcileHumanParticipation();
    QVariantMap openParticipationRequest(const QString &task,const QString &request);
    QVariantMap participationDetails(const QJsonObject &request);
    bool participationReadable(const QJsonObject &request,QString *error);
    bool applyRecoveredDispatch(const QString &id, int decision, const QString &stamp, const QString &target, bool automatic);
    QVariantMap recoveryPreview(const QJsonObject &root, const QString &id, const QString &target);
    bool reopenDelivery(QJsonObject &root, QJsonObject run, const QString &approval, QString *error, const QJsonObject &revision = {});
    bool prepareRecheck(const QJsonObject &root, QJsonObject &run, const QString &task, const QString &path, QString *error);
    QVariantMap prepareEvidenceReview(const QJsonObject &root, QJsonObject &run, const QVariantMap &request, QString *error);
    QJsonObject evidenceProgress(const QJsonObject &run, const QJsonObject &task) const;
    bool checkVerifier(const QJsonObject &binding, QString *error);
    bool checkDeliverySource(const QJsonObject &root, const QJsonObject &task, const QString &workspace, QString *error);
    bool confirmDelivery(const QJsonObject &root, QJsonObject &run, const QJsonObject &token, bool approved, QString *error);
    bool applyWorkflowGraphAction(QJsonObject &root,const QString &id,int operation,const QString &token,QString *error);
    bool applyRequirementFlowAction(QJsonObject &root,const QString &id,int operation,QString *error);
    bool participationInput(const ChatSession &session,int channel,QString &prompt,QString *error);
    QHash<QString,QString> m_participationSeen;
    bool prepareAcceptanceSession(QJsonObject &task, const QJsonObject &binding,
                                  const LocalAssignmentContext &ctx, QString *error);
    bool addRequirementAcceptance(QJsonObject &root,QJsonObject &flow,QString *error);
    bool addRequirementPlanning(QJsonObject &root,QJsonObject &flow,const QString &feedback,QString *error);
    bool addRequirementDelivery(QJsonObject &root,QJsonObject &flow,const QJsonArray &jobs,QString *error);
    void pumpReplanning();
    void stopCancelledWorkflows();
    QString planningPrompt(const QJsonObject &data, const QString &binding, const QString &goal,
                           const QString &planId, const QString &extra, QJsonArray *allowed, QString *error);
    QJsonObject taskRecord(const QJsonObject &, const QJsonObject &, QString *error, bool graphNode = false, const QJsonObject &snapshot = {});
    QJsonArray planRecords(const QString &goal, const QJsonObject &plan, const QJsonObject &data, QString *error);
    bool context(const QString &assignment, const QString &grant, const QString &workspace,
                 const QString &capability, LocalAssignmentContext *, QString *error);
    bool validateBinding(const QJsonObject &, LocalAssignmentContext *, QString *error, const QJsonObject &snapshot = {});
    bool nativeWriteAllowed(const QJsonObject &, QString *error);
    bool commit(const std::function<bool(QJsonObject &, QString *)> &);
    void pump();
    void reconcile();
    bool saveTask(QJsonObject, int expectedState);
    QJsonObject resolveNodeSkills(const QJsonObject &catalog, const QJsonObject &binding,
        const LocalAssignmentContext &ctx, const QString &key, const QJsonObject &plan,
        const QString &prompt, int reserve, QString *error);
    QString storeRequirement(const QVariantMap &record, const QJsonObject &webGraph);
    QJsonObject webOption(const QJsonObject &payload, const QString &folder, const QString &workspace,
                          QJsonObject graph, const QString &requirement, QString &issue) const;
    static QString deliveryPrompt(const QString &, const QJsonObject &, bool, bool, bool);
    QJsonObject experienceCandidate(const QJsonObject &link, const QJsonObject &task, bool previewSource = false);
    QJsonObject exchangeOption(const QString &project,const QString &runId,const QString &goal,QString *summary);
    QString recommendExperience(const QJsonObject &task, int budget, QString *reference);
    QString preparePrompt(const QJsonObject &, const LocalAssignmentContext &, QString *error, const QJsonArray &optional = {}, QJsonArray *accepted = nullptr, QStringList *warnings = nullptr, QString *experience = nullptr);
    bool input(const ChatSession &, int, QString &, QString *error, bool &readable);
    bool configurationReadContext(const QJsonObject &, LocalAssignmentContext *, QString *);
    bool configurationOwner(int kind, const QString &owner, const LocalAssignmentContext &, QJsonObject *, QString *, bool full = false) const;
    bool configurationInput(const ChatSession &, int, QString &, QString *error);
    bool employeeInput(const ChatSession &, int, QString &, QString *error, bool &readable);
    // 仅在本次桌面运行期间按会话保存选择，不写入账号或团队默认权限。
    QHash<QString, QVariantMap> m_planningAccess;
    control::Host &m_host;
    TeamDirectory m_directory;
    QJsonObject m_autonomousPreview;
    bool m_autonomousStarting=false;
    void resumeAutonomousSetup();
    QString bindAssignment(const QVariantMap &request, const QString &setupId, bool sharedTeam=false);
    QJsonObject draftDeliveryPlan(const QString &session, const QString &message, const QString &source,
                                  const QVariantMap &identity, int revision, QJsonObject recipe, QString *error, bool exchange);
    QVariantMap prepareDelivery(const QString &project, const QString &input, const QJsonObject &recipe);
    QVariantMap startPreparedDelivery(const QJsonObject &preview);
    QVariantMap finishAutonomousSetup(const QJsonObject &plan);
    RuntimeRepository m_store;
    orchestration::ProjectVersionRepository m_versions;
    QJsonObject m_versionData;
    QString m_versionError;
    QLockFile m_owner;
    QJsonObject m_data;
    mutable QVariantMap m_viewData;
    mutable QJsonObject m_publicSnapshot;
    QString m_error;
    QTimer m_timer;
    LocalEndpointArbiter m_arbiter;
    // 排队原因仅反映最近一次调度，不能持久化为任务失败或占用记录。
    enum class QueueReason : int { Dependency = 1, Session = 2, Capacity = 3, Settings = 4,
                                   Worktree = 5, Workspace = 6, Lease = 7, Service = 8 };
    QHash<QString, QueueReason> m_queueReasons;
    QHash<QString, QString> m_queueBlockers;
    // 宿主重启不继承交接副本授权。键为批次，值绑定项目、工作区及授权时的实际目录。
    QHash<QString, QStringList> m_handoffScopes;
    QSet<QString> m_pendingToolApprovals;
    QHash<QString, EndpointLease> m_leases;
    QHash<QString, qint64> m_reconcileAfter; // 只读核对未能启动时短暂退避，不占恢复额度。
    QHash<QString, QString> m_inputs;
    QSet<QString> m_treeJobs;
    QHash<QString,QJsonObject> m_treeResults;
    bool parallelStep(QJsonObject &, const QVariantMap &, bool, QString &);
    bool m_pumping = false;
};
} // namespace exagent::teams
