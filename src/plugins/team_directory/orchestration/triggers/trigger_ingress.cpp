#include "trigger_ingress.h"
#include "trigger_router.h"
#include "domain/ipc/protocol.h"
#include <QDateTime>
#include <QFile>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QMessageAuthenticationCode>
#include <QRegularExpression>
#include <QScopeGuard>
#include <QFutureWatcher>
#include <QtConcurrent>
#ifdef Q_OS_UNIX
#include <unistd.h>
#endif
namespace exagent::teams::orchestration {
namespace {
QByteArray secret(const QString &path) {
    QFile file(path);const QFileInfo info(file);
    const auto exposed=QFile::ReadGroup|QFile::WriteGroup|QFile::ExeGroup|QFile::ReadOther|QFile::WriteOther|QFile::ExeOther;
    if(!info.isAbsolute() || !info.isFile() || info.isSymLink() || info.canonicalFilePath()!=info.absoluteFilePath() || (info.permissions()&exposed) || info.size()<32 || info.size()>256)return {};
#ifdef Q_OS_UNIX
    if(info.ownerId()!=uint(getuid()))return {};
#endif
    return file.open(QIODevice::ReadOnly)?file.read(257):QByteArray{};
}
bool equal(const QByteArray &a,const QByteArray &b) {
    if(a.size()!=b.size())return false;
    unsigned mismatch=0;for(qsizetype i=0;i<a.size();++i)mismatch|=unsigned(a[i]^b[i]);return mismatch==0;
}
mobile::Response response(int status,const QJsonObject &object) {return {status,"application/json; charset=utf-8",QJsonDocument(object).toJson(QJsonDocument::Compact)};}
}
TriggerIngress::TriggerIngress(TriggerRouter &router,control::Host &host):QObject(&router),m_router(router),m_server(this) {
    m_server.handle=[this](const mobile::Request &r){return request(r);};
    host.add("teams.trigger-listener-start",{"trigger","keyFile","port"},[this](const QJsonObject &p,QString *error){
        const auto notify=qScopeGuard([this]{if(changed)changed();});
        // 仅开放回环适配入口；远端连接须经过已有授权连接器，不隐式公开机器端口。
        if(!ipc::integer(p["port"],1,65535) || !p["keyFile"].isString() || !QDir::isAbsolutePath(p["keyFile"].toString())) {*error=QStringLiteral("来源密钥文件路径或监听端口无效。");return QJsonObject{};}
        if(m_keyReading){*error=QStringLiteral("来源密钥正在读取，请等待或停止本次准备。");return QJsonObject{};}
        const auto probe=m_router.sourceStatus(p["trigger"].toString(),QString{});
        if(probe.contains("error")){*error=probe["error"].toString();return QJsonObject{};}
        stop();m_trigger=p["trigger"].toString();m_keyFile=p["keyFile"].toString();m_state=Preparing;
        // 先监测再读取；读取期间轮换或撤权会递增generation，旧密钥结果不能启用服务。
        if(!m_keyWatcher.addPath(m_keyFile)){m_state=Failed;m_error=QStringLiteral("无法监测来源密钥变化，未启动监听。");*error=m_error;return QJsonObject{};}
        m_keyReading=true;
        const auto generation=m_generation;const auto path=m_keyFile;const int port=p["port"].toInt();
        auto *job=new QFutureWatcher<QByteArray>(this);
        // 目录授权可能长时间等待，读取放在后台；停止/重启准备后旧结果不能启用监听。
        connect(job,&QFutureWatcher<QByteArray>::finished,this,[this,job,generation,port]{
            const auto notify=qScopeGuard([this]{if(changed)changed();});
            const auto key=job->result();job->deleteLater();m_keyReading=false;if(generation!=m_generation)return;
            if(key.isEmpty()){m_state=Failed;m_error=QStringLiteral("来源密钥不可读取或权限无效。");return;}
            const auto current=m_router.sourceStatus(m_trigger,QString{});
            if(current.contains("error")){m_state=Failed;m_error=current["error"].toString();return;}
            m_secret=key;
            listen(port,generation,0);
        });
        job->setFuture(QtConcurrent::run([path]{return secret(path);}));
        return QJsonObject{{"state",int(m_state)},{"trigger",m_trigger}};
    });
    host.add("teams.trigger-listener-stop",{},[this](const QJsonObject &,QString *){stop();return QJsonObject{{"state",int(m_state)}};});
    host.add("teams.trigger-listener-status",{},[this](const QJsonObject &,QString *){return status();});
    connect(&m_keyWatcher,&QFileSystemWatcher::fileChanged,this,[this]{const auto trigger=m_trigger;stop();m_trigger=trigger;m_state=Failed;m_error=QStringLiteral("来源密钥已变化，监听已停止，请重新准备。");if(changed)changed();});
}
void TriggerIngress::listen(int port,quint64 generation,int attempt) {
    // 手动停止、密钥变更或切换来源都会作废此前排队的重连。
    if(generation!=m_generation)return;
    const auto current=m_router.sourceStatus(m_trigger,QString{});
    if(current.contains("error")) {
        m_state=Failed;m_error=current["error"].toString();
    } else if(m_server.start("127.0.0.1",port,{},{},&m_error)){
        m_state=Listening;m_error.clear();
    } else if(attempt<3) {
        m_state=Retrying;
        const int delay=5<<attempt;
        m_error=QStringLiteral("来源离线，%1 秒后重试（%2/3）。不支持历史补拉。").arg(delay).arg(attempt+1);
        QTimer::singleShot(delay*1000,this,[this,port,generation,attempt]{listen(port,generation,attempt+1);});
    } else {
        m_state=Failed;
        m_error=QStringLiteral("来源离线，已重试 3 次。不支持历史补拉。")+m_error;
        m_router.alertSource(m_trigger);
    }
    if(changed)changed();
}
void TriggerIngress::stop() {
    ++m_generation;m_server.stop();m_secret.fill(0);m_secret.clear();m_trigger.clear();m_keyFile.clear();m_error.clear();m_state=Stopped;
    if(!m_keyWatcher.files().isEmpty())m_keyWatcher.removePaths(m_keyWatcher.files());
    if(changed)changed();
}
QJsonObject TriggerIngress::status() const {
    // 对外仅报告实际监听状态，不展示密钥或文件路径；启用规则不等于连接在线。
    return {{"state",int(m_state)},{"origin",m_server.origin()},{"trigger",m_trigger},{"detail",m_error}};
}
mobile::Response TriggerIngress::request(const mobile::Request &r) {
    if(r.method!="POST" || (r.path!="/events" && r.path!="/status") || r.body.size()>32768)return response(400,{{"error",QStringLiteral("来源请求无效。")}});
    const auto key=m_secret,timestamp=r.headers.value("x-pini-timestamp"),signature=r.headers.value("x-pini-signature");
    bool valid=false;const auto at=timestamp.toLongLong(&valid),current=QDateTime::currentSecsSinceEpoch();
    if(key.isEmpty() || !valid || at<current-300 || at>current+300 || timestamp!=QByteArray::number(at))return response(401,{{"error",QStringLiteral("来源签名已失效。")}});
    // 签名覆盖方法、路径、触发器、时间戳和原始正文，不能跨来源或改写结果查询。
    const auto expected=QMessageAuthenticationCode::hash(r.method+'\n'+r.path+'\n'+m_trigger.toUtf8()+'\n'+timestamp+'\n'+r.body,key,QCryptographicHash::Sha256).toHex();
    if(!equal(signature,expected))return response(401,{{"error",QStringLiteral("来源签名不匹配。")}});
    QJsonParseError parse;const auto doc=QJsonDocument::fromJson(r.body,&parse);
    if(parse.error!=QJsonParseError::NoError || !doc.isObject())return response(400,{{"error",QStringLiteral("来源正文不是有效对象。")}});
    if(r.path=="/status") {
        if(doc.object().size()!=1 || !doc.object()["event"].isString())return response(400,{{"error",QStringLiteral("结果查询字段无效。")}});
        const auto result=m_router.sourceStatus(m_trigger,doc.object()["event"].toString());
        return response(result.contains("error")?409:200,QJsonObject::fromVariantMap(result));
    }
    const auto result=m_router.receive(m_trigger,doc.object().toVariantMap());
    if(result.contains("error"))return response(409,{{"error",result["error"].toString()}});
    // 接收回执不冒充模型完成或外部投递完成；适配器按事件ID查询最终结果。
    return response(202,{{"id",result["id"].toString()},{"state",result["state"].toInt()}});
}
}
