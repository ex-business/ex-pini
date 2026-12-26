#pragma once
#include <QVariantMap>

namespace exagent {
struct ImageImport {
    QVariantMap attachment;
    QString error;
};
// 存储完整图像，展示尺寸由 Qt 委托决定；摘要文件名使相同内容可安全复用。
ImageImport importConversationImage(const QString &source, const QString &directory, const QString &name);
ImageImport storeConversationImage(QByteArray bytes, const QString &directory, const QString &name);
QString conversationImagePath(const QString &directory, const QString &asset);
// 桌面仅接收显式图片字节。恢复队首时仅允许读取本会话已归档的摘要。
QString appendMessageImages(const QString &directory, const QVariantList &images, QVariantList &attachments,
                            QStringList &paths, bool queued = false);
QString imageMessageText(const QString &text);
}
