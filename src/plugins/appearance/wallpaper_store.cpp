#include "wallpaper_store.h"
#include "wallpaper_asset.h"
#ifdef Q_OS_MACOS
#include "wallpaper_webp_mac.h"
#endif
#include <QBuffer>
#include <QDir>
#include <QFile>
#include <QImageReader>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QXmlStreamReader>

namespace exagent {
namespace wallpaper {
static bool passiveSvg(const QByteArray &bytes) {
    // 仅作为图片渲染；拒绝脚本、外部资源、实体、嵌套网页和事件处理器。
    if (bytes.size() > SvgLimit || bytes.contains('\0')) return false;
    QXmlStreamReader xml(bytes);
    int nodes = 0, depth = 0;
    while (!xml.atEnd()) {
        xml.readNext();
        if (xml.isDTD() || xml.isProcessingInstruction() || xml.isEntityReference()) return false;
        if (xml.isEndElement()) --depth;
        if (!xml.isStartElement()) continue;
        const QString tag = xml.name().toString().toLower();
        if ((!nodes && tag != "svg") || ++nodes > 12000 || ++depth > 64 ||
            tag == "script" || tag == "foreignobject" || tag == "image" || tag == "feimage" ||
            tag.startsWith("animate") || tag == "set") return false;
        for (const auto &attr : xml.attributes()) {
            const auto key = attr.name().toString().toLower();
            if (key.startsWith("on") || key == "base" || key == "src" ||
                (key == "href" && !attr.value().startsWith(u'#'))) return false;
        }
    }
    static const QRegularExpression remote(QStringLiteral(R"(@import|url\s*\(\s*['"]?\s*[^#\s'"])"),
                                           QRegularExpression::CaseInsensitiveOption);
    return nodes && !xml.hasError() && !remote.match(QString::fromUtf8(bytes)).hasMatch();
}
QString encode(const QByteArray &bytes) {
    if (bytes.isEmpty() || bytes.size() > ImageLimit) return {};
    QByteArray format;
    if (bytes.startsWith("\x89PNG\r\n")) format = "png";
    else if (bytes.startsWith("\xff\xd8")) format = "jpeg";
    else if (bytes.startsWith("RIFF") && bytes.mid(8,4) == "WEBP") format = "webp";
    else if (passiveSvg(bytes)) format = "svg+xml";
    else return {};
    if (format != "svg+xml") {
#ifdef Q_OS_MACOS
        if (format == "webp" && !QImageReader::supportedImageFormats().contains("webp")) {
            const auto png = webpPreview(bytes);
            return png.isEmpty() ? QString{} : QString::fromLatin1("data:image/png;base64," + png.toBase64());
        }
#endif
        QBuffer input;
        input.setData(bytes);
        input.open(QIODevice::ReadOnly);
        QImageReader reader(&input, format);
        const QSize size = reader.size();
        if (size.isEmpty() || size.width() > 8192 || size.height() > 8192 ||
            qint64(size.width()) * size.height() > 34000000 || (reader.supportsAnimation() && reader.imageCount() != 1)) return {};
        // 静态 WebP 也可能由动画解码器读取，按帧数判断并确认图像可解码。
        reader.setScaledSize(size.scaled(64, 64, Qt::KeepAspectRatio).expandedTo(QSize(1, 1)));
        if (reader.read().isNull()) return {};
    }
    return QString::fromLatin1("data:image/" + format + ";base64," + bytes.toBase64());
}
bool valid(const QString &source) {
    if (source == "aurora-forest") return true;
    if (!source.startsWith("data:image/") || source.size() > 2*1024*1024) return false;
    const auto bytes = QByteArray::fromBase64(source.section(',',1).toLatin1(), QByteArray::AbortOnBase64DecodingErrors);
    return encode(bytes) == source;
}
QString fromManifest(const QString &directory, const QString &name) {
    // 只读取清单旁 assets 目录的直接子文件，不跟随符号链接。
    static const QRegularExpression relative(QStringLiteral(R"(^assets/[A-Za-z0-9_-]{1,100}\.(svg|png|jpe?g|webp)$)"),
                                             QRegularExpression::CaseInsensitiveOption);
    if (!relative.match(name).hasMatch() || QFileInfo(QDir(directory).filePath("assets")).isSymLink()) return {};
    QFile file(QDir(directory).filePath(name));
    const QFileInfo info(file);
    if (info.isSymLink() || !info.isFile() || info.size() > 1500000 || !file.open(QIODevice::ReadOnly)) return {};
    return encode(file.read(1500001));
}
}
static QString prefix(bool chat) { return chat ? "appearance/chat/" : "appearance/home/"; }
static QString localPath(bool chat) {
    return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)
        + (chat ? "/wallpapers/chat.img" : "/wallpapers/home.img");
}
WallpaperStore::WallpaperStore(QObject *parent) : QObject(parent), m_home(read(false)), m_chat(read(true)) {}
QVariantMap WallpaperStore::read(bool chat) {
    const auto key = prefix(chat);
    QVariantMap values{{"mode", prefs.value(key+"mode", 0).toInt()},
                       {"strength", qBound(0, prefs.value(key+"strength", chat ? 30 : 66).toInt(), 100)},
                       {"motion", prefs.value(key+"motion", true).toBool()}};
    if (values.value("mode").toInt() == wallpaper::Custom) {
        QFile file(localPath(chat));
        if (file.open(QIODevice::ReadOnly)) values["image"] = wallpaper::encode(file.read(wallpaper::ImageLimit+1));
        if (values.value("image").toString().isEmpty()) values["mode"] = int(wallpaper::Off);
    }
    return values;
}
void WallpaperStore::save(bool chat, QVariantMap values) {
    const auto key = prefix(chat);
    for (const auto &field : {"mode","strength","motion"}) prefs.setValue(key+field, values.value(field));
    prefs.sync();
    if (prefs.status() != QSettings::NoError) m_error = QStringLiteral("背景设置保存失败，请检查目录权限。");
    else {
        (chat ? m_chat : m_home) = values;
        m_error.clear();
    }
    emit changed();
}
void WallpaperStore::choose(bool chat, int mode, const QUrl &url) {
    if (mode < wallpaper::Follow || mode > wallpaper::Particles) return;
    QVariantMap values = chat ? m_chat : m_home;
    if (mode == wallpaper::Custom) {
        QFile file(url.toLocalFile());
        const QFileInfo info(file);
        QByteArray data;
        if (url.isLocalFile() && url.host().isEmpty() && info.isFile() && !info.isSymLink() &&
            info.size() <= wallpaper::ImageLimit && file.open(QIODevice::ReadOnly))
            data = file.read(wallpaper::ImageLimit+1);
        const QString image = wallpaper::encode(data);
        if (image.isEmpty()) {
            m_error = QStringLiteral("图片不可用或超出限制，已保留原背景。");
            emit changed();
            return;
        }
        // 复制到实例私有位置，用户移动原图不会导致壁纸丢失。
        QSaveFile output(localPath(chat));
        if (!QDir().mkpath(QFileInfo(output.fileName()).absolutePath()) || !output.open(QIODevice::WriteOnly)
            || output.write(data) != data.size() || !output.commit()) {
            m_error = QStringLiteral("背景设置保存失败，请检查目录权限。");
            emit changed();
            return;
        }
        values["image"] = image;
    } else values.remove("image");
    values["mode"] = mode;
    save(chat,values);
}
void WallpaperStore::adjust(bool chat, int strength, bool motion) {
    auto values = chat ? m_chat : m_home;
    values["strength"] = qBound(0,strength,100);
    values["motion"] = motion;
    save(chat,values);
}
QString WallpaperStore::scene() const {
    static const auto source = [] {
        QFile file(":/appearance/aurora-forest.svg");
        return file.open(QIODevice::ReadOnly) ? wallpaper::encode(file.readAll()) : QString{};
    }();
    return source;
}
}
