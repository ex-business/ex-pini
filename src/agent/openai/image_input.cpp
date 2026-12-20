#include "image_input.h"
#include <QFile>
#include "runtime/peer.h"
#include <QFileInfo>
#include <QProcess>
#include <QJsonObject>
#ifdef Q_OS_UNIX
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif
namespace exagent::openai {
bool imageInput(const QJsonArray &paths,QJsonArray &content,QString &error) {
    if(paths.size()>8){error=QStringLiteral("图片最多8张。");return false;}
    qint64 total=0;
    QJsonArray images;
    for(const auto &entry:paths){
        const QString path=entry.toString();QFile file(path);
        if(!entry.isString() || !QFileInfo(path).isAbsolute()) {error=QStringLiteral("图片附件路径无效。");return false;}
#ifdef Q_OS_UNIX
        // 非阻塞打开后核实同一fd为普通文件，FIFO/设备不能阻塞运行事件循环。
        const int fd=::open(QFile::encodeName(path).constData(),O_RDONLY|O_CLOEXEC|O_NONBLOCK|O_NOFOLLOW);
        struct stat info{};
        if(fd<0){error=QStringLiteral("图片附件不可读取。");return false;}
        if(::fstat(fd,&info)!=0 || !S_ISREG(info.st_mode) || !file.open(fd,QIODevice::ReadOnly,QFileDevice::AutoCloseHandle)){
            ::close(fd);error=QStringLiteral("图片附件必须是普通文件。");return false;
        }
#else
        if(!QFileInfo(path).isFile() || !file.open(QIODevice::ReadOnly)){error=QStringLiteral("图片附件不可读取。");return false;}
#endif
        const auto bytes=file.read(8*1024*1024+1);total+=bytes.size();
        if(bytes.isEmpty() || bytes.size()>8*1024*1024 || total>20*1024*1024){error=QStringLiteral("图片单张限8MiB，总计限20MiB。");return false;}
        // 图片能力单独部署。缺少检查器时拒绝附件，不能回退到根据文件名推断类型。
        QProcess probe;
        probe.start(runtime::peer("pini-image-probe"), QStringList{});
        if (!probe.waitForStarted(2000) || probe.write(bytes)!=bytes.size()) {
            error=QStringLiteral("图片检查程序不可用。");return false;
        }
        probe.closeWriteChannel();
        if (!probe.waitForFinished(5000) || probe.exitStatus()!=QProcess::NormalExit || probe.exitCode()!=0) {
            error=probe.exitStatus()==QProcess::NormalExit && probe.exitCode()==3
                ? QStringLiteral("API图片仅支持PNG、JPEG、WebP。") : QStringLiteral("图片格式损坏或尺寸过大。");
            return false;
        }
        const auto format=probe.readAllStandardOutput();
        if (format!="png" && format!="jpeg" && format!="webp") {
            error=QStringLiteral("图片格式损坏或尺寸过大。");return false;
        }
        const auto mime=QStringLiteral("image/")+QString::fromLatin1(format);
        images.append(QJsonObject{{"type","input_image"},{"image_url","data:"+mime+";base64,"+QString::fromLatin1(bytes.toBase64())},{"detail","auto"}});
    }
    for(const auto &image:images)content.append(image);
    return true;
}
}
