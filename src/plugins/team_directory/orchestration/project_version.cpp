#include "project_version.h"
#include "requirement_flow.h"
#include <QTextDocument>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QLockFile>
#include <QSaveFile>
#include <QSet>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
constexpr qint64 MaxBytes = 2 * 1024 * 1024;
bool text(const QJsonValue &v, int max, bool empty=false) {
    return v.isString() && (empty || !v.toString().trimmed().isEmpty()) && v.toString().size()<=max && !v.toString().contains(QChar::Null);
}
bool number(const QJsonValue &v,int lo,int hi) { return v.isDouble() && v.toDouble()==v.toInt(-1) && v.toInt()>=lo && v.toInt()<=hi; }
bool uuid(const QJsonValue &v) { return v.isString() && !QUuid(v.toString()).isNull() && QUuid(v.toString()).toString(QUuid::WithoutBraces)==v.toString(); }
bool fields(const QJsonObject &o,const QSet<QString> &keys) { if(o.size()!=keys.size())return false;for(auto i=o.begin();i!=o.end();++i)if(!keys.contains(i.key()))return false;return true; }
QJsonObject find(const QJsonObject &root,const QString &key,const QString &id) { for(const auto &v:root[key].toArray())if(v.toObject()["id"]==id)return v.toObject();return {}; }
QString now() { return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs); }
QString digest(const QString &text) { return QString::fromLatin1(QCryptographicHash::hash(text.toUtf8(),QCryptographicHash::Sha256).toHex()); }
bool valid(const QJsonObject &root) {
    if(!fields(root,{"version","releases","annotations"}) || root["version"]!=1 || !root["releases"].isArray() || root["releases"].toArray().size()>256 || !root["annotations"].isArray() || root["annotations"].toArray().size()>1024)return false;
    QSet<QString> ids,names;
    for(const auto &v:root["releases"].toArray()) {
        const auto a=v.toObject();
        if(!fields(a,{"id","project","revision","name","goal","state","requirements","createdAt","updatedAt"}) || !uuid(a["id"]) || ids.contains(a["id"].toString()) || !text(a["project"],128) || !number(a["revision"],1,1000000) || !text(a["name"],80) || !text(a["goal"],2048) || !number(a["state"],0,2) || !a["requirements"].isArray() || a["requirements"].toArray().size()>64 || (a["state"]!=0 && a["requirements"].toArray().isEmpty()))return false;
        const auto name=a["project"].toString()+":"+a["name"].toString().trimmed().toCaseFolded();if(names.contains(name))return false;names.insert(name);ids.insert(a["id"].toString());
        for(const auto &k:{"createdAt","updatedAt"})if(!QDateTime::fromString(a[k].toString(),Qt::ISODateWithMs).isValid())return false;
        QSet<QString> refs;
        for(const auto &ref:a["requirements"].toArray()) {const auto o=ref.toObject();if(!fields(o,{"id","revision"}) || !uuid(o["id"]) || refs.contains(o["id"].toString()) || !number(o["revision"],1,64))return false;refs.insert(o["id"].toString());}
    }
    QSet<QString> comments;
    for(const auto &v:root["annotations"].toArray()) {
        const auto a=v.toObject();
        if(!fields(a,{"id","release","task","digest","quote","text","createdAt"}) || !uuid(a["id"]) || comments.contains(a["id"].toString()) || !ids.contains(a["release"].toString()) || !uuid(a["task"]) || !text(a["digest"],64) || a["digest"].toString().size()!=64 || !text(a["quote"],1000,true) || !text(a["text"],2000) || !QDateTime::fromString(a["createdAt"].toString(),Qt::ISODateWithMs).isValid())return false;
        comments.insert(a["id"].toString());
    }
    return true;
}
bool safe(const QString &directory) { return QDir::isAbsolutePath(directory) && !QFileInfo(directory).isSymLink() && !QFileInfo(QDir(directory).filePath("versions.json")).isSymLink(); }
bool refsValid(const QJsonArray &refs,const QString &project,const QJsonObject &runtime) {
    for(const auto &v:refs) {const auto ref=v.toObject();const auto requirement=find(runtime,"requirements",ref["id"].toString());if(requirement["project"]!=project || ref["revision"].toInt()<1 || ref["revision"].toInt()>requirement["versions"].toArray().size())return false;}
    return true;
}
}
ProjectVersionRepository::ProjectVersionRepository(QString directory):m_directory(std::move(directory)) {}
QJsonObject ProjectVersionRepository::read(QString *error) const {
    error->clear();
    if(!safe(m_directory)){*error=QStringLiteral("版本存储路径无效。");return {};}
    const auto path=QDir(m_directory).filePath("versions.json");
    if(!QFileInfo::exists(path))return {{"version",1},{"releases",QJsonArray{}},{"annotations",QJsonArray{}}};
    QFile file(path);if(!file.open(QIODevice::ReadOnly)){*error=QStringLiteral("版本看板存储不可读取。");return {};}
    const auto bytes=file.read(MaxBytes+1);QJsonParseError parse;const auto doc=QJsonDocument::fromJson(bytes,&parse);
    if(bytes.size()>MaxBytes || file.error()!=QFileDevice::NoError || parse.error!=QJsonParseError::NoError || !doc.isObject() || !valid(doc.object())){*error=QStringLiteral("版本看板存储损坏，已保留原文件。");return {};}
    return doc.object();
}
bool ProjectVersionRepository::write(const QJsonObject &root,QString *error) const {
    const auto bytes=QJsonDocument(root).toJson(QJsonDocument::Compact);
    if(!valid(root) || bytes.size()>MaxBytes){*error=QStringLiteral("版本内容无效或容量已满。");return false;}
    QSaveFile f(QDir(m_directory).filePath("versions.json"));f.setDirectWriteFallback(false);
    if(!f.open(QIODevice::WriteOnly) || !f.setPermissions(QFile::ReadOwner|QFile::WriteOwner) || f.write(bytes)!=bytes.size() || !f.commit()){*error=QStringLiteral("版本看板保存失败。");return false;}return true;
}
QString ProjectVersionRepository::save(const QJsonObject &input,const QJsonObject &runtime,QString *error) {
    error->clear();
    if(!fields(input,{"id","project","revision","name","goal","state","requirements"}) || !safe(m_directory) || !QDir().mkpath(m_directory)){*error=QStringLiteral("版本保存参数无效。");return {};}
    QLockFile lock(QDir(m_directory).filePath("versions.lock"));if(!lock.tryLock(0)){*error=QStringLiteral("版本看板正在更新，请稍后重试。");return {};}
    auto root=read(error);if(root.isEmpty())return {};
    const auto id=input["id"].toString().isEmpty()?QUuid::createUuid().toString(QUuid::WithoutBraces):input["id"].toString();
    const auto before=find(root,"releases",id);
    if(!number(input["revision"],0,999999) || input["revision"].toInt()!=before["revision"].toInt() || (!before.isEmpty() && input["project"]!=before["project"])) {*error=QStringLiteral("交付版本已变化，请重新打开后编辑。");return {};}
    if(!input["requirements"].isArray() || !refsValid(input["requirements"].toArray(),input["project"].toString(),runtime)) {*error=QStringLiteral("版本需求必须属于当前项目且修订存在。");return {};}
    const int state=input["state"].toInt(-1), prior=before["state"].toInt();
    // 已提交版本冻结目标与需求范围；交付操作只确认结果，不触发任务、审批或重复执行。
    if((state==2 && (before.isEmpty() || prior==0)) || (!before.isEmpty() && (prior>state || (prior>0 && (before["name"]!=input["name"] || before["goal"]!=input["goal"] || before["requirements"]!=input["requirements"]))))) {*error=QStringLiteral("已提交版本范围冻结，请新建交付版本。");return {};}
    if(state==2) {
        for(const auto &v:input["requirements"].toArray()) {
            const auto ref=v.toObject();bool accepted=false;
            for(const auto &f:runtime["requirementFlows"].toArray()) {const auto flow=f.toObject();if(flow["requirement"]==ref["id"] && flow["revision"]==ref["revision"] && flow["state"]==4)accepted=true;}
            if(!accepted){*error=QStringLiteral("所有关联需求完成验收后才能标记版本交付。");return {};}
        }
    }
    QJsonObject record=input;record["id"]=id;record["revision"]=before["revision"].toInt()+1;record["createdAt"]=before.isEmpty()?now():before["createdAt"];record["updatedAt"]=now();
    auto rows=root["releases"].toArray();bool replaced=false;for(qsizetype i=0;i<rows.size();++i)if(rows[i].toObject()["id"]==id){rows[i]=record;replaced=true;break;}if(!replaced)rows.append(record);root["releases"]=rows;
    if(!write(root,error))return {};return id;
}
bool ProjectVersionRepository::annotate(const QJsonObject &input,const QJsonObject &runtime,QString *error) {
    error->clear();if(!fields(input,{"release","task","digest","quote","text"}) || !safe(m_directory) || !QDir().mkpath(m_directory)){*error=QStringLiteral("文档批注参数无效。");return false;}
    QLockFile lock(QDir(m_directory).filePath("versions.lock"));if(!lock.tryLock(0)){*error=QStringLiteral("版本看板正在更新，请稍后重试。");return false;}
    auto root=read(error);if(root.isEmpty())return false;
    const auto release=find(root,"releases",input["release"].toString()),task=find(runtime,"tasks",input["task"].toString());
    QSet<QString> workflows;
    for(const auto &v:release["requirements"].toArray()) {const auto ref=v.toObject();
        for(const auto &v:runtime["requirementFlows"].toArray()) {const auto f=v.toObject();if(f["requirement"]!=ref["id"] || f["revision"]!=ref["revision"])continue;for(const auto &w:requirementFlowWorkflows(f))workflows.insert(w.toString());}
        for(const auto &v:runtime["projectTasks"].toArray()){const auto t=v.toObject();if(t["requirement"]==ref["id"] && t["requirementVersion"]==ref["revision"])for(const auto &w:t["workflows"].toArray())workflows.insert(w.toString());}
    }
    const auto source=task["result"].toString();
    // 富文本选择返回显示文字；同时接受原文和同一 Markdown 的显示文本。
    QTextDocument plain;plain.setMarkdown(source);
    if(release.isEmpty() || task.isEmpty() || task["project"]!=release["project"] || !workflows.contains(task["workflow"].toString()) || source.isEmpty() || task["state"]!=4 || input["digest"]!=digest(source) || !input["quote"].isString() || (!input["quote"].toString().isEmpty() && !source.contains(input["quote"].toString()) && !plain.toPlainText().contains(input["quote"].toString()))) {*error=QStringLiteral("文档版本已变化或不属于此版本，请重新打开成果后批注。");return false;}
    auto comment=input;comment["id"]=QUuid::createUuid().toString(QUuid::WithoutBraces);comment["createdAt"]=now();auto comments=root["annotations"].toArray();comments.append(comment);root["annotations"]=comments;return write(root,error);
}
}
