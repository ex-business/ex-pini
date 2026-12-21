#include "wallpaper_asset.h"
#include "theme_engine.h"
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QSaveFile>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QStyleHints>
#include <QUuid>

namespace exagent {
static bool systemDark() {
    return QGuiApplication::styleHints()->colorScheme() == Qt::ColorScheme::Dark;
}
QString ThemeEngine::directory() {
    return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + "/plugins/appearance";
}
ThemeEngine::ThemeEngine(QSettings &settings) : prefs(settings) {
    selected = prefs.value("appearance/theme", "light").toString();
    followSystem = prefs.value("appearance/followSystem", false).toBool();
    // 桌面初始化固定浅色。只有选择跟随系统后才解除覆盖。
    if (followSystem) QGuiApplication::styleHints()->unsetColorScheme();
    reload();
}
void ThemeEngine::syncSystem() {
    catalog.setSystemMode(followSystem && pending.isEmpty(), systemDark());
}
void ThemeEngine::reload() {
    cancel();
    catalog.load(directory());
    syncSystem();
    if (!catalog.contains(selected)) {
        selected = "light";
        prefs.setValue("appearance/theme", selected);
    }
}
QString ThemeEngine::current() const {
    // 单色主题遇到相反的系统模式时，仅暂借内置配色，保留用户原选项。
    if (!pending.isEmpty()) return pending;
    if (followSystem && !catalog.supports(selected, systemDark()))
        return systemDark() ? "dark" : "light";
    return selected;
}
bool ThemeEngine::preview(const QString &id) {
    if (!catalog.contains(id)) return false;
    pending = id;
    catalog.setSystemMode(false, systemDark());
    return true;
}
bool ThemeEngine::apply(const QString &id, bool follow) {
    if (!catalog.contains(id)) return false;
    prefs.setValue("appearance/theme", id);
    prefs.setValue("appearance/followSystem", follow);
    prefs.sync();
    if (prefs.status() != QSettings::NoError) {
        prefs.setValue("appearance/theme", selected);
        prefs.setValue("appearance/followSystem", followSystem);
        return false;
    }
    selected = id;
    if (followSystem != follow) {
        followSystem = follow;
        if (follow) QGuiApplication::styleHints()->unsetColorScheme();
        else QGuiApplication::styleHints()->setColorScheme(Qt::ColorScheme::Light);
    }
    syncSystem();
    cancel();
    return true;
}
static bool savePack(const QString &path, const QByteArray &data) {
    QSaveFile out(path);
    return out.open(QIODevice::WriteOnly) && out.write(data) == data.size() && out.commit();
}
// 目录导入仅允许清单同级的配色文件。校验后内嵌到一个独立副本，重启不再访问来源目录。
static bool embedPalettes(const QFileInfo &manifest, QJsonObject &pack) {
    // 内嵌 WebP 与目录资源共用平台解码，保持可移植主题在精简 Qt 上可用。
    auto embedded = pack.value("wallpapers").toObject();
    if (embedded.size() > 2) return false;
    for (auto it = embedded.begin(); it != embedded.end(); ++it) {
        const auto value = it->toString();
        if (!value.startsWith("data:image/webp;base64,")) continue;
        const auto bytes = QByteArray::fromBase64(value.section(',',1).toLatin1(), QByteArray::AbortOnBase64DecodingErrors);
        if (!bytes.startsWith("RIFF") || bytes.mid(8,4) != "WEBP") return false;
        const auto normalized = wallpaper::encode(bytes);
        if (normalized.isEmpty() || normalized.size() > 2*1024*1024) return false;
        it.value() = normalized;
    }
    if (!embedded.isEmpty()) pack["wallpapers"] = embedded;
    if (pack.value("version").toInt() != 2) return true;
    auto palettes = pack.value("palettes").toObject();
    if (palettes.isEmpty() || palettes.size() > 2) return false;
    static const QRegularExpression filename(QStringLiteral("^[A-Za-z0-9_-]{1,80}\\.json$"));
    for (auto it = palettes.begin(); it != palettes.end(); ++it) {
        if (it.key() != "dark" && it.key() != "light") return false;
        if (it->isObject()) continue;
        const QString leaf = it->toString();
        if (manifest.fileName() != "manifest.json" || !filename.match(leaf).hasMatch()) return false;
        QFile file(manifest.dir().filePath(leaf));
        const QFileInfo info(file);
        if (!info.isFile() || info.isSymLink() || !file.open(QIODevice::ReadOnly)) return false;
        constexpr int limit = 256 * 1024;
        const auto data = file.read(limit + 1);
        if (data.size() > limit) return false;
        const auto palette = QJsonDocument::fromJson(data).object();
        if (!palette.value("colors").isObject()) return false;
        it.value() = palette;
    }
    // 只允许导入的清单解析本地资源，普通主题文件不能自行读取磁盘。
    if (manifest.fileName() == "manifest.json" && pack.value("wallpapers").isObject()) {
        auto images = pack.value("wallpapers").toObject();
        if (images.size() > 2) return false;
        for (auto it = images.begin(); it != images.end(); ++it) {
            if (it.key() != "home" && it.key() != "chat") return false;
            const auto source = it->toString();
            if (source.startsWith("assets/")) {
                const auto image = wallpaper::fromManifest(manifest.absolutePath(),source);
                if (image.isEmpty()) return false;
                it.value() = image;
            }
        }
        pack["wallpapers"] = images;
    }
    pack["palettes"] = palettes;
    return true;
}
QString ThemeEngine::install(const QUrl &url) {
    const QString path = url.toLocalFile();
    QFile file(path);
    constexpr int limit = 2 * 1024 * 1024;
    if (!url.isLocalFile() || !url.host().isEmpty() || !QFileInfo(path).isFile() ||
        QFileInfo(path).isSymLink() || !file.open(QIODevice::ReadOnly) || file.size() > limit)
        return QStringLiteral("主题包无法读取或超过大小限制");
    const auto input = file.read(limit + 1);
    auto pack = QJsonDocument::fromJson(input).object();
    if (input.size() > limit || !embedPalettes(QFileInfo(path), pack) || !catalog.validate(pack))
        return QStringLiteral("主题字段、颜色或设计参数无效");
    const auto bytes = QJsonDocument(pack).toJson(QJsonDocument::Compact);
    if (bytes.size() > limit) return QStringLiteral("主题字段、颜色或设计参数无效");
    const auto id = pack.value("id").toString();
    if (catalog.contains(id)) return QStringLiteral("主题标识重复，已保留原主题");
    // 包内标识不参与路径拼接。仅管理本机生成的独立副本。
    const QString name = "installed-" + QUuid::createUuid().toString(QUuid::WithoutBraces) + ".pinitheme";
    if (!QDir().mkpath(directory()) || !savePack(QDir(directory()).filePath(name), bytes))
        return QStringLiteral("无法保存主题，请检查目录权限");
    reload();
    if (catalog.managedPath(id) != QDir(directory()).filePath(name))
        return QStringLiteral("主题加载失败，请重新加载");
    preview(id);
    return {};
}
QString ThemeEngine::exportTo(const QUrl &url) const {
    const auto path = url.toLocalFile();
    if (!url.isLocalFile() || !url.host().isEmpty() || QFileInfo(path).isSymLink() ||
        !path.endsWith(".pinitheme", Qt::CaseInsensitive) || QFileInfo::exists(path))
        return QStringLiteral("请使用新的 .pinitheme 文件名");
    auto pack = catalog.package(pending.isEmpty() ? selected : pending);
    // 导出独立副本，允许在保留原主题的情况下重新导入。
    pack["id"] = QUuid::createUuid().toString(QUuid::WithoutBraces);
    pack["name"] = pack.value("name").toString() + " · " + QStringLiteral("副本");
    const auto bytes = QJsonDocument(pack).toJson(QJsonDocument::Compact);
    if (bytes.size() > 2 * 1024 * 1024 || !savePack(path, bytes)) return QStringLiteral("无法保存主题，请检查目录权限");
    return {};
}
QString ThemeEngine::uninstall(const QString &id) {
    const auto path = catalog.managedPath(id);
    QFile file(path);
    if (path.isEmpty() || QFileInfo(path).isSymLink() || !file.open(QIODevice::ReadOnly) ||
        file.size() > 2 * 1024 * 1024 || QJsonDocument::fromJson(file.readAll()).object() != catalog.package(id))
        return QStringLiteral("主题已变化，请重新加载");
    file.close();
    if (!QFile::moveToTrash(path)) return QStringLiteral("无法将主题移到废纸篓");
    reload();
    return {};
}
}
