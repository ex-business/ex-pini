#include "conversation_image.h"
#include <QBuffer>
#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QImageReader>
#include <QSaveFile>
#include <QSet>
#include <QUrl>
#include <utility>
#ifdef Q_OS_UNIX
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace exagent {
QString imageMessageText(const QString &text)
{
    return text.trimmed().isEmpty() ? QStringLiteral("请查看所附图片。") : text.trimmed();
}

namespace {
constexpr qint64 ImageLimit = 8 * 1024 * 1024;
constexpr qint64 TotalLimit = 20 * 1024 * 1024;
constexpr int ImageCount = 8;

// 目录来自 ProjectRepository::sessionDirectory。拒绝项目、会话、附件各级重定向，
// 但允许系统本身的路径别名（如 macOS 的 /tmp）。
bool validAttachmentDirectory(const QString &directory)
{
    if (!QDir::isAbsolutePath(directory)) return false;
    QFileInfo entry(directory + "/attachments");
    for (int i = 0; i < 5; ++i) {
        if (entry.isSymLink() || (entry.exists() && !entry.isDir())) return false;
        entry = QFileInfo(entry.absolutePath());
    }
    return true;
}

QByteArray readImage(const QString &path)
{
    if (path.isEmpty() || QFileInfo(path).isSymLink() || !QFileInfo(path).isFile()) return {};
    QFile file(path);
#ifdef Q_OS_UNIX
    // 排队后文件可能已被替换，打开同一个普通文件再限量读取，禁止跟随链接。
    const int fd = ::open(QFile::encodeName(path).constData(), O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW);
    if (fd < 0) return {};
    struct stat info {};
    if (::fstat(fd, &info) || !S_ISREG(info.st_mode) ||
        !file.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
        ::close(fd);
        return {};
    }
#else
    if (!file.open(QIODevice::ReadOnly)) return {};
#endif
    const auto bytes = file.read(ImageLimit + 1);
    return bytes.size() == file.size() && bytes.size() <= ImageLimit ? bytes : QByteArray{};
}

QSize decodedSize(QByteArray bytes)
{
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::ReadOnly);
    QImageReader reader(&buffer);
    reader.setDecideFormatFromContent(true);
    if (!reader.canRead()) return {};
    const auto format = reader.format().toLower();
    if (format != "png" && format != "jpeg" && format != "webp") return {};
    const auto size = reader.size();
    if (size.isEmpty() || size.width() > 16384 || size.height() > 16384 ||
        qint64(size.width()) * size.height() > 32 * 1024 * 1024 ||
        (reader.supportsAnimation() && reader.imageCount() != 1)) return {};
    return reader.read().size() == size ? size : QSize{};
}
}

QString appendMessageImages(const QString &directory, const QVariantList &images, QVariantList &attachments,
                            QStringList &paths, bool queued)
{
    if (images.isEmpty() || images.size() > ImageCount) return QStringLiteral("每次请选择 1 至 8 张图片。");
    if (!validAttachmentDirectory(directory)) return QStringLiteral("会话附件目录无效。");
    const auto limits = QStringLiteral("含历史图片和页面截图在内，最多 8 张，单张 8 MiB，总计 20 MiB。");
    qint64 total = 0;
    QSet<QString> used;
    QStringList unique;
    // 历史选区和设计截图已经通过原有入口复核，合并时仍统一计算总量。
    for (const auto &path : std::as_const(paths)) {
        const QFileInfo file(path);
        const auto asset = file.fileName();
        const auto expected = conversationImagePath(directory, asset);
        if (expected.isEmpty() || !file.isFile() || file.isSymLink() ||
            file.canonicalFilePath() != QFileInfo(expected).canonicalFilePath())
            return QStringLiteral("会话图片已变化，请重新选择。");
        if (used.contains(asset)) continue;
        if (file.size() <= 0 || file.size() > ImageLimit) return limits;
        total += file.size();
        used.insert(asset);
        unique.append(path);
    }
    QSet<QString> attached;
    for (const auto &v : std::as_const(attachments)) attached.insert(v.toMap()["asset"].toString());
    for (const auto &value : images) {
        const auto item = value.toMap();
        const auto name = item.value("name").toString().trimmed();
        if (name.isEmpty() || name.size() > 255 || name.contains('/') || name.contains('\\') ||
            name.contains(QChar::Null) || name.contains('\r') || name.contains('\n'))
            return QStringLiteral("图片名称无效，请重新选择。");
        const auto asset = item.value("asset").toString();
        if (!queued && item.value("bytes").metaType().id() != QMetaType::QByteArray)
            return QStringLiteral("请重新选择或粘贴图片。");
        const auto bytes = queued ? readImage(conversationImagePath(directory, asset)) : item.value("bytes").toByteArray();
        if (queued && bytes.isEmpty()) return QStringLiteral("队列图片缺失、损坏或超限，已暂停发送。");
        if (bytes.isEmpty() || bytes.size() > ImageLimit) return limits;
        const auto digest = QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
        if (queued && digest != asset) return QStringLiteral("队列图片已变化，已暂停发送。");
        if (attached.contains(digest)) continue;
        const auto path = conversationImagePath(directory, digest);
        if (QFileInfo(path).isSymLink() || (QFileInfo(path).exists() && !QFileInfo(path).isFile()))
            return QStringLiteral("会话图片保存路径无效。");
        if (!used.contains(digest)) {
            used.insert(digest);
            unique.append(path);
            total += bytes.size();
        }
        if (unique.size() > ImageCount || total > TotalLimit) return limits;
        const auto size = decodedSize(bytes);
        if (size.isEmpty()) return QStringLiteral("请使用内容完整、尺寸有效的单帧 PNG、JPEG 或 WebP 图片。");
        if (queued) {
            // 不信任历史中的 URL，重新依据当前会话的目录和摘要生成。
            attachments.append(QVariantMap{{"asset", digest}, {"name", name}, {"kind", 1},
                {"url", QUrl::fromLocalFile(path).toString()}, {"width", size.width()}, {"height", size.height()}});
        } else {
            auto image = storeConversationImage(bytes, directory, name);
            if (!image.error.isEmpty()) return image.error;
            image.attachment.insert("kind", 1);
            attachments.append(image.attachment);
        }
        attached.insert(digest);
    }
    if (unique.size() > ImageCount || total > TotalLimit) return limits;
    paths = unique;
    return {};
}

ImageImport importConversationImage(const QString &source, const QString &directory, const QString &name)
{
    constexpr qint64 limit = 20 * 1024 * 1024;
    QFile input(source);
    if (!QFileInfo(source).isFile() || !input.open(QIODevice::ReadOnly) || input.size() > limit)
        return {{}, QStringLiteral("图片无法读取或超过 20 MiB。")};
    QByteArray bytes = input.read(limit + 1);
    if (bytes.size() != input.size() || bytes.size() > limit) return {{}, QStringLiteral("读取期间图片大小发生变化。")};
    return storeConversationImage(std::move(bytes), directory, name);
}

ImageImport storeConversationImage(QByteArray bytes, const QString &directory, const QString &name)
{
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::ReadOnly);
    QImageReader reader(&buffer);
    const auto size = reader.size();
    if (!reader.canRead() || size.isEmpty() || size.width() > 16384 || size.height() > 16384
        || qint64(size.width()) * size.height() > 32 * 1024 * 1024)
        return {{}, QStringLiteral("不支持该图片格式或像素尺寸。")};
    const auto key = QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
    const auto path = conversationImagePath(directory, key);
    if (!QDir().mkpath(QFileInfo(path).absolutePath())) return {{}, QStringLiteral("无法创建会话附件目录。")};
    // 原子发布，重试可以覆盖相同摘要的完整字节；未写完的图片不会出现在时间线里。
    QSaveFile output(path);
    if (!output.open(QIODevice::WriteOnly)) return {{}, QStringLiteral("无法保存图片。")};
    output.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    if (output.write(bytes) != bytes.size() || !output.commit()) return {{}, QStringLiteral("图片写入失败。")};
    return {{{"asset", key}, {"url", QUrl::fromLocalFile(path).toString()}, {"name", name},
             {"width", size.width()}, {"height", size.height()}}, {}};
}
}
