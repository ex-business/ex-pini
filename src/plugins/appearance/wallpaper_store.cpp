#include "wallpaper_store.h"
#include "wallpaper_asset.h"
#ifdef Q_OS_MACOS
#include "wallpaper_webp_mac.h"
#endif
#include <QBuffer>
#include <QDir>
#include <QFile>
#include <QImageReader>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLockFile>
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
static QString storageBase(bool chat) {
    return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)
        + (chat ? "/wallpapers/chat" : "/wallpapers/home");
}
static QString imagePath(const QString &base, int slot) {
    // 旧版固定文件只读。新图片轮换两个独立位置，绝不覆盖当前配置指向的图片。
    return base + (slot == 1 ? ".1.img" : slot == 2 ? ".2.img" : ".img");
}
static bool loadSettings(const QString &base, QJsonObject &record) {
    QFile file(base + ".json");
    const QFileInfo info(file);
    if (info.isSymLink()) return false;
    if (!info.exists()) return true;
    if (!info.isFile() || !file.open(QIODevice::ReadOnly) || file.size() > 4096) return false;
    record = QJsonDocument::fromJson(file.read(4097)).object();
    const int slot = record.value("slot").toInt(-1);
    return file.error() == QFile::NoError && record.value("schema") == 1
        && record.value("revision").toInt() > 0 && slot >= 0 && slot <= 2;
}
static bool writeAtomically(const QString &path, const QByteArray &bytes) {
    QSaveFile file(path);
    return !QFileInfo(path).isSymLink() && file.open(QIODevice::WriteOnly)
        && file.write(bytes) == bytes.size() && file.commit();
}
WallpaperStore::WallpaperStore(QObject *parent) : QObject(parent), m_home(read(false)), m_chat(read(true)) {}
static QVariantMap optionsFor(bool chat, const QJsonObject &record, const QSettings &prefs) {
    const auto key = prefix(chat);
    const auto base = storageBase(chat);
    // 首次成功保存前沿用旧偏好，之后只认已原子提交的配置，避免失败的系统偏好被延迟刷盘。
    const auto options = record.toVariantMap();
    const auto value = [&](const QString &field, const QVariant &fallback) {
        return record.isEmpty() ? prefs.value(key + field, fallback)
                                : options.value(field, fallback);
    };
    QVariantMap values{{"mode", value("mode", 0).toInt()},
                       {"strength", qBound(0, value("strength", chat ? 30 : 66).toInt(), 100)},
                       {"motion", value("motion", true).toBool()}};
    // 旧版的雪花和微光是独占背景。迁移为无底图叠加，保留原来的视觉选择。
    const int mode = values["mode"].toInt();
    const bool legacy = mode == wallpaper::Snow || mode == wallpaper::Particles;
    if (legacy) values["mode"] = int(wallpaper::Off);
    values["effect"] = legacy ? mode - 3 : qBound(0, value("effect", 0).toInt(), 2);
    values["density"] = qBound(8, value("density", mode == wallpaper::Snow ? 76 : 48).toInt(), 128);
    values["speed"] = qBound(25, value("speed",100).toInt(), 250);
    values["size"] = qBound(2, value("size",4).toInt(), 12);
    values["blur"] = qBound(0, value("blur",0).toInt(), 100);
    values["interact"] = value("interact",true).toBool();
    values["fade"] = value("fade",false).toBool();
    values["revision"] = value("revision",0).toInt();
    if (values.value("mode").toInt() == wallpaper::Custom) {
        QFile file(imagePath(base, record.value("slot").toInt()));
        if (!QFileInfo(file).isSymLink() && file.open(QIODevice::ReadOnly)) values["image"] = wallpaper::encode(file.read(wallpaper::ImageLimit+1));
        if (values.value("image").toString().isEmpty()) values["mode"] = int(wallpaper::Off);
    }
    return values;
}
QVariantMap WallpaperStore::read(bool chat) {
    QJsonObject record;
    if (!loadSettings(storageBase(chat), record))
        record = {{"mode", int(wallpaper::Off)}};
    return optionsFor(chat, record, prefs);
}
void WallpaperStore::save(bool chat, QVariantMap values, const QByteArray &replacement) {
    const auto base = storageBase(chat);
    enum class Result { Saved = 1, Conflict = 2, Busy = 3, Invalid = 4, WriteFailed = 5 };
    auto &active = chat ? m_chat : m_home;
    const auto persist = [&]() {
        if (!QDir().mkpath(QFileInfo(base).absolutePath())) return Result::WriteFailed;
        QLockFile lock(base + ".lock");
        QJsonObject current;
        if (!lock.tryLock(0))
            return lock.error() == QLockFile::LockFailedError ? Result::Busy : Result::WriteFailed;
        if (!loadSettings(base, current)) return Result::Invalid;
        const int revision = values.value("revision").toInt();
        // 版本冲突时在锁内读取同一版参数和图片，不自动重放旧操作，避免覆盖其他窗口的选择。
        if (!current.isEmpty() && current.value("revision").toInt() != revision) {
            active = optionsFor(chat, current, prefs);
            return Result::Conflict;
        }
        int slot = current.value("slot").toInt();
        if (!replacement.isEmpty()) {
            slot = slot == 1 ? 2 : 1;
            if (!writeAtomically(imagePath(base, slot), replacement)) return Result::WriteFailed;
        }
        // 仅配置文件提交成功后切换图片。失败时备用图不可见，下一次换图会复用该位置。
        values["revision"] = revision == INT_MAX ? 1 : revision + 1;
        auto settings = values;
        settings.remove("image");
        settings["slot"] = slot;
        settings["schema"] = 1;
        return writeAtomically(base + ".json", QJsonDocument::fromVariant(settings).toJson(QJsonDocument::Compact))
            ? Result::Saved : Result::WriteFailed;
    };
    switch (persist()) {
    case Result::Saved:
        active = values;
        m_error.clear();
        break;
    case Result::Conflict:
        m_error = QStringLiteral("其他窗口已更改背景。已载入最新设置，请确认后重试。");
        break;
    case Result::Busy:
        m_error = QStringLiteral("背景设置正在保存，请稍后重试。");
        break;
    case Result::Invalid:
        m_error = QStringLiteral("无法读取背景设置，请检查配置文件。");
        break;
    case Result::WriteFailed:
        m_error = QStringLiteral("背景设置保存失败，请检查目录权限。");
        break;
    }
    emit changed();
}
void WallpaperStore::choose(bool chat, int mode, const QUrl &url) {
    if (mode < wallpaper::Follow || mode > wallpaper::Custom) return;
    QVariantMap values = chat ? m_chat : m_home;
    QByteArray data;
    if (mode == wallpaper::Custom) {
        QFile file(url.toLocalFile());
        const QFileInfo info(file);
        if (url.isLocalFile() && url.host().isEmpty() && info.isFile() && !info.isSymLink() &&
            info.size() <= wallpaper::ImageLimit && file.open(QIODevice::ReadOnly))
            data = file.read(wallpaper::ImageLimit+1);
        const QString image = wallpaper::encode(data);
        if (image.isEmpty()) {
            m_error = QStringLiteral("图片不可用或超出限制，已保留原背景。");
            emit changed();
            return;
        }
        values["image"] = image;
    } else values.remove("image");
    values["mode"] = mode;
    save(chat, values, data);
}
void WallpaperStore::adjust(bool chat, int strength, bool motion) {
    auto values = chat ? m_chat : m_home;
    values["strength"] = qBound(0,strength,100);
    values["motion"] = motion;
    save(chat, values);
}
bool WallpaperStore::configure(bool chat, const QVariantMap &patch, int revision) {
    auto values = chat ? m_chat : m_home;
    // 消息卡只能提交有界的本机视觉参数，不能由模型指定图片路径、脚本或主题包。
    static const QMap<QString,QPair<int,int>> ranges{
        {"mode",{0,2}}, {"effect",{0,2}}, {"strength",{0,100}}, {"speed",{25,250}},
        {"density",{8,128}}, {"size",{2,12}}, {"blur",{0,100}}, {"motion",{0,1}}, {"fade",{0,1}}, {"interact",{0,1}}
    };
    if (patch.isEmpty() || values["revision"].toInt() != revision) return false;
    for (auto it = patch.cbegin(); it != patch.cend(); ++it) {
        const auto range = ranges.constFind(it.key());
        const auto type = it->typeId();
        if (range == ranges.cend() || (type != QMetaType::Int && type != QMetaType::Double)) return false;
        const double n = it->toDouble();
        if (!qIsFinite(n) || n < range->first || n > range->second || n != int(n)) return false;
        values[it.key()] = int(n);
    }
    if (patch.contains("mode")) values.remove("image");
    save(chat, values);
    return m_error.isEmpty();
}
QString WallpaperStore::scene() const {
    static const auto source = [] {
        QFile file(":/appearance/aurora-forest.svg");
        return file.open(QIODevice::ReadOnly) ? wallpaper::encode(file.readAll()) : QString{};
    }();
    return source;
}
}
