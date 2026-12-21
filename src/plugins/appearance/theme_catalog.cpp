#include "wallpaper_asset.h"
#include "theme_catalog.h"
#include <QColor>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonParseError>

namespace exagent {
namespace {
QVariantMap merge(const QJsonObject &base, const QJsonObject &overrides) {
    auto result = base.toVariantMap();
    result.insert(overrides.toVariantMap());
    return result;
}
bool validMetrics(const QJsonObject &values, const QJsonObject &defaults) {
    for (auto it = values.begin(); it != values.end(); ++it) {
        // 只允许已知尺寸，禁止负值、巨大布局与动画时长破坏交互。
        if (!defaults.contains(it.key()) || !it->isDouble()) return false;
        const double n = it->toDouble();
        const bool duration = it.key().endsWith("Duration");
        double minimum = 4, maximum = 32;
        if (duration) { minimum = 0; maximum = 400; }
        else if (it.key().endsWith("Size")) { minimum = 12; maximum = 20; }
        else if (it.key().endsWith("Height") || it.key() == "iconButtonSize") { minimum = 28; maximum = 44; }
        else if (it.key().contains("Padding") || it.key() == "dialogScreenMargin") minimum = 12;
        if (it.key() == "iconButtonSize") { minimum = 28; maximum = 40; }
        if (n != it->toInt() || n < minimum || n > maximum) return false;
    }
    return true;
}
bool validTypography(const QJsonObject &values) {
    for (auto it = values.begin(); it != values.end(); ++it) {
        if (it.key() != "font" && it.key() != "monoFont") return false;
        if (!it->isString() || it->toString().trimmed().isEmpty() || it->toString().size() > 128) return false;
    }
    return true;
}
}
void ThemeCatalog::load(const QString &extensionPath) {
    managed.clear(); packs.clear(); errors.clear();
    QFile file(":/appearance/design.json");
    if (file.open(QIODevice::ReadOnly)) defaults = QJsonDocument::fromJson(file.readAll()).object();
    discover(":/appearance");
    discover(extensionPath);
}
void ThemeCatalog::discover(const QString &path) {
    const QDir directory(path);
    for (const auto &name : directory.entryList({"*.json", "*.pinitheme"}, QDir::Files, QDir::Name)) {
        QFile file(directory.filePath(name));
        if (!file.open(QIODevice::ReadOnly) || file.size() > 2 * 1024 * 1024) { errors << name + QStringLiteral("：主题包无法读取或超过大小限制"); continue; }
        QJsonParseError error;
        const auto doc = QJsonDocument::fromJson(file.readAll(), &error);
        if (error.error != QJsonParseError::NoError || !doc.isObject()) { errors << name + QStringLiteral("：JSON 格式无效"); continue; }
        const auto pack = doc.object();
        if (pack.value("type") != "theme") continue;
        const QString id = pack.value("id").toString();
        const bool valid = validate(pack);
        if (!valid) { errors << name + QStringLiteral("：主题字段、颜色或设计参数无效"); continue; }
        // 内置标识不能被外部包覆盖；扩展主题缺省值按其明暗模式回退。
        if (packs.contains(id)) { errors << name + QStringLiteral("：主题标识重复，已保留原主题"); continue; }
        packs.insert(id, pack);
        if (name.startsWith("installed-") && name.endsWith(".pinitheme") && file.symLinkTarget().isEmpty())
            managed.insert(id, file.fileName());
    }
}
bool ThemeCatalog::validate(const QJsonObject &source) const {
    const auto id = source.value("id").toString();
    if (source.value("type") != "theme" || id.trimmed().isEmpty()) return false;
    if (source.contains("wallpapers")) {
        if (!source.value("wallpapers").isObject()) return false;
        const auto images = source.value("wallpapers").toObject();
        for (auto it = images.begin(); it != images.end(); ++it)
            if ((it.key() != "home" && it.key() != "chat") || !wallpaper::valid(it->toString())) return false;
    }
    auto paletteValid = [&](const QJsonObject &pack) {
        bool valid = !id.isEmpty() && id.size() <= 80
            && !pack.value("name").toString().trimmed().isEmpty() && pack.value("dark").isBool() && pack.value("colors").isObject();
        for (const auto &color : pack.value("colors").toObject()) valid &= color.isString() && QColor::isValidColorName(color.toString());
        for (const auto &key : {"metrics", "typography"}) if (pack.contains(key) && !pack.value(key).isObject()) valid = false;
        valid &= validMetrics(pack.value("metrics").toObject(), defaults.value("metrics").toObject());
        valid &= validTypography(pack.value("typography").toObject());
        return valid;
    };
    if (source.value("version").toInt() == 1) return paletteValid(source);
    if (source.value("version").toInt() != 2) return false;
    // 可移植包内嵌明暗配色，不解释外部脚本或资源地址。
    const auto palettes = source.value("palettes").toObject();
    if (palettes.isEmpty() || palettes.size() > 2) return false;
    for (auto it = palettes.begin(); it != palettes.end(); ++it) {
        if ((it.key() != "light" && it.key() != "dark") || !it->isObject()) return false;
        auto item = it->toObject();
        item["name"] = source.value("name");
        item["dark"] = it.key() == "dark";
        if (!paletteValid(item)) return false;
    }
    return true;
}

bool ThemeCatalog::supports(const QString &id, bool darkMode) const {
    const auto pack = packs.value(id);
    return pack.value("version").toInt() == 2
        ? pack.value("palettes").toObject().contains(darkMode ? "dark" : "light")
        : pack.value("dark").toBool() == darkMode;
}

QJsonObject ThemeCatalog::resolved(const QString &id) const {
    const auto pack = packs.value(id);
    if (pack.value("version").toInt() != 2) return pack;
    const auto pair = pack.value("palettes").toObject();
    const bool useDark = !pair.contains("light") || (pair.contains("dark") && (follow ? systemDark : pack.value("dark").toBool()));
    auto palette = pair.value(useDark ? "dark" : "light").toObject();
    palette["dark"] = useDark;
    return palette;
}
bool ThemeCatalog::dark(const QString &id) const { return resolved(id).value("dark").toBool(); }
QVariantMap ThemeCatalog::colors(const QString &id) const {
    return merge(packs.value(dark(id) ? "dark" : "light").value("colors").toObject(), resolved(id).value("colors").toObject());
}
QVariantMap ThemeCatalog::metrics(const QString &id) const { return merge(defaults.value("metrics").toObject(), resolved(id).value("metrics").toObject()); }
QVariantMap ThemeCatalog::typography(const QString &id) const { return resolved(id).value("typography").toObject().toVariantMap(); }
QVariantList ThemeCatalog::options() const {
    QVariantList list;
    QStringList order{"light", "midnight", "sakura", "forest", "aurora", "paper", "dark"};
    for (const auto &id : packs.keys()) if (!order.contains(id)) order << id;
    for (const auto &id : order) if (packs.contains(id)) list.append(QVariantMap{{"id", id}, {"name", packs.value(id).value("name").toString()}, {"colors", colors(id)}, {"wallpapers", packs.value(id).value("wallpapers").toObject().toVariantMap()}, {"managed", managed.contains(id)}});
    return list;
}
}
