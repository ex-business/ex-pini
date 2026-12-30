#include "runtime/workflow/team_ledger_budget.h"
#include "codex_connection.h"
#include <QJsonDocument>
#include <QJsonArray>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <QStandardPaths>
namespace exagent::codex {
Connection::Connection(QObject *parent)
    : QObject(parent)
{
    m_expiry.setSingleShot(true);
    connect(&m_expiry,&QTimer::timeout,this,&Connection::discard);
    connect(this,&Connection::frame,this,&Connection::idleFrame);
    connect(this,&Connection::failure,this,[this] {
        if (m_idle != Idle::Active) discard();
    });
    connect(qApp,&QCoreApplication::aboutToQuit,this,[this] {
        if (m_idle != Idle::Active) discard();
    });
    connect(&m_process, &QProcess::started, this, &Connection::ready);
    connect(&m_process, &QProcess::readyReadStandardOutput, this, &Connection::readFrames);
    connect(&m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            emit failure(QStringLiteral("无法启动 Codex CLI。"));
    });
    connect(&m_process, &QProcess::finished, this, [this] {
        readFrames();
        emit failure(QStringLiteral("Codex 进程已退出，当前运行结果需核对。"));
    });
}
Connection::~Connection()
{
    m_process.disconnect(this);
    m_process.closeWriteChannel();
    if (m_process.state() != QProcess::NotRunning && !m_process.waitForFinished(300)) {
        m_process.kill();
        m_process.waitForFinished(1000);
    }
}
void Connection::start(Account account, const QString &cwd, const QString &home, bool teamMode)
{
    QString error;
    if (!prepare(m_process, account, &error, home)) {
        emit failure(error);
        return;
    }
    m_process.setWorkingDirectory(cwd);
    auto arguments=accountArguments(account);
    // 插件注册发生在 app-server 启动阶段，团队隔离必须在进程级生效，不能只覆盖 thread/start。
    QString frozenSkills;
    if(teamMode){
        const auto directory=QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)+"/micro-teams/engine";
        if(QFileInfo(directory).isSymLink()||!QDir().mkpath(directory)){emit failure(QStringLiteral("无法准备团队技能提供方目录。"));return;}
        frozenSkills=directory+"/host-owned-v1.json";
        if(QFileInfo(frozenSkills).isSymLink()){emit failure(QStringLiteral("团队技能提供方不允许符号链接。"));return;}
        if(QFileInfo::exists(frozenSkills)){
            QFile file(frozenSkills);
            if(!file.open(QIODevice::ReadOnly)||file.read(64)!=QByteArray("{\"skills\":[]}")){emit failure(QStringLiteral("团队技能提供方内容不一致，已停止启动。"));return;}
        }else{
            QSaveFile file(frozenSkills);file.setDirectWriteFallback(false);
            if(!file.open(QIODevice::WriteOnly)||!file.setPermissions(QFile::ReadOwner|QFile::WriteOwner)||file.write("{\"skills\":[]}")!=13||!file.commit()){emit failure(QStringLiteral("团队技能提供方保存失败。"));return;}
        }
        // 已核验的职位技能由宿主写入本轮上下文。冻结提供方避免再发现账号全局技能。
        arguments<<"-c"<<"features.plugins=false"<<"-c"<<"features.apps=false"
        <<"-c"<<"features.remote_plugin=false"<<"-c"<<"features.skip_host_skill_discovery=true"
        <<"-c"<<"skills.include_instructions=false"<<"-c"<<"skills.bundled.enabled=false";
    }
    m_process.setArguments(arguments + QStringList { "app-server", "--listen", "stdio://" });
    if(teamMode)m_process.setArguments(m_process.arguments()+QStringList{"--cloud-skills-snapshot",frozenSkills});
    if(!home.isEmpty())m_process.setArguments(QStringList{"-c",R"(cli_auth_credentials_store="file")"}+m_process.arguments());
    m_process.start();
}
namespace {
// 相邻两次独立评审之间常包含整个设计阶段，仍限原单线程且总量受池上限约束。
constexpr int idleMs = 480000;
constexpr int maxParked = 6;
}
void Connection::park(QObject *engine, const QJsonObject &scope, const QString &run, const QString &turn,
                      int sequence, int limits)
{
    const auto parked = engine->findChildren<Connection *>(QString(),Qt::FindDirectChildrenOnly);
    setParent(engine);
    m_idle = Idle::Checking;
    if (parked.size() >= maxParked || m_process.state() != QProcess::Running) return discard();
    m_scope = scope;
    m_run = run;
    m_turn = turn;
    m_sequence = sequence;
    m_limits = limits;
    m_parked.start();
    m_expiry.start(4000);
    // 宿主漏收完成事件时不能让空闲进程拖住对账。十秒内仍未入账即回收，不更改任务结果。
    QTimer::singleShot(10000,this,[this,run] {
        if (m_idle != Idle::Ready || m_run != run) return;
        const auto root = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)+"/micro-teams";
        QFile ledger(root+"/runtime/runtime.json");
        const QFileInfo info(ledger);
        if (QFileInfo(root).isSymLink() || QFileInfo(info.absolutePath()).isSymLink() ||
            !info.isFile() || info.isSymLink() || !ledger.open(QFile::ReadOnly)) return discard();
        constexpr qint64 limit = exagent::teams::ledger::StagedBytes;
        const auto data = ledger.read(limit+1);
        if (data.size() > limit || ledger.error()!=QFile::NoError) return discard();
        // 仅在同一账本预算内确认终态，不能因扩容而跳过复用检查。
        const auto object=QJsonDocument::fromJson(data).object();
        if (!exagent::teams::ledger::withinLedgerBudget(object,data.size())) return discard();
        const auto tasks = object["tasks"].toArray();
        constexpr int completed = 4; // TeamTaskState::Complete
        for (const auto &entry : tasks) {
            const auto task = entry.toObject();
            if (task["run"] == run && task["state"] == completed) return;
        }
        discard();
    });
    // 等待读帧栈退出，不在上一回合的结束回调中等待子进程。
    QTimer::singleShot(0,this,[this] {
        if (m_idle != Idle::Checking) return;
        // 退订会让线程进入不可续接的关闭阶段。只保留精确匹配的单线程进程，不向其他会话开放。
        if (!send({{"id",++m_sequence},{"method","thread/loaded/list"},{"params",QJsonObject{{"limit",2}}}}))
            discard();
    });
}

void Connection::idleFrame(const QJsonObject &message)
{
    if (m_idle == Idle::Active || m_idle == Idle::Closing) return;
    const auto method = message["method"].toString();
    const auto params = message["params"].toObject();
    const int id = message["id"].toInt(-1);
    const auto result = message["result"].toObject();
    // 迟到的额度应答不属于下轮。未知请求、旧回合通知或未清空的分页均不能留在管道。
    if (m_limits > 0 && id == m_limits && method.isEmpty()) {
        m_limits = -1;
        return;
    }
    if (!method.isEmpty()) {
        if (message.contains("id")) return discard();
        if (method == "account/rateLimits/updated") return;
        if (method == "thread/status/changed" && params["threadId"] == m_scope["thread"] &&
            params["status"].toObject()["type"] == "idle") return;
        return discard();
    }
    if (m_idle != Idle::Checking || id != m_sequence || message.contains("error") ||
        result["data"].toArray() != QJsonArray{m_scope["thread"]} ||
        (result.contains("nextCursor") && !result["nextCursor"].isNull())) return discard();
    m_idle = Idle::Ready;
    m_expiry.start(idleMs);
    qInfo()<<"团队单线程连接暂存，运行"<<m_run;
}

Connection *Connection::take(QObject *engine, const QJsonObject &scope, const QString &previous,
                             int &sequence, QString &lastTurn, QJsonObject &verifiedOptions)
{
    if (scope["conversationId"].toString().isEmpty()) return nullptr;
    for (auto *link : engine->findChildren<Connection *>(QString(),Qt::FindDirectChildrenOnly)) {
        if (link->m_idle == Idle::Closing || link->m_idle == Idle::Active) continue;
        if (previous.isEmpty() || link->m_run != previous) {
            // 同会话开始另一批或已不满足复用条件，旧连接不再占池。
            if (link->m_scope["conversationId"] == scope["conversationId"]) link->discard();
            continue;
        }
        const auto options = link->m_scope.take("verifiedOptions").toObject();
        if (link->m_idle != Idle::Ready || options.isEmpty() || link->m_scope != scope || link->m_parked.elapsed() >= idleMs ||
            !link->m_buffer.isEmpty() || link->m_process.bytesAvailable() || link->m_process.bytesToWrite() ||
            link->m_process.state() != QProcess::Running) {
            qInfo()<<"团队连接未命中，原运行、就绪、范围一致、空闲毫秒"<<previous
                   <<(link->m_idle==Idle::Ready)<<(link->m_scope==scope)<<link->m_parked.elapsed();
            link->discard();
            return nullptr;
        }
        link->m_expiry.stop();
        link->m_idle = Idle::Active;
        // 同一条管道的请求编号只增不减，避免旧的额度响应碰到新请求。
        sequence = link->m_sequence;
        lastTurn = link->m_turn;
        verifiedOptions = options;
        link->m_scope = {};
        link->m_run.clear();
        return link;
    }
    return nullptr;
}

void Connection::discard()
{
    if (m_idle == Idle::Active || m_idle == Idle::Closing) return;
    m_idle = Idle::Closing;
    m_expiry.stop();
    m_process.closeWriteChannel();
    if (m_process.state() == QProcess::NotRunning) return deleteLater();
    connect(&m_process,&QProcess::finished,this,&QObject::deleteLater);
    QTimer::singleShot(400,this,[this] {
        if (m_process.state() != QProcess::NotRunning) m_process.kill();
    });
}

bool Connection::closeBeforeDispatch()
{
    // 仅回收尚未发送任务的独占握手进程。必须确认退出并清空旧管道才能重连。
    const QSignalBlocker blocker(m_process);
    m_process.closeWriteChannel();
    if (m_process.state() != QProcess::NotRunning && !m_process.waitForFinished(300)) {
        m_process.kill();
        if (!m_process.waitForFinished(1000)) return false;
    }
    m_process.readAllStandardOutput();
    m_buffer.clear();
    return m_process.state() == QProcess::NotRunning;
}
bool Connection::send(const QJsonObject &frame)
{
    const auto data = QJsonDocument(frame).toJson(QJsonDocument::Compact) + '\n';
    return m_process.state() == QProcess::Running && m_process.write(data) == data.size();
}
void Connection::readFrames()
{
    // 限制单行大小，同时允许一次系统读取含有多条完整通知。
    constexpr int limit = 16 * 1024 * 1024;
    while (m_process.bytesAvailable()) {
        m_buffer += m_process.read(65536);
        qsizetype pos;
        while ((pos = m_buffer.indexOf('\n')) != -1) {
            const auto frameData = m_buffer.left(pos).trimmed();
            m_buffer.remove(0, pos + 1);
            if (frameData.isEmpty())
                continue;
            const auto doc = QJsonDocument::fromJson(frameData);
            if (pos > limit || !doc.isObject()) {
                emit failure(QStringLiteral("Codex 协议帧无效。"));
                return;
            }
            emit frame(doc.object());
        }
        if (m_buffer.size() > limit) {
            emit failure(QStringLiteral("Codex 单条协议帧超过容量。"));
            return;
        }
    }
}
}
