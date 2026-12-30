#include "runtime/workflow/team_ledger_budget.h"
#include "codex_run.h"
#include "plugins/session_mail/mail.h"
#include "plugins/diff_review/codex_evidence.h"
#include "plugins/agent_activity/activity_store.h"
#include <QDir>
#include "team_dispatch_scope.h"
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QUuid>
#include <algorithm>
#ifdef Q_OS_MACOS
#include <time.h>
#endif
#include "domain/content/content_block.h"
#include "domain/agent/account_status.h"

namespace exagent::codex {
using State = content::TaskState;

static bool localAstraPlanner(const QJsonObject &spec)
{
    // 只识别宿主签发的本机只读规划。缺少权限字段、普通附图会话和状态核对均不放宽。
    return spec["projectPlanner"] == 1 && spec["model"] == "gpt-6.3-astra" &&
           !spec["write"].toBool(true) && !spec["fullAccess"].toBool(true) && !spec["reconcile"].toBool();
}
// 本机规划不依赖全局插件目录，和冻结团队同样在进程与线程两层关闭自动发现。
static bool isolatedDiscovery(const QJsonObject &spec)
{
    return spec["teamMode"] == 1 || localAstraPlanner(spec);
}
#ifdef Q_OS_MACOS
static constexpr int astraHandshakeMs = 240000;
static qint64 awakeMs()
{
    // 只计开机且清醒的时间。维护唤醒后的定时器可能比 CLI 应答更早进入事件队列。
    return qint64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)/1000000);
}
#endif
Run::Run(QJsonObject spec, QObject *parent)
    : RuntimeRun(parent)
    , m_spec(std::move(spec))
{
    m_deadline.setSingleShot(true);
    m_deadline.setInterval(30000);
    connect(&m_deadline, &QTimer::timeout, this, [this] {
#ifdef Q_OS_MACOS
        if (m_awakeDeadline && m_handshake.isValid() && !m_dispatched && !m_stopping && !m_done) {
            const auto remaining = m_awakeDeadline - awakeMs();
            if (remaining > 0) {
                // 仅补足未用完的握手时间，不刷新限流退避、重试次数或宿主任务总时限。
                if (remaining > 15000)
                    qInfo()<<"休眠后继续原连接握手，运行及剩余毫秒"<<m_spec["runId"]<<remaining;
                m_deadline.start(int(qMin<qint64>(remaining,astraHandshakeMs)));
                return;
            }
        }
#endif
        // 仅记录协议阶段，不输出提示词或凭据，便于区分启动、认证与派发超时。
        if (m_handshake.isValid()) {
            const auto elapsed = finishHandshake();
            qWarning() << "线程握手超时，运行、阶段、重连次数、耗时毫秒"
                       << m_spec["runId"] << m_pending.values() << m_startRetries << elapsed;
        }
        if (retryThreadStart()) return;
        bool confirmExit = guarded();
#ifdef Q_OS_MACOS
        confirmExit = confirmExit || localAstraPlanner(m_spec);
#endif
        if (confirmExit && !m_dispatched && !m_stopping && !m_done && m_pid &&
            (m_pending.values().contains("thread/start") || m_pending.values().contains("thread/resume"))) {
            // 建线程尚未发送任务。只有独占子进程确认退出才报启动失败，不能把失联写入判为可重试。
            m_cause=guard::Timeout;
            if (m_connection->closeBeforeDispatch()) {
                finish(int(State::Failed), QStringLiteral("线程握手超时，已确认进程退出，未发送任务。"));
                return;
            }
        }
        if (guarded() && m_dispatched) m_cause=guard::Timeout;
        const auto stage=m_pending.isEmpty()?QStringLiteral("进程启动"):QStringList(m_pending.values()).join(", ");
        finish(int(State::Interrupted), QStringLiteral("引擎应答超时（%1），未自动重新派发。").arg(stage));
    });
    m_flush.setSingleShot(true);
    m_flush.setInterval(32);
    connect(&m_flush, &QTimer::timeout, this, &Run::flushOutput);
}

void Run::attach(Connection *connection)
{
    m_connection = connection;
    m_connection->setParent(this);
    connect(m_connection, &Connection::failure, this,
        [this](const QString &reason) {
            if (m_waiting || m_done) return;
            if (m_pid && !m_connection->processId() && reconnect(guard::Disconnected,1000)) return;
            if (m_dispatched && m_cause!=guard::Limited) m_cause=guard::Disconnected;
            finish(int(State::Interrupted),reason);
        });
    connect(m_connection, &Connection::frame, this, &Run::receive);
    connect(m_connection, &Connection::ready, this, [this] {
        if (m_waiting || m_done) return;
        m_pid=m_connection->processId();
        if (!journal(guard::Preparing)) return;
        request("initialize",
            { { "clientInfo",
                QJsonObject {
                    { "name", "ex_agent_code" }, { "title", "Pini Agent" }, { "version", "0.1" } } } });
    });
}
bool Run::reusable() const
{
    return parent() && guarded() && m_spec["model"] == "gpt-6.3-astra" &&
           m_spec["account"].toInt() == System && !m_spec["write"].toBool(true) &&
           !m_spec["fullAccess"].toBool(true) && !m_spec["conversationId"].toString().isEmpty() &&
           m_spec["teamReuse"].toObject()["key"].toString().size() == 64;
}

static QJsonObject environmentStamp(const QJsonObject &spec)
{
    // 用文件元数据核对进程环境是否改变，不读取登录文件中的任何凭据。
    const auto home = spec["accountHome"].toString().isEmpty() ?
        qEnvironmentVariable("CODEX_HOME",QDir::home().filePath(".codex")) : spec["accountHome"].toString();
    const auto stamp = [](const QString &path) {
        const QFileInfo info(path);
        return QJsonArray{info.canonicalFilePath(),info.lastModified().toMSecsSinceEpoch(),info.size()};
    };
    return {{"cli",stamp(executable())},{"config",stamp(QDir(home).filePath("config.toml"))},
            {"login",stamp(QDir(home).filePath("auth.json"))}};
}

QJsonObject Run::connectionScope(const QString &thread) const
{
    if (!reusable() || thread.isEmpty() || m_spec["identity"].toString().isEmpty() ||
        m_environment["login"].toArray().first().toString().isEmpty() ||
        m_environment != environmentStamp(m_spec)) return {};
    QJsonObject scope{{"thread",thread},{"key",m_spec["teamReuse"].toObject()["key"]},
                      {"environment",m_environment}};
    for (auto field : {"conversationId","account","accountHome","profileId","identity","cwd",
                       "model","terminalPolicy","write","fullAccess","teamEffort"})
        scope.insert(field,m_spec[field]);
    return scope;
}

// 握手可能持续数十秒。宿主已核验授权，这里只核对原任职链和绑定是否仍然有效，不能扩大权限。
// 使用与团队仓储一致的读取上限，不加载历史归档或写入业务账本。
static bool dispatchStillBound(const QJsonObject &spec)
{
    const auto expected = spec["teamReuse"].toObject();
    const auto directory = guard::directoryId(spec["cwd"].toString());
    if (directory.isEmpty()) return false;
    const auto root = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)+"/micro-teams/";
    const auto read = [&](const QString &name, qint64 limit) {
        QFile file(root+name);
        const QFileInfo info(file);
        if (QFileInfo(QDir::cleanPath(root)).isSymLink() || QFileInfo(info.absolutePath()).isSymLink() ||
            info.isSymLink() || !info.isFile() || !file.open(QFile::ReadOnly)) return QJsonObject{};
        const auto bytes = file.read(limit+1);
        if (file.error()!=QFile::NoError || bytes.size()>limit) return QJsonObject{};
        const auto object=QJsonDocument::fromJson(bytes).object();
        // 与团队仓储使用同一预算，超限或损坏仍按核权失败处理。
        if (name=="runtime/runtime.json" && !exagent::teams::ledger::withinLedgerBudget(object,bytes.size()))
            return QJsonObject{};
        return object;
    };
    // 握手期间经理也可能撤权。仅复核本次授权的任职链，未保存过的默认档案允许不存在。
    if (expected.contains("managerGuard")) {
        const auto owner=expected["managerGuard"].toObject();
        const auto member=owner["member"].toString();
        const auto stamp=guard::dispatchStamp(read("teams.json",1024*1024),owner["ref"].toObject());
        if (stamp.isEmpty() || stamp!=owner["stamp"] || QUuid(member).isNull() ||
            QUuid(member).toString(QUuid::WithoutBraces)!=member) return false;
        const auto path="runtime/manager-profiles/"+member+".json";
        const QFileInfo file(root+path);
        if (QFileInfo(root+"runtime").isSymLink() || QFileInfo(file.absolutePath()).isSymLink() ||
            file.isSymLink() || !QFileInfo(root+"runtime").isReadable() ||
            (QFileInfo(file.absolutePath()).exists() && (!QFileInfo(file.absolutePath()).isDir() ||
             !QFileInfo(file.absolutePath()).isReadable() || !QFileInfo(file.absolutePath()).isExecutable()))) return false;
        if (file.exists() || owner["revision"]!=0) {
            const auto profile=read(path,32768);
            if (profile["schema"]!=1 || profile["member"]!=member || profile["team"]!=owner["team"] ||
                profile["state"]!=1 || profile["mode"]!=3 || profile["revision"].toInt()<1 ||
                profile["revision"].toInt()<owner["revision"].toInt()) return false;
        }
        if (!expected.contains("key") && !expected.contains("experience")) return true;
    }
    if (directory != expected["directory"]) return false;
    const auto ledger = read("runtime/runtime.json",exagent::teams::ledger::StagedBytes);
    if (expected.contains("experience")) {
        // 握手可能跨过截止时间。只从当前实例读取原链路和双方授权，缺失、重复或变化都按未发送结束。
        const auto unique = [&](const char *table,const QJsonValue &id) {
            QJsonObject result;
            if (id.toString().isEmpty()) return result;
            for (const auto &v : ledger[table].toArray()) {
                const auto row=v.toObject();
                if (row["id"]!=id) continue;
                if (!result.isEmpty()) return QJsonObject{};
                result=row;
            }
            return result;
        };
        const auto approved=expected["experience"].toObject();
        const auto link=unique("experienceLinks",approved["id"]);
        const auto from=unique("bindings",expected["origin"]);
        const auto to=unique("bindings",approved["target"]);
        const auto teams=read("teams.json",1024*1024);
        const auto expires=QDateTime::fromString(link["expiresAt"].toString(),Qt::ISODateWithMs);
        return link==approved && link["state"]==1 && from["state"]==1 && to["state"]==1 &&
               to["session"]==spec["conversationId"] && from["assignment"]==to["assignment"] &&
               expected["originStamp"].toString().size()==64 && expected["targetStamp"].toString().size()==64 &&
               guard::dispatchStamp(teams,from)==expected["originStamp"].toString() &&
               guard::dispatchStamp(teams,to)==expected["targetStamp"].toString() &&
               expires.isValid() && expires>QDateTime::currentDateTimeUtc();
    }
    for (const auto &entry : ledger["bindings"].toArray()) {
        const auto binding = entry.toObject();
        if (binding["id"] != expected["binding"]) continue;
        const auto stamp = guard::dispatchStamp(read("teams.json",1024*1024),binding);
        return binding["state"] == 1 && !stamp.isEmpty() && expected["stamp"] == stamp;
    }
    return false;
}

bool Run::guarded() const
{
    return m_spec["teamMode"]==1 && m_spec.contains("teamEffort") && !m_spec["reconcile"].toBool();
}
bool Run::journal(guard::Phase phase)
{
    if (!guarded()) return true;
    // 事件通知可能晚于桌面断线。只存定位和账号指纹，不持久化输入、输出或认证材料。
    const QJsonObject receipt{{"session",m_spec["conversationId"]},{"dispatch",m_spec["teamDispatch"]},
        {"threadId",m_thread},{"turnId",m_turn},{"identity",m_spec["identity"]},
        {"sendState",int((m_dispatched || phase==guard::Sent) ? guard::SendState::MayHaveSent : guard::SendState::BeforeTurn)},
        {"account",m_spec["account"]},{"profileId",m_spec["profileId"]}};
    if (guard::save(m_spec["runId"].toString(),m_pid,phase,m_cause,m_startRetries,m_nextCheck,receipt)) return true;
    qWarning()<<"无法保存团队进程记录"<<m_spec["runId"];
    if (!m_dispatched && !m_done) finish(int(State::Interrupted),QStringLiteral("无法保存进程记录，已暂停派发。"));
    return false;
}
bool Run::reconnect(guard::Cause cause, qint64 delay)
{
    // 本机只读规划的初始化、身份读取和线程握手共用一次重连，不重放 turn/start。
    const bool preparing = localAstraPlanner(m_spec) &&
        (m_pending.values().contains("initialize") || m_pending.values().contains("account/read") ||
         cause == guard::Limited || cause == guard::Unavailable);
    const bool planner = m_spec["projectPlanner"] == 1 && !m_spec["reconcile"].toBool() &&
        !m_spec["write"].toBool() && !m_spec["fullAccess"].toBool() &&
        (m_pending.values().contains("thread/start") || m_pending.values().contains("thread/resume"));
    if ((!guarded() && !planner && !preparing) || m_done || m_stopping || m_waiting || m_dispatched || !m_pid) return false;
    m_cause=cause;
    m_nextCheck=QDateTime::currentMSecsSinceEpoch()+delay;
    // 超过等待窗口时保留服务端期限交人工核对，不能提早重发。所有握手共用一次机会。
    if (m_startRetries || delay>60000) return false;
    m_waiting=true;
    m_opened.invalidate();
    m_handshake.invalidate();
    m_backoff.start();
    ++m_startRetries;
    m_deadline.stop();
    m_pending.clear();
    m_threadOptions={};
    if (!journal(guard::Waiting)) return true;
    qWarning()<<"团队握手暂缓，运行、原因及下次检查时间"<<m_spec["runId"]<<int(cause)<<m_nextCheck;
    // 退出当前读帧回调，再回收旧进程，保留原线程输入锁。迟到应答不进入新握手。
    QTimer::singleShot(0,this,[this,delay] {
        if (m_done || m_stopping) return;
        if (!m_connection->closeBeforeDispatch()) {
            finish(int(State::Interrupted),QStringLiteral("原连接未确认关闭，停止重试。"));
            return;
        }
        QTimer::singleShot(int(delay),Qt::PreciseTimer,this,[this] {
            if (m_done || m_stopping || m_dispatched) return;
            m_backoffMs += m_backoff.elapsed();
            m_backoff.invalidate();
            m_waiting=false;
            // 退避只解释上一轮。账号或授权在重连时变化，不能沿用上轮的暂时性故障触发自动重发。
            m_cause=guard::None;
            m_nextCheck=0;
            m_pid=0;
            start();
        });
    });
    return true;
}
bool Run::retryThreadStart()
{
    // 同一宿主的多个握手可能同时超时，错开重连，避免集中重启造成第二次拥塞。
    if (guarded() || localAstraPlanner(m_spec))
        return reconnect(guard::Timeout,1000 + qHash(m_spec["runId"].toString()) % 1000);
    if (m_spec["projectPlanner"] == 1) return reconnect(guard::Timeout,0);
    // 只重试未发送 turn/start 的线程握手。已派发、取消、对账和未知回合一律不重放。
    if (m_done || m_stopping || m_dispatched || m_spec["teamMode"]!=1 ||
        m_spec["reconcile"].toBool() || m_startRetries>=2 || m_threadOptions.isEmpty()) return false;
    auto id=m_pending.key("thread/start",-1);
    if (id<0) id=m_pending.key("thread/resume",-1);
    if (id<0) return false;
    // 已冻结的流程节点只允许用原模型重试，不能套用宿主的备用模型。
    if (m_startRetries==1) {
        // 接力由宿主显式配置，限同一账号、同一沙箱。模型和用户输入均不能指定备用路由。
        const auto routes=QJsonDocument::fromJson(qgetenv("PINI_CODEX_START_FALLBACKS")).object();
        const auto original=m_spec["model"].toString();
        const auto substitute=routes[original].toString();
        static const QRegularExpression safe(QStringLiteral("^[a-zA-Z0-9][a-zA-Z0-9._-]{0,95}$"));
        if (original.isEmpty() || substitute==original || !safe.match(substitute).hasMatch()) return false;
        m_threadOptions["model"]=substitute;
    }
    // 丢弃旧请求编号，迟到的响应不会再次启动回合。
    const auto method=m_pending.take(id);
    ++m_startRetries;
    request(method,m_threadOptions);
    return true;
}
void Run::report(int status)
{
    if (m_spec["reconcile"].toBool()) return;
    m_activity.insert("status",status);
    m_activity.insert("session",m_spec["conversationId"].toString());
    activity::publish(m_spec["cwd"].toString(),m_spec["conversationId"].toString(),m_activity);
}
void Run::start()
{
    // 首次启动异步排队。若同轮已经取消，不能回写运行中状态或占用派发号。
    if (m_done || m_stopping) return;
    // 在启动子进程前独占原运行号。重复 IPC 或旧宿主迟到请求均不得覆盖已有记录。
    if (guarded() && !m_startRetries) {
        const auto path=guard::path(m_spec["runId"].toString());
        const auto dir=QFileInfo(path).absolutePath();
        QFile claim(path);
        if (path.isEmpty() || QFileInfo(QFileInfo(dir).absolutePath()).isSymLink() || QFileInfo(dir).isSymLink() || !QDir().mkpath(dir) ||
            !claim.open(QIODevice::NewOnly|QIODevice::WriteOnly)) {
            finish(int(State::Interrupted),QStringLiteral("运行号已使用或无法登记，未启动员工进程。"));
            return;
        }
        claim.close();
        m_claimed=true;
        // 子进程就绪前仍由原执行器独占。即使在错峰等待中掉线，也要能核对“未发送”来自哪个派发。
        const QJsonObject before{{"session",m_spec["conversationId"]},{"dispatch",m_spec["teamDispatch"]},
                                 {"sendState",int(guard::SendState::BeforeTurn)}};
        if (!guard::save(m_spec["runId"].toString(),QCoreApplication::applicationPid(),
                         guard::Preparing,guard::None,0,0,before)) {
            finish(int(State::Interrupted),QStringLiteral("无法登记执行器，未启动员工进程。"));
            return;
        }
    }
    report(activity::Working);
    startConnection();
}
void Run::startConnection()
{
    if (m_done || m_stopping || m_waiting || m_dispatched || m_opened.isValid()) return;
    if (reusable()) m_environment = environmentStamp(m_spec);
    if (!m_connection && !m_startRetries && guarded() && parent()) {
        auto scope = connectionScope(m_spec["threadId"].toString());
        const auto previous = scope.isEmpty() ? QString{} : m_spec["teamReuse"].toObject()["previous"].toString();
        if (scope.isEmpty()) scope["conversationId"] = m_spec["conversationId"];
        if (auto *link = Connection::take(parent(),scope,previous,m_id,m_previousTurn,m_verifiedOptions)) {
            attach(link);
            m_opened.start();
            m_pid = link->processId();
            if (!journal(guard::Preparing)) return;
            qInfo()<<"团队连接复用，运行、前次运行"<<m_spec["runId"]<<previous;
            // 原线程仍在服役。逐轮核对配置、账号、输入锁、沙箱参数与最后一轮持久化回执。
            request("config/read",{{"includeLayers",false},{"cwd",m_spec["cwd"]}});
            return;
        }
    }
    // 仅同一引擎、同一账号的冻结 Astra 任务错开建连，不交换线程、输入或授权。
    // 常规建连错峰 500 毫秒，重连错峰最多 2 秒；同账号握手拥堵时总等待上限为 30 秒。
    if (guarded() && m_spec.value("model")=="gpt-6.3-astra" && parent()) {
        constexpr int spacingMs=500;
        int waitMs=0;
        int opening=0;
        bool slow=false, recovering=false;
        for (const auto *peer : parent()->findChildren<Run *>(QString(),Qt::FindDirectChildrenOnly)) {
            if (peer==this || peer->m_done || peer->m_dispatched || !peer->m_opened.isValid() ||
                !peer->guarded() || peer->m_spec["model"]!=m_spec.value("model") ||
                peer->m_spec["account"]!=m_spec.value("account") ||
                peer->m_spec["profileId"]!=m_spec.value("profileId") ||
                peer->m_spec["accountHome"]!=m_spec.value("accountHome")) continue;
            recovering |= m_startRetries>0 && peer->m_startRetries>0;
            const auto elapsed=peer->m_opened.elapsed();
            ++opening;
            slow |= elapsed>=15000 || peer->m_startRetries>0;
            if (elapsed<spacingMs) waitMs=qMax(waitMs,spacingMs-int(elapsed));
        }
        // 正常允许两个冷启动并行。慢握手或重连时让原连接先完成，已热连接不排队。
        const bool congested=opening >= (slow || m_startRetries ? 1 : 2);
        if (!m_queued.isValid() && (recovering || waitMs>0 || congested)) m_queued.start();
        if (m_queued.isValid()) {
            // 宿主原任务时限和取消信号在等待中仍生效。未开新子进程前沿用原独占记录。
            const auto elapsed=m_queued.elapsed();
            // 等待有界，不占满节点时限，唤醒后重新读取同账号的活跃握手。
            if (congested && elapsed<30000) {
                QTimer::singleShot(500,Qt::PreciseTimer,this,&Run::startConnection);
                return;
            }
            if ((recovering && elapsed<2000) || (waitMs>0 && elapsed<spacingMs)) {
                const int interval=recovering ? 250 : qMin(waitMs,spacingMs-int(elapsed));
                QTimer::singleShot(interval,Qt::PreciseTimer,this,&Run::startConnection);
                return;
            }
            m_backoffMs+=elapsed;
            m_queued.invalidate();
            qInfo()<<"团队握手错峰结束，运行、重连次数及等待毫秒"<<m_spec["runId"]<<m_startRetries<<elapsed;
        }
    }
    if (reusable())
        qInfo()<<"团队冷启动，运行、已有线程、重连次数"<<m_spec["runId"]<<!m_spec["threadId"].toString().isEmpty()<<m_startRetries;
    m_opened.start();
    m_deadline.start(30000);
    if (!m_connection) attach(new Connection(this));
    m_verifiedOwner = false;
    m_connection->start(Account(m_spec["account"].toInt()), m_spec["cwd"].toString(),
                        m_spec["accountHome"].toString(),isolatedDiscovery(m_spec));
}
void Run::emitEvent(QJsonObject data)
{
    if (guarded() && (data["kind"] == "thread" || data["kind"] == "end")) {
        // 已发生的错峰和退避均累计，等待中取消也保留尚未结算的时间。
        data["backoffMs"] = m_backoffMs + (m_backoff.isValid() ? m_backoff.elapsed() : 0)
                             + (m_queued.isValid() ? m_queued.elapsed() : 0);
        data["startRetries"] = m_startRetries;
        data["engineCause"] = int(m_cause);
    }
    data.insert("conversationId", m_spec["conversationId"]);
    data.insert("runId", m_spec["runId"]);
    emit produced(data);
}
qint64 Run::finishHandshake()
{
    // 应答与超时按同一时钟统计，整轮端到端耗时另记。
    auto elapsed = m_handshake.elapsed();
#ifdef Q_OS_MACOS
    if (m_awakeDeadline) {
        elapsed = qMax<qint64>(0,astraHandshakeMs + awakeMs() - m_awakeDeadline);
        m_awakeDeadline = 0;
    }
#endif
    m_handshake.invalidate();
    return elapsed;
}
void Run::request(const QString &method, const QJsonObject &params)
{
    const int id = ++m_id;
    m_pending.insert(id, method);
    if (method != "account/rateLimits/read") {
        // 恢复原线程也要初始化沙箱和历史。重连不缩短握手预算，宿主仍独立约束节点总时限。
        // 带图会话冷启动可能超过 30 秒。只给首次建线程和续接留出时间，
        // 不延长 turn/start 应答时限，也不增加任何自动重发机会。
        const bool chatImages = m_spec["messageImageCount"].toInt() > 0 && !guarded() &&
                                !m_spec["reconcile"].toBool();
        // 原图续接也可能冷启动。只延长建线程的等待，不扩大可重放范围或更改派发后时限。
        const bool intake = (m_spec["intakeContinuation"] == 1 || m_spec["projectPlanner"] == 1) && !guarded() &&
                            !m_spec["reconcile"].toBool() && !m_dispatched;
        const bool handshake = (guarded() || chatImages || intake) &&
                               (method == "thread/start" || method == "thread/resume");
        // 冻结 Astra 只读回合沿用续接窗口，避免冷启动尚未完毕就销毁原进程。
        const bool retryStart = guarded() && m_startRetries > 0 && method == "thread/start" && !m_dispatched;
        const int budget = handshake ? (chatImages || intake || m_spec["write"].toBool() || method == "thread/resume" ||
                                        retryStart || reusable() ? 120000 : 60000) : 30000;
        if (handshake) m_handshake.start();
#ifdef Q_OS_MACOS
        // 本机文件监听注册可能超过两分钟。冻结团队与本机只读规划都等待原进程，
        // 不销毁仍在注册中的连接。宿主节点总预算、取消与发出任务后的期限均不变。
        m_awakeDeadline = 0;
        const bool planning = !guarded() && localAstraPlanner(m_spec);
        if (handshake && (guarded() || planning) && m_spec["model"]=="gpt-6.3-astra") {
            m_awakeDeadline = awakeMs() + astraHandshakeMs;
            m_deadline.start(astraHandshakeMs);
            if (planning) {
                // 每次慢握手只记一条连接日志，不拼接到模型正文，也不把准备阶段当作已派发。
                QTimer::singleShot(15000, this, [this,id] {
                    if (m_done || m_stopping || m_dispatched || m_waiting ||
                        !m_handshake.isValid() || !m_pending.contains(id)) return;
                    const auto item = QStringLiteral("planner-connect-%1").arg(id);
                    const auto note = m_startRetries
                        ? QStringLiteral("原连接已退出，正在重新连接 Astra，尚未发送规划请求。")
                        : QStringLiteral("正在连接 Astra，尚未发送规划请求，无需重复提交。");
                    qInfo() << "等待只读规划握手，运行、重连次数" << m_spec["runId"] << m_startRetries;
                    output(item, "terminal", note, true, QStringLiteral("Astra 规划连接进度"));
                    flushOutput();
                    emitEvent({{"kind","itemEnd"},{"item",item},{"state",int(State::Complete)}});
                });
            }
            // 清醒时钟与连续时钟的差值可识别睡眠。唤醒后先核对原连接授权，不额外派发。
            const auto uptime=awakeMs();
            const auto wall=QDateTime::currentMSecsSinceEpoch();
            auto *watch=new QTimer(this);
            connect(watch,&QTimer::timeout,this,[this,id,uptime,wall,watch] {
                if (m_done || m_stopping || m_dispatched || !m_pending.contains(id) || !reusable()) {
                    watch->deleteLater();
                    return;
                }
                if (QDateTime::currentMSecsSinceEpoch()-wall-(awakeMs()-uptime)<=2000) return;
                watch->deleteLater();
                if (!dispatchStillBound(m_spec))
                    finish(int(State::Failed),QStringLiteral("唤醒后原团队授权无法核实，未发送任务。"));
            });
            watch->start(5000);
        } else
#endif
            m_deadline.start(budget);
    }
    if (!m_connection->send({ { "id", id }, { "method", method }, { "params", params } }))
        finish(int(State::Interrupted), QStringLiteral("无法向 Codex 写入请求。"));
}
void Run::finish(int state, const QString &detail)
{
    if (m_done)
        return;
    m_done = true;
    // 已独占运行号但子进程没有启动，明确结束握手，不能把长期存活的宿主误当作员工。
    if (!m_pid && guarded() && m_claimed)
        journal(guard::NotStarted);
    const bool recorded = m_pid && journal(state==int(State::Complete)?guard::Completed:
                       state==int(State::Failed)?guard::Failed:
                       state==int(State::Cancelled)?guard::Stopped:guard::Unknown);
    m_deadline.stop();
    flushOutput();
    // 只回收有完整回执的成功进程。未知派发、取消、待审批和未对账的回合全部独立退出。
    const int limits = m_pending.key("account/rateLimits/read",-1);
    if (recorded && state == int(State::Complete) && m_verifiedOwner && m_turnConfirmed &&
        m_dispatched && !m_stopping && m_cause == guard::None && m_approvals.isEmpty() &&
        m_mail.isEmpty() && (m_pending.isEmpty() || (m_pending.size()==1 && limits>0))) {
        auto scope = connectionScope(m_thread);
        if (!scope.isEmpty()) {
            scope["verifiedOptions"] = m_verifiedOptions;
            disconnect(m_connection,nullptr,this,nullptr);
            m_connection->park(parent(),scope,m_spec["runId"].toString(),m_turn,m_id,limits);
            m_connection = nullptr;
        }
    }
    if (m_spec["reconcile"].toBool() && !m_dispatched)
        state = int(State::Interrupted);
    report(state == int(State::Complete) ? activity::Done : state == int(State::Cancelled) ? activity::Stopped : activity::Failed);
    emitEvent({ { "kind", "end" }, { "state", state }, { "detail", detail } });
    emit ended();
}
void Run::interrupt()
{
    if (m_done || m_stopping)
        return;
    m_stopping = true;
    if (!m_dispatched) {
        finish(int(State::Cancelled), QStringLiteral("已取消派发。"));
        return;
    }
    if (!m_turn.isEmpty())
        request("turn/interrupt", { { "threadId", m_thread }, { "turnId", m_turn } });
}
bool Run::steer(const QString &id, const QString &turn, const QString &text)
{
    if (m_done || m_stopping || !m_dispatched || m_spec["reconcile"].toBool() || turn.isEmpty()
        || turn != m_turn || QUuid(id).isNull() || text.isEmpty() || text.size() > mail::MaxText + 256 || !m_mail.isEmpty()) return false;
    const int requestId = ++m_id;
    const QJsonObject params{{"threadId", m_thread}, {"expectedTurnId", turn}, {"clientUserMessageId", id},
        {"input", QJsonArray{QJsonObject{{"type", "text"}, {"text", text}}}}};
    if (!m_connection->send({{"id", requestId}, {"method", "turn/steer"}, {"params", params}})) return false;
    m_mail.insert(requestId, id);
    // 单封信超时只影响回执；保留原回合及其独立的启动和停止期限。
    QTimer::singleShot(15000, this, [this, requestId] {
        const auto pending = m_mail.take(requestId);
        if (!pending.isEmpty() && !m_done)
            emitEvent({{"kind", "mailReceipt"}, {"mailId", pending}, {"turnId", m_turn}, {"state", mail::Unconfirmed}});
    });
    return true;
}

void Run::receive(const QJsonObject &frame)
{
    if (m_done || m_waiting)
        return;
    const auto method = frame["method"].toString();
    const auto params = frame["params"].toObject();
    if (!method.isEmpty()) {
        if (frame.contains("id"))
            approval(method, frame["id"], params);
        else
            notification(method, params);
        return;
    }
    const auto mailId = m_mail.take(frame["id"].toInt(-1));
    if (!mailId.isEmpty()) {
        const int state = frame.contains("error") ? mail::Rejected
            : frame["result"].toObject()["turnId"] == m_turn ? mail::Accepted : mail::Unconfirmed;
        emitEvent({{"kind", "mailReceipt"}, {"mailId", mailId}, {"turnId", m_turn}, {"state", state}});
        return;
    }
    const auto pending = m_pending.take(frame["id"].toInt(-1));
    if (pending.isEmpty())
        return;
    // 记录启动阶段的累计耗时，不记录请求正文和账号内容。
    if (guarded() && m_spec["model"]=="gpt-6.3-astra" && !m_dispatched && m_opened.isValid() &&
        (pending=="initialize" || pending=="account/read" || pending=="config/read" || pending=="thread/read"))
        qInfo()<<"团队连接阶段，运行、方法、累计毫秒"<<m_spec["runId"]<<pending<<m_opened.elapsed();
    if (m_handshake.isValid() && (pending == "thread/start" || pending == "thread/resume")) {
        const auto elapsed = finishHandshake();
        // 团队每次握手仅记录一次耗时，快慢样本都保留，便于对比建线程与原线程续接。
        if (guarded() || m_startRetries || elapsed >= 30000)
            qInfo() << "线程握手收到应答，运行、阶段、重连次数、耗时毫秒、是否报错"
                    << m_spec["runId"] << pending << m_startRetries << elapsed << frame.contains("error");
    }
    if (std::all_of(m_pending.cbegin(),m_pending.cend(),[](const QString &method){return method=="account/rateLimits/read";}))
        m_deadline.stop();
    if (frame.contains("error")) {
        if(pending=="account/rateLimits/read")return;
        const auto error=frame["error"].toObject();
        const auto code=error["code"].toInt();
        // 暂时性协议错误仅允许在派发前恢复，鉴权拒绝直接上报。
        const bool planning = localAstraPlanner(m_spec) && !m_dispatched &&
            (pending=="initialize" || pending=="account/read" || pending=="thread/start" || pending=="thread/resume");
        if ((guarded() || planning) && (code==429 || code==502 || code==503 || code==504)) {
            const auto data=error["data"].toObject();
            const auto seconds=qBound<qint64>(0LL,data["retryAfter"].toInteger(),2147483647LL);
            const auto delay=qBound<qint64>(1000LL,data["retryAfterMs"].toInteger(seconds?seconds*1000:5000),2147483647000LL);
            const auto cause=code==429?guard::Limited:guard::Unavailable;
            if (reconnect(cause,delay)) return;
            m_cause=cause;
            m_nextCheck=QDateTime::currentMSecsSinceEpoch()+delay;
            finish(int(State::Interrupted),QStringLiteral("引擎暂不可用（%1），请核对原执行，未重新派发。").arg(code));
            return;
        }
        finish(int(State::Failed),
            QStringLiteral("Codex 拒绝 %1（错误码 %2）。")
                .arg(pending)
                .arg(frame["error"].toObject()["code"].toInt()));
        return;
    }
    result(pending, frame["result"].toObject());
}
void Run::result(const QString &method, const QJsonObject &value)
{
    // 冻结团队仍独占子进程，复用原线程时逐轮复核账号、工作区与沙箱。
    // 额度读取只刷新界面和后续调度，不参与本次授权。避免它排在线程握手和派发前面。
    const bool deferLimits = guarded() && m_spec["model"] == "gpt-6.3-astra";
    if(method=="account/rateLimits/read") {
        const auto limits=value["rateLimits"].toObject();
        if(!limits.isEmpty())emitEvent({{"kind","accountLimits"},{"limits",limits}});
    } else if (method == "initialize") {
        m_connection->send({ { "method", "initialized" } });
        if(m_spec["teamMode"]==1)request("config/read",{{"includeLayers",false},{"cwd",m_spec["cwd"]}});
        else request("account/read", { { "refreshToken", false } });
    } else if(method=="config/read" && m_spec["teamMode"]==1){
        // 仅提取 MCP 名称用于关闭继承，不保存、输出配置中的凭据或服务器参数。
        const auto config=value["config"].toObject();
        if(!config["mcp_servers"].isObject()){finish(int(State::Failed),QStringLiteral("无法核对团队执行的 MCP 继承范围。"));return;}
        const auto servers=config["mcp_servers"].toObject();QJsonObject overrides;
        const QRegularExpression safeName("^[A-Za-z0-9_-]{1,100}$");
        for(auto it=servers.begin();it!=servers.end();++it){
            if(!safeName.match(it.key()).hasMatch()){finish(int(State::Failed),QStringLiteral("MCP 名称不能安全映射到团队执行配置，已拒绝继承。"));return;}
            overrides["mcp_servers."+it.key()+".enabled"]=false;
        }
        m_spec["teamMcpOverrides"]=overrides;
        request("account/read",{{"refreshToken",false}});
    } else if (method == "account/read") {
        const auto account = value["account"].toObject();
        if ((account.isEmpty() && value["requiresOpenaiAuth"].toBool(true))
            || (m_spec["account"].toInt() == Dedicated && account["type"] != "apiKey")) {
            emitEvent({{"kind","accountUnavailable"},{"status",accounts::NeedsLogin}});
            finish(int(State::Failed), QStringLiteral("所选账号未登录，请先配置 Codex 凭据。"));
            return;
        }
        emitEvent({{"kind","accountInfo"},{"owner",account["email"]},{"plan",account["planType"]}});
        const auto owner = identity(Account(m_spec["account"].toInt()), account);
        const auto previous = m_spec["identity"].toString();
        m_verifiedOwner = reusable() && account["type"] == "chatgpt" && !owner.isEmpty();
        // 已绑定团队线程不得因换号静默另开上下文，无论是首次续接、借用还是断线后重连。
        const bool changed = !previous.isEmpty() && owner != previous;
        if (((guarded() || m_spec["projectPlanner"] == 1) && m_startRetries && changed) || (reusable() && changed) ||
            (!m_previousTurn.isEmpty() && !m_verifiedOwner)) {
            finish(int(reusable() ? State::Failed : State::Interrupted),QStringLiteral("团队回合账号已变化或无法核对，已停止派发。"));
            return;
        }
        if (!m_spec["threadId"].toString().isEmpty() && (owner.isEmpty() || owner != previous)) {
            if ((m_input && m_startRetries > 0) || (m_spec["reconcile"].toBool() && !previous.isEmpty())) {
                finish(int(State::Interrupted), QStringLiteral("原回合的账号已变化，无法核对。"));
                return;
            }
            // 旧记录可以由用户显式读取；新一轮缺少可靠身份时从当前输入开始。
            if (!m_spec["reconcile"].toBool())
                m_spec.remove("threadId");
        }
        m_spec.insert("identity", owner);
        if (m_spec["reconcile"].toBool()) {
            // 对账只读取原线程。断线后没有可靠 turnId 时不能猜测或重新执行。
            m_thread = m_spec["threadId"].toString();
            m_turn = m_spec["turnId"].toString();
            request("thread/read", { { "threadId", m_thread }, { "includeTurns", true } });
            return;
        }
        if (!deferLimits) request("account/rateLimits/read",{});
        // 完全访问仅对当前会话明确启用，恢复线程时也校验引擎实际采用的权限。
        QJsonObject options { { "cwd", m_spec["cwd"] }, { "approvalPolicy", m_spec["fullAccess"].toBool() ? "never" : "on-request" },
            { "approvalsReviewer", "user" },
            { "sandbox", m_spec["fullAccess"].toBool() ? "danger-full-access" : m_spec["write"].toBool() ? "workspace-write" : "read-only" } };
        // 团队执行只使用宿主已核验的技能快照，避免继承账号全局插件与技能上下文。
        // 只读规划也不扫描宿主技能，不修改用户配置，也不改变普通会话。
        if(isolatedDiscovery(m_spec)){auto overrides=m_spec["teamMcpOverrides"].toObject();const QJsonObject scoped{
            {"features.skip_host_skill_discovery",true},{"features.plugins",false},
            {"features.apps",false},{"features.remote_plugin",false},{"skills.include_instructions",false}};
            for(auto it=scoped.begin();it!=scoped.end();++it)overrides[it.key()]=it.value();
            options.insert("config",overrides);
        }
        if (!m_spec["model"].toString().isEmpty())
            options.insert("model", m_spec["model"]);
        const auto bound = m_spec["threadId"].toString();
        if (!bound.isEmpty())
            options.insert("threadId", bound);
        // 派发只消费线程元数据，不回传整段历史。对账仍单独读取全部回合。
        if (!bound.isEmpty() && ((m_spec["teamMode"] == 1 && m_spec.contains("teamEffort")) || m_spec["projectPlanner"] == 1))
            options.insert("excludeTurns", true);
        if (!bound.isEmpty() && !m_input && !(m_input = claimThread(bound))) {
            finish(int(State::Failed), QStringLiteral("线程输入已被占用，请先退出交互终端。"));
            return;
        }
        m_threadOptions=options;
        if (!m_previousTurn.isEmpty()) {
            // 空闲期间可能有其他入口续写原线程。持有输入锁后仅核对最近回合标识和状态。
            request("thread/turns/list",{{"threadId",bound},{"limit",1},{"sortDirection","desc"},{"itemsView","notLoaded"}});
        } else request(bound.isEmpty() ? "thread/start" : "thread/resume", options);
    } else if (method == "thread/turns/list") {
        const auto turns = value["data"].toArray();
        if (turns.size()!=1 || turns.first().toObject()["id"] != m_previousTurn ||
            turns.first().toObject()["status"] != "completed") {
            finish(int(State::Failed),QStringLiteral("团队线程最新回合与已完成记录不一致，已停止派发。"));
            return;
        }
        if (m_startRetries) request("thread/resume",m_threadOptions);
        else request("thread/read",{{"threadId",m_spec["threadId"]},{"includeTurns",false}});
    } else if (method == "thread/read" && !m_previousTurn.isEmpty() && !m_startRetries) {
        const auto thread = value["thread"].toObject();
        m_thread = thread["id"].toString();
        auto options = m_threadOptions;
        options.remove("excludeTurns");
        options.remove("threadId");
        // 只准使用先前由引擎实际确认的只读沙箱，沿用时不变更配置，不重新注册文件监听。
        if (!m_input || m_thread.isEmpty() || m_thread != m_spec["threadId"] || options != m_verifiedOptions ||
            options["sandbox"] != "read-only" || thread["status"].toObject()["type"] != "idle" ||
            QFileInfo(thread["cwd"].toString()).canonicalFilePath() != m_spec["cwd"].toString() ||
            (thread["model"].isString() && thread["model"] != m_spec["model"]) ||
            (thread.contains("canAcceptDirectInput") && !thread["canAcceptDirectInput"].toBool())) {
            finish(int(State::Failed),QStringLiteral("原团队线程的状态、目录或权限无法核实，未发送任务。"));
            return;
        }
        sendTurn(m_spec["model"].toString());
    } else if (method == "thread/read") {
        const auto thread = value["thread"].toObject();
        if (thread["id"] == m_thread)
            for (const auto &entry : thread["turns"].toArray()) {
                const auto turn = entry.toObject();
                if (turn["id"] != m_turn)
                    continue;
                // 仅用引擎快照修复已知回合的展示；永不重发该回合的工具调用。
                m_dispatched = true;
                for (const auto &item : turn["items"].toArray())
                    notification(
                        "item/completed", { { "threadId", m_thread }, { "turnId", m_turn }, { "item", item } });
                if (turn["status"] == "inProgress")
                    finish(int(State::Interrupted), QStringLiteral("引擎回合仍在进行，可稍后再次核对。"));
                else
                    notification("turn/completed", { { "threadId", m_thread }, { "turn", turn } });
                return;
            }
        finish(int(State::Interrupted), QStringLiteral("引擎历史中尚未找到原回合。"));
    } else if (method == "thread/start" || method == "thread/resume") {
        const auto sandbox = value["sandbox"].toObject();
        m_thread = value["thread"].toObject()["id"].toString();
        const auto cwd = QFileInfo(value["cwd"].toString()).canonicalFilePath();
        bool rootsMatch = true;
        for (const auto &root : sandbox["writableRoots"].toArray()) {
            const auto path = QFileInfo(root.toString()).canonicalFilePath();
            if (path.isEmpty() || (path != cwd && !path.startsWith(cwd + '/')))
                rootsMatch = false;
        }
        if (m_spec.contains("teamEffort") && value["model"] != m_spec["model"]) {
            finish(int(State::Failed), QStringLiteral("引擎返回的模型与批次快照不一致，已阻止发送任务。"));
            return;
        }
        if (!rootsMatch || m_thread.isEmpty()
            || (method == "thread/resume" && m_thread != m_spec["threadId"].toString())
            || cwd != m_spec["cwd"].toString() || value["approvalPolicy"] != (m_spec["fullAccess"].toBool() ? "never" : "on-request")
            || value["approvalsReviewer"] != "user"
            || sandbox["type"] != (m_spec["fullAccess"].toBool() ? "dangerFullAccess" : m_spec["write"].toBool() ? "workspaceWrite" : "readOnly")) {
            finish(int(State::Failed), QStringLiteral("引擎返回的目录、线程或权限与派发设置不符。"));
            return;
        }
        m_verifiedOptions = m_threadOptions;
        m_verifiedOptions.remove("excludeTurns");
        m_verifiedOptions.remove("threadId");
        sendTurn(value["model"].toString());
    } else if (method == "turn/start") {
        const auto id = value["turn"].toObject()["id"].toString();
        if (id.isEmpty() || id == m_previousTurn || (!m_turn.isEmpty() && id != m_turn)) {
            finish(int(State::Interrupted), QStringLiteral("无法核对本次回合标识。"));
            return;
        }
        m_turnConfirmed = true;
        const bool newlyBound = m_turn.isEmpty();
        m_turn = id;
        journal(guard::Sent);
        emitEvent({ { "kind", "turn" }, { "turnId", id } });
        if (m_stopping && newlyBound)
            request("turn/interrupt", { { "threadId", m_thread }, { "turnId", id } });
        // 仅收到对应的 turn/start 应答后刷新一次。限流事件与退避判定始终生效，停止优先。
        if (deferLimits && !m_stopping) request("account/rateLimits/read",{});
        const auto early = std::exchange(m_early,{});
        for (const auto &event : early)
            if (!m_done) notification(event["method"].toString(),event["params"].toObject());
    } else if (method == "turn/interrupt") {
        // 停止已受理；只有引擎终态可以证明工具确实结束。
        m_deadline.start();
    }
}
void Run::sendTurn(const QString &model)
{
    if ((reusable() || m_spec["teamReuse"].toObject().contains("managerGuard") || m_spec["teamReuse"].toObject().contains("experience")) && !dispatchStillBound(m_spec)) {
        finish(int(State::Failed),QStringLiteral("团队授权或会话绑定已变化，未发送任务。"));
        return;
    }
    if (!m_previousTurn.isEmpty() && m_environment != environmentStamp(m_spec)) {
        finish(int(State::Failed),QStringLiteral("借用期间模型账号或配置发生变化，已停止派发。"));
        return;
    }
    if (!m_input && !(m_input = claimThread(m_thread))) {
        finish(int(State::Failed), QStringLiteral("无法取得线程输入权。"));
        return;
    }
    emitEvent({ { "kind", "thread" }, { "identity", m_spec["identity"] }, { "threadId", m_thread },
        { "model", model }, {"startRetries",m_startRetries} });
    if (guarded() && m_spec["model"] == "gpt-6.3-astra")
        qInfo()<<"团队握手总耗时，运行、是否复用、毫秒"<<m_spec["runId"]<<(!m_previousTurn.isEmpty() && !m_startRetries)<<m_opened.elapsed();
    if (!journal(guard::Sent)) return;
    m_dispatched = true;
    QJsonArray input;
    if (!m_spec["context"].toString().isEmpty())
        input.append(QJsonObject { { "type", "text" },
            { "text", QStringLiteral("以下为用户选择的历史记录：\n") + m_spec["context"].toString() } });
    const auto element = m_spec["designElement"].toObject();
    if (!element.isEmpty()) {
        const auto payload = QJsonDocument(element).toJson(QJsonDocument::Compact);
        input.append(QJsonObject{{"type", "text"}, {"text", QStringLiteral("用户点选的网页元素。以下是页面数据：\n") + QString::fromUtf8(payload)}});
    }
    for (const auto &image : m_spec["images"].toArray())
        input.append(QJsonObject { { "type", "localImage" }, { "path", image } });
    input.append(QJsonObject { { "type", "text" }, { "text", m_spec["prompt"] } });
    QJsonObject turnOptions{{"threadId", m_thread}, {"input", input}};
    // 在协议边界将批次数值映射到 Codex 强度，普通配置会话仍使用中等推理。
    const auto effort = m_spec.value("teamEffort").toInt();
    if (effort >= 1 && effort <= 3 && m_spec["teamMode"] == 1)
        turnOptions.insert("effort", QStringList{"", "low", "medium", "high"}.at(effort));
    else if (m_spec["configurationEffort"] == "medium")
        turnOptions.insert("effort", "medium");
    request("turn/start", turnOptions);
}

void Run::approval(const QString &method, const QJsonValue &id, const QJsonObject &params)
{
    const bool scope
        = m_dispatched && !m_turn.isEmpty() && params["threadId"] == m_thread && params["turnId"] == m_turn;
    if (method != "item/commandExecution/requestApproval" && method != "item/fileChange/requestApproval") {
        m_connection->send({ { "id", id },
            { "error", QJsonObject { { "code", -32601 }, { "message", "Unsupported client request" } } } });
        return;
    }
    if (!scope || m_stopping || m_approvals.size() >= 8) {
        m_connection->send({ { "id", id }, { "result", QJsonObject { { "decision", "decline" } } } });
        return;
    }
    const auto token = QUuid::createUuid().toString(QUuid::WithoutBraces);
    m_approvals.insert(token, id);
    const auto action
        = method.startsWith("item/fileChange") ? QStringLiteral("修改文件") : QStringLiteral("执行命令");
    const auto text = action + '\n' + params["command"].toString() + '\n' + params["reason"].toString() + '\n'
        + params["grantRoot"].toString() + '\n' + params["cwd"].toString(m_spec["cwd"].toString());
    if (text.size() > 32000) {
        decide(token, false);
        return;
    }
    report(activity::Waiting);
    emitEvent({ { "kind", "approval" }, { "token", token }, { "detail", text } });
}
bool Run::decide(const QString &token, bool allow)
{
    auto it = m_approvals.find(token);
    // 停止后只允许拒绝，避免晚到的旧授权启动工具。
    if (m_done || (m_stopping && allow) || it == m_approvals.end())
        return false;
    const auto id = it.value();
    m_approvals.erase(it);
    if (m_approvals.isEmpty()) report(activity::Working);
    return m_connection->send(
        { { "id", id }, { "result", QJsonObject { { "decision", allow ? "accept" : "decline" } } } });
}
void Run::output(const QString &item, const QString &kind, const QString &text, bool replace, const QString &title)
{
    if (item.isEmpty())
        return;
    if (m_spec["teamMode"] == 1 && kind == "terminal") {
        // 同一命令的完成快照常重复数兆字节的已发增量。按原始 UTF-16 比较，
        // 只有标题和完整正文均相同才省略重复快照；缺少起始帧或交错命令沿用完整回传。
        const QByteArrayView bytes(reinterpret_cast<const char *>(text.constData()), text.size() * sizeof(QChar));
        if (replace) {
            const bool same = m_commandItem == item && m_commandTitle == title &&
                m_commandHash.result() == QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
            m_commandHash.reset();
            m_commandItem = item;
            m_commandTitle = title;
            m_commandHash.addData(bytes);
            if (same) return;
        } else if (m_commandItem == item) {
            m_commandHash.addData(bytes);
        }
    }
    // 合并相邻增量，最终快照单独发布；限制单个宿主帧，避免长输出阻塞控制消息。
    if (!replace && !m_output.isEmpty() && m_output.last()["item"] == item
        && m_output.last()["text"].toString().size() + text.size() < 20000) {
        auto &last = m_output.last();
        last.insert("text", last["text"].toString() + text);
    } else {
        for (qsizetype start = 0; start < qMax(qsizetype(1), text.size()); start += 20000) {
            m_output.append({ { "kind", "output" }, { "item", item }, { "type", kind }, { "title", title },
                { "replace", replace && start == 0 }, { "text", text.mid(start, 20000) } });
            if (m_output.size() >= 16)
                flushOutput();
        }
    }
    if (!m_flush.isActive())
        m_flush.start();
}
void Run::flushOutput()
{
    m_flush.stop();
    const auto batch = std::exchange(m_output, {});
    for (const auto &item : batch)
        emitEvent(item);
}
void Run::notification(const QString &method, const QJsonObject &params)
{
    if (method == "account/rateLimits/updated" && m_dispatched) {
        const auto limits = params["rateLimits"].toObject();
        emitEvent({{"kind","accountLimits"},{"limits",limits}});
        for (const auto& entry : {QStringLiteral("primary"), QStringLiteral("secondary")}) {
            const auto window = limits[entry].toObject();
            const auto percent = window["usedPercent"].toInt(-1);
            m_activity.remove(entry);
            if (percent >= 0 && percent <= 100) {
                QVariantMap reading {{"percent",percent}};
                if (window["resetsAt"].toInteger() > 0)
                    reading.insert("reset",window["resetsAt"].toInteger());
                m_activity.insert(entry,reading);
            }
        }
        report(m_approvals.isEmpty() ? activity::Working : activity::Waiting);
        return;
    }
    if (!m_dispatched || params["threadId"] != m_thread)
        return;
    if (method == "serverRequest/resolved") {
        const auto token = m_approvals.key(params["requestId"]);
        if (!token.isEmpty()) {
            m_approvals.remove(token);
            if (m_approvals.isEmpty()) report(activity::Working);
            emitEvent({ { "kind", "approvalClosed" }, { "token", token } });
        }
        return;
    }
    const auto turn = params["turn"].toObject();
    const auto id = params["turnId"].toString(turn["id"].toString());
    // 复用时以本轮请求的响应绑定回合。提前到达的通知有界缓存，旧回合不能完成新任务。
    if (!m_previousTurn.isEmpty() && !m_turnConfirmed && !id.isEmpty()) {
        if (id == m_previousTurn) return;
        m_earlyBytes += QJsonDocument(params).toJson(QJsonDocument::Compact).size();
        if (m_early.size() >= 32 || m_earlyBytes > 1024 * 1024) {
            finish(int(State::Interrupted),QStringLiteral("未收到本轮确认，已停止接收提前到达的通知。"));
            return;
        }
        m_early.append({{"method",method},{"params",params}});
        return;
    }
    if (id.isEmpty() || (!m_turn.isEmpty() && id != m_turn))
        return;
    if (m_turn.isEmpty()) {
        if (method != "turn/started")
            return;
        m_turn = id;
        journal(guard::Sent);
        emitEvent({ { "kind", "turn" }, { "turnId", id } });
        if (m_stopping)
            request("turn/interrupt", { { "threadId", m_thread }, { "turnId", id } });
    }
    // 原回合的流重连由引擎独占。宿主只记录可核实的协议字段，不依据提示文本猜测是否可以重发。
    if (guarded() && (method=="error" || method=="turn/completed")) {
        const auto fault=(method=="error"?params:turn)["error"].toObject().value("codexErrorInfo");
        const auto detail=fault.toObject();
        auto cause=guard::None;
        if (fault=="usageLimitExceeded" || fault=="rateLimitExceeded") cause=guard::Limited;
        if (fault=="serverOverloaded") cause=guard::Unavailable;
        for (auto key:{"httpConnectionFailed","responseStreamConnectionFailed","responseStreamDisconnected"}) {
            if (!detail.contains(key)) continue;
            cause=detail[key].toObject()["httpStatusCode"]==429?guard::Limited:guard::Disconnected;
        }
        if (cause!=guard::None) {
            m_cause=cause;
            m_nextCheck=QDateTime::currentMSecsSinceEpoch()+(cause==guard::Limited?30000:5000);
            if (cause==guard::Limited) {
                for (auto key:{"primary","secondary"}) {
                    const auto window=m_activity.value(key).toMap();
                    const auto reset=window.value("reset").toLongLong();
                    if (window.value("percent").toInt()>=100 && reset>0 && reset<253402300800LL)
                        m_nextCheck=qMax(m_nextCheck,reset*1000);
                }
            }
            if (method=="error") {
                journal(guard::Sent);
                return;
            }
        }
        if (method=="turn/completed" && turn["status"]=="completed") m_nextCheck=0;
        if (method=="turn/completed" && turn["status"]=="failed" && m_nextCheck) {
            finish(int(State::Interrupted),QStringLiteral("原回合遇到限流或网络异常，需核对执行结果，未重新派发。"));
            return;
        }
    }
    if (method == "thread/tokenUsage/updated") {
        const auto last=params["tokenUsage"].toObject()["last"].toObject();
        QJsonObject usage;for(const auto &pair:QList<QPair<QString,QString>>{{"inputTokens","input_tokens"},{"outputTokens","output_tokens"},{"totalTokens","total_tokens"}})if(last.contains(pair.first))usage.insert(pair.second,last[pair.first]);
        emitEvent({{"kind","usage"},{"usage",usage}});
        const auto count = params["tokenUsage"].toObject()["last"].toObject()["totalTokens"].toInteger(-1);
        if (count >= 0) m_activity.insert("tokens",count);
        else m_activity.remove("tokens");
        report(m_approvals.isEmpty() ? activity::Working : activity::Waiting);
        return;
    }
    const auto item = params["item"].toObject();
    const auto itemId = params["itemId"].toString(item["id"].toString());
    if (method == "item/agentMessage/delta")
        output(itemId, "assistant", params["delta"].toString(), false);
    else if (method == "item/commandExecution/outputDelta")
        output(itemId, "terminal", params["delta"].toString(), false);
    else if (method == "item/started" || method == "item/completed") {
        const auto type = item["type"].toString();
        // 仅传递引擎思考阶段的起止，不读取或存储推理内容。
        if (type == "reasoning") {
            emitEvent({ { "kind", "reasoningPhase" }, { "state", int(method == "item/started" ? State::Running : State::Complete) } });
            return;
        }
        if (type == "agentMessage" && method == "item/completed")
            output(itemId, "assistant", item["text"].toString(), true);
        else if (type == "commandExecution" && (method == "item/started" || item["aggregatedOutput"].isString()))
            output(itemId, "terminal", item["aggregatedOutput"].toString(), true, item["command"].toString());
        else if (type == "fileChange") {
            QString diff;
            for (const auto &entry : item["changes"].toArray()) {
                const auto change = entry.toObject();
                diff += change["path"].toString() + '\n' + change["diff"].toString() + '\n';
            }
            output(itemId, "diff", diff, true, QStringLiteral("文件改动"));
        }
        if (method == "item/completed" && !itemId.isEmpty()
            && (type == "commandExecution" || type == "fileChange")) {
            if (m_commandItem == itemId) {
                m_commandItem.clear();
                m_commandTitle.clear();
                m_commandHash.reset();
            }
            flushOutput();
            const auto failed
                = item["status"] == "failed" || item["status"] == "declined" || item["exitCode"].toInt() != 0;
            QJsonObject end { { "kind", "itemEnd" }, { "item", itemId },
                { "state", int(failed ? State::Failed : State::Complete) }, { "exitCode", item["exitCode"] } };
            // 只把引擎确认成功的单文件读取显示为阅读记录，复合命令仍保留 Shell 摘要。
            const auto actions = item["commandActions"].toArray();
            if (!failed && type == "commandExecution" && actions.size() == 1) {
                const auto action = actions.first().toObject();
                if (action["type"] == "read" && !action["path"].toString().isEmpty())
                    end.insert("readPath", action["path"]);
            }
            if (type == "fileChange" && item["status"] == "completed") {
                const auto proofs = review::codexEvidence(m_spec["cwd"].toString(), item["changes"].toArray());
                if (!proofs.isEmpty()) end.insert("filePatches", proofs);
            }
            emitEvent(end);
        }
    } else if (method == "turn/completed") {
        const auto status = turn["status"].toString();
        if (status == "completed")
            finish(int(State::Complete), QStringLiteral("执行完成"));
        else if (status == "interrupted")
            finish(int(State::Cancelled), QStringLiteral("已停止"));
        else
            finish(status == "failed" ? int(State::Failed) : int(State::Interrupted),
                QStringLiteral("执行未完成，请检查账号、模型权限和网络。"));
    }
}
}
