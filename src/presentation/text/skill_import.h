#pragma once
#include <QFile>
#include <QFileInfo>
#include <QDir>
#include <QUrl>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>
namespace exagent {
class SkillImport final : public QObject {
    Q_OBJECT
    QML_NAMED_ELEMENT(SkillImport)
    QML_SINGLETON
public:
    explicit SkillImport(QObject *parent=nullptr):QObject(parent){}
    // 原生文件选择只在桌面读文本；路径、脚本、同目录附件都不送入运行时。
    Q_INVOKABLE QVariantMap preview(const QUrl &url) const {
        QFileInfo info(url.toLocalFile());
        QFile file(info.filePath());
        if (!url.isLocalFile() || !url.host().isEmpty() || info.isSymLink() || !info.isFile()
            || info.fileName().compare("SKILL.md",Qt::CaseInsensitive)!=0 || info.size()>65536 || !file.open(QIODevice::ReadOnly))
            return {{"error",QStringLiteral("请选择可读且不超过 64 KiB 的 SKILL.md 文件。")}};
        const auto data=file.read(65537);
        if (file.error()!=QFile::NoError || data.size()>65536 || !data.isValidUtf8() || data.contains('\0') || data.trimmed().isEmpty())
            return {{"error",QStringLiteral("请使用非空 UTF-8 技能正文。")}};
        return {{"id",info.dir().dirName()},{"text",QString::fromUtf8(data)}};
    }
};
}
