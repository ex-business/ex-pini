#include "chat_image_drafts.h"

#include <QBuffer>
#include <QClipboard>
#include <QFile>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QGuiApplication>
#include <QImageReader>
#include <QMimeData>
#include <QPainter>
#include <QtConcurrentRun>
#ifdef Q_OS_UNIX
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace exagent {
namespace {
constexpr qint64 MiB = 1024 * 1024;
constexpr int PerDraft = 8;
constexpr qint64 FileLimit = 8 * MiB;
constexpr qint64 DraftLimit = 20 * MiB;
constexpr qint64 CacheLimit = 64 * MiB;
constexpr qint64 InputLimit = 128 * MiB;
constexpr int MaxJobs = 16;
constexpr int MaxPictures = 64;
constexpr int MaxDrafts = 96;

struct Result {
    QByteArray bytes;
    QString name, preview, error;
};
Result failure(const QString &message) { return {{}, {}, {}, message}; }

bool safeSize(const QSize &size)
{
    return !size.isEmpty() && size.width() <= 16384 && size.height() <= 16384
        && qint64(size.width()) * size.height() <= 32 * MiB;
}

// 只根据剪贴板格式和本地文件后缀提示能否粘贴，实际内容仅在用户粘贴时读取。
bool imageFile(const QUrl &url)
{
    if (!url.isLocalFile()) return false;
    const auto suffix = url.fileName().section('.', -1).toLower();
    return suffix == "png" || suffix == "jpg" || suffix == "jpeg" || suffix == "webp";
}
QString encodedType(const QMimeData *mime)
{
    for (const auto &type : {QStringLiteral("image/png"), QStringLiteral("image/jpeg"), QStringLiteral("image/webp")})
        if (mime->hasFormat(type)) return type;
    return {};
}

// 不接受网络路径、文件别名或软链接。Unix 在打开后再次检查同一文件描述符，避免路径被换成管道或设备。
QString readFile(const QUrl &url, QByteArray &bytes)
{
    const auto path = url.toLocalFile();
    const QFileInfo info(path);
    if (!url.isValid() || !url.isLocalFile() || !url.host().isEmpty() || url.hasQuery() || url.hasFragment()
        || path.contains(QChar::Null) || path.startsWith("//") || !info.isAbsolute()
        || info.isSymLink() || info.isAlias() || info.isShortcut() || info.isJunction() || !info.isFile())
        return QStringLiteral("请选择本机普通图片文件，不支持链接或别名。");
    QFile file(path);
#ifdef Q_OS_UNIX
    const int fd = ::open(QFile::encodeName(path).constData(), O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW);
    if (fd < 0) return QStringLiteral("无法打开所选图片。");
    struct stat status{};
    if (::fstat(fd, &status) != 0 || !S_ISREG(status.st_mode)
        || !file.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
        ::close(fd);
        return QStringLiteral("请选择可读的普通图片文件。");
    }
#else
    if (!file.open(QIODevice::ReadOnly)) return QStringLiteral("无法打开所选图片。");
#endif
    const auto size = file.size();
    if (size <= 0 || size > FileLimit) return QStringLiteral("图片不能为空，单张不能超过 8 MiB。");
    bytes = file.read(FileLimit + 1);
    if (file.error() != QFile::NoError || bytes.size() != size)
        return QStringLiteral("图片未读取完整，请重新选择。");
    return {};
}

// 位图编码时就限制输出，避免为无法发送的超大 PNG 构造整份压缩数据。
class PngBuffer final : public QBuffer {
public:
    using QBuffer::QBuffer;
protected:
    qint64 writeData(const char *data, qint64 count) override {
        if (pos() + count > FileLimit) return -1;
        return QBuffer::writeData(data, count);
    }
};

Result prepare(const QUrl &url, QImage image, QByteArray bytes)
{
    QString name;
    if (!url.isEmpty()) {
        const auto error = readFile(url, bytes);
        if (!error.isEmpty()) return failure(error);
        name = QFileInfo(url.toLocalFile()).fileName();
    }
    if (image.isNull()) {
        // 按文件头限定解码器，避免文本、SVG 或改名后的其他文件进入通用预览链路。
        QByteArray format;
        if (bytes.startsWith("\x89PNG\r\n\x1a\n")) format = "png";
        else if (bytes.startsWith("\xff\xd8\xff")) format = "jpeg";
        else if (bytes.startsWith("RIFF") && bytes.mid(8, 4) == "WEBP") format = "webp";
        else return failure(QStringLiteral("只支持 PNG、JPEG 或 WebP 图片。"));
        if (!QImageReader::supportedImageFormats().contains(format))
            return failure(QStringLiteral("当前客户端缺少 %1 图片解码器，请改用其他格式。")
                               .arg(QString::fromLatin1(format).toUpper()));
        QBuffer input(&bytes);
        input.open(QIODevice::ReadOnly);
        QImageReader reader(&input, format);
        reader.setAutoDetectImageFormat(false);
        reader.setAutoTransform(true);
        if (!reader.canRead() || !safeSize(reader.size()))
            return failure(QStringLiteral("图片损坏或尺寸过大，单边最多 16384 像素，总计最多 33554432 像素。"));
        if (reader.supportsAnimation() && reader.imageCount() != 1)
            return failure(QStringLiteral("请使用单帧静态图片。"));
        image = reader.read();
        if (image.isNull() || !safeSize(image.size())) return failure(QStringLiteral("图片解码失败，请换一张图片。"));
        if (name.isEmpty()) name = QStringLiteral("剪贴板.") + QString::fromLatin1(format);
    } else {
        PngBuffer buffer(&bytes);
        if (!buffer.open(QIODevice::WriteOnly) || !image.save(&buffer, "PNG"))
            return failure(QStringLiteral("剪贴板图片编码失败或超过 8 MiB。"));
        name = QStringLiteral("剪贴板.png");
    }
    if (bytes.isEmpty() || bytes.size() > FileLimit) return failure(QStringLiteral("单张图片不能超过 8 MiB。"));

    // 预览重新绘制到小画布，不把原图、路径或原文件的元数据交给消息列表。
    const auto size = image.size().scaled(128, 128, Qt::KeepAspectRatio).expandedTo(QSize(1, 1));
    QImage thumbnail(size, QImage::Format_ARGB32_Premultiplied);
    thumbnail.fill(Qt::transparent);
    QPainter painter(&thumbnail);
    painter.setRenderHint(QPainter::SmoothPixmapTransform);
    painter.drawImage(thumbnail.rect(), image);
    painter.end();
    QByteArray small;
    QBuffer preview(&small);
    if (!preview.open(QIODevice::WriteOnly) || !thumbnail.save(&preview, "PNG"))
        return failure(QStringLiteral("图片缩略图生成失败。"));
    return {bytes, name, QString::fromLatin1("data:image/png;base64," + small.toBase64()), {}};
}
}

ChatImageDrafts::ChatImageDrafts(QObject *parent) : QObject(parent)
{
    // 串行解码限制峰值内存，按选择顺序追加，不阻塞聊天和其他后台工作。
    m_pool.setMaxThreadCount(1);
    connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this, &ChatImageDrafts::canPasteChanged);
}

bool ChatImageDrafts::canPaste() const
{
    const auto *mime = QGuiApplication::clipboard()->mimeData();
    if (!mime) return false;
    if (mime->hasUrls()) {
        for (const auto &url : mime->urls())
            if (imageFile(url)) return true;
    }
    return mime->hasImage() || !encodedType(mime).isEmpty();
}

bool ChatImageDrafts::paste(const QString &owner)
{
    const auto *mime = QGuiApplication::clipboard()->mimeData();
    if (!mime) return false;
    // Finder 可能同时提供文件图标和文件 URL，此时必须使用用户选中的真实文件。
    if (mime->hasUrls()) {
        const auto urls = mime->urls();
        QList<QUrl> files;
        for (const auto &url : urls)
            if (imageFile(url)) files.append(url);
        if (!files.isEmpty()) {
            if (files.size() != urls.size() || files.size() > PerDraft)
                reject(owner, QStringLiteral("每次请只粘贴 PNG、JPEG 或 WebP 图片，最多 8 张。"));
            else
                for (const auto &url : files) add(owner, url);
            return true;
        }
        for (const auto &url : urls)
            if (url.isLocalFile()) return false;
    }
    const auto type = encodedType(mime);
    if (!type.isEmpty()) {
        enqueue(owner, {}, {}, mime->data(type));
    } else if (mime->hasImage()) {
        // 系统剪贴板属于 GUI 线程。只在显式粘贴时取得位图快照，压缩、解码和缩放均在后台进行。
        enqueue(owner, {}, qvariant_cast<QImage>(mime->imageData()), {});
    } else {
        return false;
    }
    return true;
}

void ChatImageDrafts::add(const QString &owner, const QUrl &file)
{
    enqueue(owner, file, {}, {});
}

void ChatImageDrafts::changed()
{
    ++m_revision;
    emit revisionChanged();
}

void ChatImageDrafts::reject(const QString &owner, const QString &reason)
{
    if (owner.isEmpty()) return;
    // 空的错误记录可以回收，已选图片和进行中的上传前准备绝不因切换页面自动丢弃。
    if (!m_drafts.contains(owner) && m_drafts.size() >= MaxDrafts) {
        for (auto it = m_drafts.begin(); it != m_drafts.end(); ++it)
            if (it->pictures.isEmpty() && it->pending.isEmpty()) { m_drafts.erase(it); break; }
    }
    m_drafts[owner].error = reason;
    changed();
}

void ChatImageDrafts::enqueue(const QString &owner, const QUrl &url, const QImage &bitmap, const QByteArray &bytes)
{
    if (owner.isEmpty()) return;
    if ((!bitmap.isNull() && !safeSize(bitmap.size())) || bytes.size() > FileLimit) {
        reject(owner, QStringLiteral("图片过大，请缩小后粘贴。"));
        return;
    }
    const auto cost = bitmap.sizeInBytes() + bytes.size();
    if (m_jobs >= MaxJobs || m_inputBytes + cost > InputLimit) {
        reject(owner, QStringLiteral("正在准备其他图片，请稍后再添加。"));
        return;
    }
    if (!m_drafts.contains(owner) && m_drafts.size() >= MaxDrafts) {
        reject(owner, QStringLiteral("图片草稿已满，请清空不用的草稿。"));
        return;
    }
    auto &draft = m_drafts[owner];
    if (draft.pictures.size() + draft.pending.size() >= PerDraft) {
        reject(owner, QStringLiteral("每条消息最多添加 8 张图片。"));
        return;
    }
    const auto ticket = ++m_ticket;
    if (draft.pending.isEmpty()) draft.error.clear();
    draft.pending.insert(ticket);
    ++m_jobs;
    m_inputBytes += cost;
    auto *watcher = new QFutureWatcher<Result>(this);
    connect(watcher, &QFutureWatcher<Result>::finished, this, [this, owner, ticket, cost, watcher] {
        watcher->deleteLater();
        --m_jobs;
        m_inputBytes -= cost;
        // 取消、清空或重新创建草稿后，旧任务即使完成也不能把图片加到新草稿。
        auto it = m_drafts.find(owner);
        if (it == m_drafts.end() || !it->pending.remove(ticket)) return;
        Result result;
        try { result = watcher->result(); }
        catch (...) { result = failure(QStringLiteral("图片准备失败，请重新选择。")); }
        if (result.error.isEmpty()) {
            qint64 used = 0, local = 0;
            int count = 0;
            for (auto row = m_drafts.cbegin(); row != m_drafts.cend(); ++row) {
                for (const auto &picture : row->pictures) {
                    ++count;
                    used += picture.bytes.size();
                    if (row.key() == owner) local += picture.bytes.size();
                }
            }
            if (local + result.bytes.size() > DraftLimit)
                result.error = QStringLiteral("每条消息图片合计不能超过 20 MiB。");
            else if (count >= MaxPictures || used + result.bytes.size() > CacheLimit)
                result.error = QStringLiteral("图片草稿已满，请先发送或移除其他草稿中的图片。");
        }
        if (result.error.isEmpty()) it->pictures.append({result.bytes, result.name, result.preview});
        else it->error = result.error;
        changed();
    });
    watcher->setFuture(QtConcurrent::run(&m_pool, [url, bitmap, bytes] { return prepare(url, bitmap, bytes); }));
    changed();
}

bool ChatImageDrafts::busy(const QString &owner) const
{
    return !m_drafts.value(owner).pending.isEmpty();
}

QString ChatImageDrafts::error(const QString &owner) const
{
    return m_drafts.value(owner).error;
}

void ChatImageDrafts::remove(const QString &owner, int index)
{
    auto it = m_drafts.find(owner);
    if (it == m_drafts.end() || index < 0 || index >= it->pictures.size()) return;
    it->pictures.removeAt(index);
    if (it->pictures.isEmpty() && it->pending.isEmpty() && it->error.isEmpty()) m_drafts.erase(it);
    changed();
}

// 混合粘贴可能只成功一部分。必须由用户明确忽略失败项或重新选择后才能发送。
void ChatImageDrafts::dismissError(const QString &owner)
{
    auto it = m_drafts.find(owner);
    if (it == m_drafts.end() || !it->pending.isEmpty() || it->error.isEmpty()) return;
    it->error.clear();
    if (it->pictures.isEmpty()) m_drafts.erase(it);
    changed();
}

QString ChatImageDrafts::largePreview(const QString &owner, int index) const
{
    // 仅在用户点开大图时读取当前会话的原始字节，列表仍然只使用缩略图。
    const auto it = m_drafts.constFind(owner);
    if (it == m_drafts.cend() || index < 0 || index >= it->pictures.size()) return {};
    const auto &bytes = it->pictures.at(index).bytes;
    const auto mime = bytes.startsWith("\x89PNG") ? "png" : bytes.startsWith("RIFF") ? "webp" : "jpeg";
    return QString::fromLatin1(QByteArray("data:image/") + mime + ";base64," + bytes.toBase64());
}

void ChatImageDrafts::clear(const QString &owner)
{
    if (m_drafts.remove(owner)) changed();
}

bool ChatImageDrafts::move(const QString &from, const QString &to)
{
    if (from.isEmpty() || to.isEmpty() || busy(from) || busy(to) || !error(from).isEmpty() || !error(to).isEmpty()) return false;
    if (from == to || !m_drafts.contains(from)) return true;
    if (!m_drafts.value(to).pictures.isEmpty()) return false;
    auto draft = m_drafts.take(from);
    m_drafts.insert(to, std::move(draft));
    changed();
    return true;
}

QVariantList ChatImageDrafts::previews(const QString &owner) const
{
    QVariantList result;
    const auto draft = m_drafts.value(owner);
    for (const auto &item : draft.pictures)
        result.append(QVariantMap{{"preview", item.preview}, {"name", item.name}});
    return result;
}

QVariantList ChatImageDrafts::payload(const QString &owner) const
{
    // 仅在发送时取出原字节。导入尚未结束时不返回部分图片，发送成功后由调用方清空。
    QVariantList result;
    const auto draft = m_drafts.value(owner);
    if (!draft.pending.isEmpty() || !draft.error.isEmpty()) return result;
    for (const auto &item : draft.pictures)
        result.append(QVariantMap{{"bytes", item.bytes}, {"name", item.name}});
    return result;
}
}
