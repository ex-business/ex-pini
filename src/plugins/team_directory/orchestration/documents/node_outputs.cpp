#include "node_outputs.h"
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>
#include <QLockFile>
#ifdef Q_OS_UNIX
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#endif
#include <QSet>
#include <QUrl>
#include <QUuid>
namespace exagent::teams::orchestration {
namespace {
constexpr qint64 MaxFile=16*1024*1024;
QString hash(const QByteArray &b){return QString::fromLatin1(QCryptographicHash::hash(b,QCryptographicHash::Sha256).toHex());}
bool safeDir(const QString &root,const QString &task,const QString &digest) {return QDir::isAbsolutePath(root) && !QFileInfo(root).isSymLink() && !QUuid(task).isNull() && QRegularExpression("^[0-9a-f]{64}$").match(digest).hasMatch() && !QFileInfo(root+"/outputs").isSymLink() && !QFileInfo(root+"/outputs/"+task).isSymLink() && !QFileInfo(root+"/outputs/"+task+"/"+digest).isSymLink();}
bool save(const QString &path,const QByteArray &bytes){if(QFileInfo(path).isSymLink())return false;QSaveFile f(path);f.setDirectWriteFallback(false);return f.open(QIODevice::WriteOnly) && f.setPermissions(QFile::ReadOwner|QFile::WriteOwner) && f.write(bytes)==bytes.size() && f.commit();}
}
QJsonObject nodeOutputs(const QString &root,const QString &task,const QString &digest) {
    if(!safeDir(root,task,digest))return {};
    const auto path=root+"/outputs/"+task+"/"+digest+"/manifest.json";
    if(QFileInfo(path).isSymLink())return {};QFile f(path);if(!f.open(QIODevice::ReadOnly) || f.size()>65536)return {};
    const auto doc=QJsonDocument::fromJson(f.readAll());const auto o=doc.object();if(o["version"]!=1 || o["task"]!=task || o["digest"]!=digest || !o["items"].isArray() || o["items"].toArray().size()>32)return {};
    // 读回只返回本目录内存在的普通文件，不能由损坏清单注入外部URL或路径。
    QJsonArray items;
    for(const auto &v:o["items"].toArray()){auto a=v.toObject();const auto name=a["file"].toString();if(name.isEmpty() || name.contains('/') || name.contains('\\') || name=="." || name=="..")return {};const auto file=QFileInfo(QFileInfo(path).dir().filePath(name));if(!file.isFile() || file.isSymLink() || file.size()!=a["bytes"].toInteger(-1) || !QRegularExpression("^[0-9a-f]{64}$").match(a["sha256"].toString()).hasMatch())return {};a["url"]=QUrl::fromLocalFile(file.absoluteFilePath()).toString();items.append(a);}
    auto out=o;out["items"]=items;return out;
}
QJsonObject publishNodeOutputs(const QString &root,const QJsonObject &task,const QString &workspace,QString *error,bool &reused) {
    reused = false;
    const auto source=task["result"].toString();const auto digest=hash(source.toUtf8());const auto id=task["id"].toString();
    if(task["state"]!=4 || source.isEmpty())return {};
    if(!safeDir(root,id,digest)){*error=QStringLiteral("节点产物目录无效。");return {};}
    if(!QDir().mkpath(root+"/outputs/"+id)){*error=QStringLiteral("无法创建节点产物目录。");return {};}
    QLockFile lock(root+"/outputs/"+id+"/publish.lock");if(!lock.tryLock(0)){*error=QStringLiteral("节点产物正在发布，请稍后重试。");return {};}
    const auto previous=nodeOutputs(root,id,digest);if (!previous.isEmpty()) {
        // 只有锁内确认同一摘要的产物可读，才允许跳过桌面刷新。
        reused = true;
        return previous;
    }
    const auto directory=root+"/outputs/"+id+"/"+digest;
    if(!QDir().mkpath(directory)){*error=QStringLiteral("无法创建节点产物目录。");return {};}
    QString body=source;const auto json=QJsonDocument::fromJson(source.toUtf8());
    if(json.isObject()) {const auto object=json.object();if(object["summary"].isString())body=object["summary"].toString();else if(object["tasks"].isArray()){body=QStringLiteral("# 任务拆解\n\n");for(const auto &v:object["tasks"].toArray()){const auto t=v.toObject();body+="## "+t["title"].toString()+"\n\n"+t["prompt"].toString()+"\n\n";}}}
    const auto key=task["plan"].toObject()["key"].toString();
    const auto role=task["outputRole"].toString();
    const QString title=key=="analysis" || role.contains(QStringLiteral("需求分析"))?QStringLiteral("需求文档"):key=="decomposition"?QStringLiteral("任务拆解"):task["kind"]==2?QStringLiteral("评审报告"):key=="validation" || role.contains(QStringLiteral("测试"))?QStringLiteral("验证报告"):key=="development" || role.contains(QStringLiteral("开发"))?QStringLiteral("实现说明"):role.contains("UI",Qt::CaseInsensitive) || role.contains(QStringLiteral("设计"))?QStringLiteral("设计交付说明"):QStringLiteral("节点交付说明");
    QJsonArray items,missing; qint64 totalBytes=0;
    auto add=[&](const QString &file,const QString &label,int kind,const QByteArray &bytes){
        if(items.size()>=32 || bytes.isEmpty() || bytes.size()>MaxFile || totalBytes+bytes.size()>64*1024*1024 || !save(QDir(directory).filePath(file),bytes))return false;
        totalBytes+=bytes.size();
        items.append(QJsonObject{{"file",file},{"title",label},{"kind",kind},{"bytes",bytes.size()},{"sha256",hash(bytes)}});return true;
    };
    if(!add(title+".md",title,0,body.toUtf8()) || !add("source.txt",QStringLiteral("原始成果"),0,source.toUtf8())){*error=QStringLiteral("节点文档保存失败。");return {};}
    // Mermaid 源码独立落盘，普通长代码仍保留在文档；不从描述虚构流程图。
    auto diagrams=QRegularExpression("```mermaid[^\\n]*\\n([\\s\\S]*?)\\n```",QRegularExpression::CaseInsensitiveOption).globalMatch(body);int diagram=0;
    while(diagrams.hasNext() && diagram<8){const auto match=diagrams.next();++diagram;if(!add(QString("diagram-%1.mmd").arg(diagram),QStringLiteral("流程图")+QString::number(diagram),1,match.captured(1).toUtf8())){*error=QStringLiteral("流程图产物保存失败。");return {};}}
    const auto base=QFileInfo(workspace).canonicalFilePath();
    auto links=QRegularExpression("!?\\[([^\\]\\n]{0,120})\\]\\(([^)\\n]{1,1024})\\)").globalMatch(body);int count=0;
    while(links.hasNext() && count<24 && items.size()<32){const auto m=links.next();const auto target=m.captured(2);const QUrl url(target);if(!url.scheme().isEmpty() || target.startsWith('#'))continue;++count;
        // 行号和查询参数属于引用，不能作为文件名。路径解码后仍须经过原有工作区边界校验。
        const auto path = url.path(QUrl::FullyDecoded);
        if (!url.isValid() || !url.authority().isEmpty() || path.isEmpty() || path.contains(QChar::Null)
            || path.contains('\\') || path.split('/').contains("..")
            || path.split('/').contains(".pini",Qt::CaseInsensitive)) {missing.append(target);continue;}
        const QFileInfo file(QDir(workspace).filePath(path));const auto canonical=file.canonicalFilePath();const auto suffix=file.suffix().toLower();
        const QSet<QString> allowed{"md","txt","json","yaml","yml","toml","mmd","svg","png","jpg","jpeg","webp","pdf","fig","go","c","cpp","h","hpp","js","mjs","ts","tsx","qml","css","html","py","sh","csv"};
        // macOS 默认卷不区分大小写，链接经过中间目录时还须复核真实目标。
        const auto parts=canonical.mid(base.size()+1).split('/');
        if(base.isEmpty() || !canonical.startsWith(base+'/')
            || parts.contains(".git",Qt::CaseInsensitive) || parts.contains(".pini",Qt::CaseInsensitive)
            || file.isSymLink() || !file.isFile() || file.size()>MaxFile || !allowed.contains(suffix)){missing.append(target);continue;}
        QFile input(canonical);if(!input.open(QIODevice::ReadOnly)){missing.append(target);continue;}
        // 打开后校验FD和路径身份；并发替换或路径逃逸时拒绝收集，不仅依赖打开前的canonical检查。
        auto stable=[&] {
            if(QFileInfo(workspace).canonicalFilePath()!=base || QFileInfo(canonical).canonicalFilePath()!=canonical)return false;
#ifdef Q_OS_UNIX
            struct stat opened{},current{};
            if(::fstat(input.handle(),&opened)!=0 || ::lstat(QFile::encodeName(canonical).constData(),&current)!=0 || !S_ISREG(opened.st_mode) || !S_ISREG(current.st_mode) || opened.st_dev!=current.st_dev || opened.st_ino!=current.st_ino || opened.st_size!=current.st_size)return false;
#ifdef Q_OS_MACOS
            char actual[4096]{};if(fcntl(input.handle(),F_GETPATH,actual)!=0 || QFileInfo(QString::fromUtf8(actual)).canonicalFilePath()!=canonical)return false;
#endif
#endif
            return true;
        };
        if(!stable()){missing.append(target);continue;}const auto bytes=input.read(MaxFile+1);
        if(!stable()){missing.append(target);continue;}
        const auto name=QString("artifact-%1.%2").arg(count).arg(suffix);
        if(bytes.isEmpty() || bytes.size()>MaxFile || !add(name,m.captured(1).isEmpty()?file.fileName():m.captured(1),2,bytes)){missing.append(target);continue;}
    }
    QJsonObject manifest{{"version",1},{"task",id},{"digest",digest},{"employee",task["executionSnapshot"].toObject()["member"]},{"role",role},{"items",items},{"missing",missing}};
    if(!save(QDir(directory).filePath("manifest.json"),QJsonDocument(manifest).toJson(QJsonDocument::Compact))){*error=QStringLiteral("节点产物索引保存失败。");return {};}
    return nodeOutputs(root,id,digest);
}
}
