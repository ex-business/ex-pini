#include "trigger_store.h"
#include "domain/ipc/protocol.h"
#include "plugins/automation/calendar.h"
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLockFile>
#include <QSaveFile>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
bool text(const QJsonValue &v,int max,bool empty=false) {
    return v.isString() && (empty || !v.toString().trimmed().isEmpty()) && v.toString().size()<=max && !v.toString().contains(QChar::Null);
}
bool id(const QJsonValue &v) {const QUuid value(v.toString());return !value.isNull() && value.toString(QUuid::WithoutBraces)==v;}
bool date(const QJsonValue &v) {return v.isString() && QDateTime::fromString(v.toString(),Qt::ISODateWithMs).isValid();}
bool keys(const QJsonObject &v,const QStringList &names) {
    if(v.size()!=names.size())return false;
    for(const auto &name:names)if(!v.contains(name))return false;
    return true;
}
}
TriggerStore::TriggerStore(QString directory):m_directory(std::move(directory)){}
bool TriggerStore::validTrigger(const QJsonObject &r,QString *error) {
    auto fields=r;
    const auto outlet=fields.take("resultOutlet");
    const auto document=fields.take("document"), target=fields.take("deliveryTarget");
    if((!document.isUndefined() && (r["kind"]!=2 || !ipc::integer(document,0,1))) ||
       (!target.isUndefined() && (r["kind"]!=2 || !text(target,64,true))) ||
       (!outlet.isUndefined() && (r["kind"]!=int(TriggerKind::Message) || !ipc::integer(outlet,1,3))) ||
       !keys(fields,{"id","project","binding","name","kind","state","revision","connection","routeMode","aggregationMs","capacity","schedule","condition","flowVersion","createdAt","updatedAt"}) ||
        !id(r["id"]) || !text(r["project"],128) || !id(r["binding"]) || !text(r["name"],120) ||
        !ipc::integer(r["kind"],1,6) || !ipc::integer(r["state"],0,2) || !ipc::integer(r["revision"],1,1000000000) ||
        !text(r["connection"],128) || !ipc::integer(r["routeMode"],1,2) || !ipc::integer(r["aggregationMs"],0,5000) ||
        !ipc::integer(r["capacity"],1,8) || !r["schedule"].isObject() || !r["condition"].isObject() ||
        !ipc::integer(r["flowVersion"],0,30) || !date(r["createdAt"]) || !date(r["updatedAt"])) {
        *error=QStringLiteral("触发配置字段或数字枚举无效。");return false;
    }
    if(r["kind"]==3) {
        if(!automation::validate(r["schedule"].toObject(),error))return false;
    } else if(!r["schedule"].toObject().isEmpty()) { *error=QStringLiteral("非定时触发不能携带日历规则。");return false; }
    const auto condition=r["condition"].toObject();
    if(r["kind"]==5) {
        if(!keys(condition,{"threshold","windowSeconds","cooldownSeconds","recoveryThreshold"}) ||
            !condition["threshold"].isDouble() || !condition["recoveryThreshold"].isDouble() ||
            condition["recoveryThreshold"].toDouble()>=condition["threshold"].toDouble() ||
            !ipc::integer(condition["windowSeconds"],1,86400) || !ipc::integer(condition["cooldownSeconds"],1,604800)) {
            *error=QStringLiteral("条件触发需要阈值、观察窗口、冷却时间和低于触发值的恢复阈值。");return false;
        }
    } else if(!condition.isEmpty()) { *error=QStringLiteral("非条件触发不能携带阈值规则。");return false; }
    return true;
}
bool TriggerStore::valid(const QJsonObject &root) {
    if(!keys(root,{"version","revision","triggers","routes","events"}) || root["version"]!=1 ||
        !ipc::integer(root["revision"],0,1000000000))return false;
    for(const auto &pair:{qMakePair("triggers",64),qMakePair("routes",256),qMakePair("events",1024)}) {
        if(!root[pair.first].isArray() || root[pair.first].toArray().size()>pair.second)return false;
        QSet<QString> ids;
        for(const auto &v:root[pair.first].toArray()) {
            if(!v.isObject() || !id(v.toObject()["id"]) || ids.contains(v.toObject()["id"].toString()))return false;
            ids.insert(v.toObject()["id"].toString());
        }
    }
    QSet<QString> triggers,routes;
    QHash<QString,QJsonObject> triggerRecords,routeRecords;
    for(const auto &v:root["triggers"].toArray()) {QString error;if(!validTrigger(v.toObject(),&error))return false;triggers.insert(v.toObject()["id"].toString());triggerRecords.insert(v.toObject()["id"].toString(),v.toObject());}
    for(const auto &v:root["routes"].toArray()) {
        const auto r=v.toObject();
        if(!keys(r,{"id","trigger","project","connection","object","session","state","createdAt"}) ||
            !triggers.contains(r["trigger"].toString()) || !text(r["project"],128) || !text(r["connection"],128) ||
            !text(r["object"],256) || !id(r["session"]) || !ipc::integer(r["state"],0,1) || !date(r["createdAt"]))return false;
        const auto trigger=triggerRecords.value(r["trigger"].toString());
        if(r["project"]!=trigger["project"] || r["connection"]!=trigger["connection"])return false;
        routes.insert(r["id"].toString());routeRecords.insert(r["id"].toString(),r);
    }
    for(const auto &v:root["events"].toArray()) {
        const auto e=v.toObject();
        QString error;
        auto fields=e;
        const auto delivery=fields.take("delivery");
        if(!delivery.isUndefined()) {
            const auto d=delivery.toObject();
            if(e["state"]!=3 || !text(d["detail"],1024))return false;
            if(d["state"]==int(DeliveryState::Pending)) {
                if(!keys(d,{"state","detail","attempt","nextAt","owner"}) || !ipc::integer(d["attempt"],1,3)
                   || !date(d["nextAt"]) || !id(d["owner"]) || e["snapshot"].toObject()["kind"]!=2)return false;
            } else if(!keys(d,{"state","detail"}) || !ipc::integer(d["state"],1,5))return false;
        }
        if(!keys(fields,{"id","trigger","externalId","object","prompt","fingerprint","snapshot","state","route","run","result","observation","receivedAt","updatedAt"}) ||
            !triggers.contains(e["trigger"].toString()) || !text(e["externalId"],128) || !text(e["object"],256,true) ||
            !text(e["prompt"],8192) || !text(e["fingerprint"],64) || !validTrigger(e["snapshot"].toObject(),&error) ||
            e["snapshot"].toObject()["id"]!=e["trigger"] || !ipc::integer(e["state"],0,7) ||
            !text(e["route"],128,true) || (!e["route"].toString().isEmpty()&&!routes.contains(e["route"].toString())) ||
            !text(e["run"],128,true) || (!e["run"].toString().isEmpty()&&!id(e["run"])) ||
            !text(e["result"],65536,true) || (!e["observation"].isNull() && !e["observation"].isDouble()) || !date(e["receivedAt"]) || !date(e["updatedAt"]))return false;
        const auto snapshot=e["snapshot"].toObject(),current=triggerRecords.value(e["trigger"].toString());
        for(const auto &key:{"project","binding","connection","kind"})if(snapshot[key]!=current[key])return false;
        if(!e["route"].toString().isEmpty()) {
            const auto route=routeRecords.value(e["route"].toString());
            if(route["trigger"]!=e["trigger"] || route["project"]!=snapshot["project"] || route["connection"]!=snapshot["connection"] ||
               route["object"]!=(snapshot["routeMode"]==1?e["id"]:e["object"]))return false;
        }
        if((e["state"]==2 || e["state"]==3) && (e["run"].toString().isEmpty() || e["route"].toString().isEmpty()))return false;
    }
    return true;
}
QJsonObject TriggerStore::read(QString *error) const {
    error->clear();
    if(!QDir::isAbsolutePath(m_directory) || QFileInfo(m_directory).isSymLink()) {*error=QStringLiteral("触发存储目录无效。");return {};}
    const auto path=m_directory+"/triggers.json";
    if(!QFileInfo::exists(path))return {{"version",1},{"revision",0},{"triggers",QJsonArray{}},{"routes",QJsonArray{}},{"events",QJsonArray{}}};
    QFile file(path);
    if(QFileInfo(path).isSymLink() || !file.open(QIODevice::ReadOnly) || file.size()>4*1024*1024) {*error=QStringLiteral("触发记录不可读取或超过容量，原记录保留。");return {};}
    QJsonParseError parse;const auto doc=QJsonDocument::fromJson(file.readAll(),&parse);
    if(parse.error!=QJsonParseError::NoError || !doc.isObject() || !valid(doc.object())) {*error=QStringLiteral("触发记录校验失败，已停止路由，原记录保留。");return {};}
    return doc.object();
}
bool TriggerStore::update(const std::function<bool(QJsonObject &,QString *)> &change,QString *error) {
    if(!QDir::isAbsolutePath(m_directory) || QFileInfo(m_directory).isSymLink() || !QDir().mkpath(m_directory)) {*error=QStringLiteral("触发存储目录不可写。");return false;}
    QLockFile lock(m_directory+"/triggers.lock");
    if(!lock.tryLock(0)){*error=QStringLiteral("触发配置正在更新，请稍后重试。");return false;}
    auto root=read(error);if(root.isEmpty() || !change(root,error))return false;
    if(root["revision"].toInt()>=1000000000){*error=QStringLiteral("触发修订达到上限。");return false;}
    root["revision"]=root["revision"].toInt()+1;
    if(!valid(root)){*error=QStringLiteral("触发变更校验失败，未保存。");return false;}
    const auto bytes=QJsonDocument(root).toJson(QJsonDocument::Compact);
    const auto path=m_directory+"/triggers.json";
    if(bytes.size()>4*1024*1024 || QFileInfo(path).isSymLink()) {*error=QStringLiteral("触发记录容量已满，现有事件保留。");return false;}
    QSaveFile file(path);if(!file.open(QIODevice::WriteOnly)) {*error=QStringLiteral("触发记录无法写入。");return false;}
    file.setPermissions(QFileDevice::ReadOwner|QFileDevice::WriteOwner);
    if(file.write(bytes)!=bytes.size() || !file.commit()){*error=QStringLiteral("触发记录保存失败。");return false;}
    return true;
}
}
