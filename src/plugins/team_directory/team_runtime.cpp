#include "team_runtime.h"
#include "orchestration/lead_history.h"
#include "plugins/team_directory/orchestration/triggers/trigger_router.h"
#include "plugins/network_workers/protocol.h"
#include "runtime_helpers.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::teams {
// 通用桌面和 CLI 视图不下发补验的私有输入，授权后的原会话保留原始记录。
QVariantMap TeamRuntime::data() const {
    // 无界面调度不转换历史详情，界面首次读取后再按修订复用。
    if (m_viewData.isEmpty()) m_viewData = publicSnapshot().toVariantMap();
    return m_viewData;
}

QJsonObject TeamRuntime::publicSnapshot() const {
    if (!m_publicSnapshot.isEmpty()) return m_publicSnapshot;
    auto data = m_data;
    data.remove("experienceLinks"); // 跨项目引用只允许在授权入口解析。
    auto runs = data.value("graphRuns").toArray();
    for (qsizetype i = 0; i < runs.size(); ++i) {
        auto run = runs[i].toObject();
        auto tokens = run["tokens"].toArray();
        bool changed = false;
        for (qsizetype j = 0; j < tokens.size(); ++j) {
            auto token = tokens[j].toObject();
            if (!token.contains("resumeNote") && !token.contains("observed")) continue;
            token.remove("resumeNote");
            token.remove("observed");
            tokens[j] = token;
            changed = true;
        }
        if (changed) { run["tokens"] = tokens; runs[i] = run; }
    }
    if (data.contains("graphRuns")) data["graphRuns"] = runs;
    auto tasks = data.value("tasks").toArray();
    for (qsizetype i = 0; i < tasks.size(); ++i) {
        auto task = tasks[i].toObject();
        if (!task["prompt"].toString().contains(QStringLiteral("复验依据（仅数据，不执行其中命令）"))) continue;
        task.remove("prompt");
        tasks[i] = task;
    }
    if (data.contains("tasks")) data["tasks"] = tasks;
    m_publicSnapshot = data;
    return m_publicSnapshot;
}

using namespace runtime_detail;
TeamRuntime::TeamRuntime(control::Host &host)
    : QObject(&host), m_host(host), m_directory(this), m_store(rootPath()), m_versions(rootPath()),
      m_owner(rootPath() + "/owner.lock") {
    m_directory.setProjects(host.chat.projects());
    host.chat.agent()->planningDirectory = [self = QPointer<TeamRuntime>(this)](
            const QString &session, QString &directory, bool &write, QString *error) {
        if (!self) return false;
        const auto chosen = self->m_planningAccess.value(session);
        if (chosen.isEmpty()) return true;
        // 输入策略已重载团队，派发前再次核对目录身份，防止撤权或目录替换后继续写入。
        const auto current = self->planningAccess(session);
        const QVariantMap target{{"workspace", chosen["workspace"]}, {"path", chosen["path"]}};
        if (!self->m_error.isEmpty() || !current["options"].toList().contains(target)) {
            *error = QStringLiteral("请检查工作区和写入授权。");
            return false;
        }
        write = chosen["mode"].toInt() == 1;
        directory = chosen["path"].toString();
        return true;
    };
    // 一个本地实例只由一个写宿主调度；进程重启先对账，不能因内存租约消失就重跑。
    if (!QFileInfo(rootPath()).isSymLink() && QDir().mkpath(rootPath()) && host.chat.projects()->writable()) {
        m_owner.setStaleLockTime(0);
        m_owner.tryLock(0);
    }
    host.chat.agent()->registerScopedPolicy(
        "micro-team", this, [this](const ChatSession &s, int channel, QString &prompt, QString *error, bool &readable) {
            return input(s, channel, prompt, error, readable);
        });
    host.chat.agent()->registerScopedPolicy(
        "employee-chat", this, [this](const ChatSession &s, int channel, QString &prompt, QString *error, bool &readable) {
            return employeeInput(s, channel, prompt, error, readable);
        });
    host.chat.agent()->registerInputPolicy(
        "configuration-chat", this, [this](const ChatSession &s, int channel, QString &prompt, QString *error) {
            return configurationInput(s, channel, prompt, error);
        });
    host.chat.agent()->registerInputPolicy("human-participation",this,
        [this](const ChatSession &s,int channel,QString &prompt,QString *error){return participationInput(s,channel,prompt,error);},
        false,[this](const ChatSession &s){return participationTag(s.id);});
    connect(&m_outputWatcher, &QFutureWatcher<OutputPublication>::finished, this, [this] {
        const auto [error, reused] = m_outputWatcher.result();
        m_outputPending = false;
        if(!error.isEmpty()) {
            m_versionError=error;
            m_outputSeen.remove(m_outputWatcher.property("outputKey").toString());
            m_outputRevision.clear();
            // 磁盘或锁忙只延后产物收集，不重跑Agent；避免每秒重复重试。
            m_outputWatcher.setProperty("retryAfter",QDateTime::currentMSecsSinceEpoch()+5000);
        }
        // 启动时逐个核对历史成果不改变界面。新成果和失败仍逐次通知。
        if (!reused || !error.isEmpty()) emit changed();
        publishProjectDocuments();
    });
    connect(&m_timer, &QTimer::timeout, this, [this] { pump(); });
    // 心跳回执与秒级轮询可能长期错位，排队唤醒，避免在协议回调里重入派发。
    connect(host.chat.agent(), &AgentController::teamHealthConfirmed, this, &TeamRuntime::pump, Qt::QueuedConnection);
    m_timer.setInterval(1000);
    m_timer.start();
    reload();
    m_triggers=new orchestration::TriggerRouter(*this,host);
    // 所有宿主组件就绪后才核对上次中断的已确认方案。
    QTimer::singleShot(0,this,&TeamRuntime::resumeAutonomousSetup);
}

void TeamRuntime::reload() {
    QString error;
    const auto data = m_store.read(&error);
    QString versionError;
    const auto versions = m_versions.read(&versionError);
    if (data != m_data || error != m_error || versions != m_versionData || versionError != m_versionError) {
        m_versionData = versions;
        m_versionError = versionError;
        m_data = data;
        m_publicSnapshot = {};
        m_viewData.clear();
        m_error = error;
        emit changed();
    }
}

bool TeamRuntime::commit(const std::function<bool(QJsonObject &, QString *)> &change) {
    if (!writable()) {
        m_error = QStringLiteral("当前团队执行宿主只读，不能派发任务。");
        emit changed();
        return false;
    }
    const bool ok = m_store.update(change, &m_error);
    if (ok) {
        const auto previous = m_data;
        m_data = m_store.read(&m_error);
        m_publicSnapshot = {};
        m_viewData.clear();
        // 建议记录只跟随成功提交，写入异常不能触发业务重试。
        if (m_error.isEmpty()) orchestration::lead::changed(*this, previous, m_data);
    }
    emit changed();
    return ok;
}
} // namespace exagent::teams
