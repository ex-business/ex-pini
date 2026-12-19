#include "conversation_image.h"
#include <QDir>
#include <QRegularExpression>

namespace exagent {
QString conversationImagePath(const QString &directory, const QString &asset)
{
    static const QRegularExpression safe(QStringLiteral("^[0-9a-f]{64}$"));
    if (!safe.match(asset).hasMatch()) return {};
    return QDir(directory).filePath("attachments/" + asset);
}

}
