#pragma once

#include "theme_engine.h"
#include <QGuiApplication>
#include <QStyleHints>
#include <QDir>
#include <QUrl>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMap>
#include <QSettings>
#include <QStandardPaths>
#include <QtQml/qqmlregistration.h>

namespace exagent {
class AppearanceRegistry final : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString configurationError READ configurationError NOTIFY themeChanged)
    Q_PROPERTY(QVariantList themes READ themes NOTIFY catalogChanged)
    Q_PROPERTY(QVariantMap metrics READ metrics NOTIFY themeChanged)
    Q_PROPERTY(QVariantMap typography READ typography NOTIFY themeChanged)
    Q_PROPERTY(QString extensionPath READ extensionPath CONSTANT)
    Q_PROPERTY(QStringList warnings READ warnings NOTIFY catalogChanged)
    Q_PROPERTY(bool motionEnabled READ motionEnabled WRITE setMotionEnabled NOTIFY motionChanged)
    Q_PROPERTY(QVariantList languages READ languages CONSTANT)
    Q_PROPERTY(QString theme READ theme WRITE setTheme NOTIFY themeChanged)
    Q_PROPERTY(QString language READ language WRITE setLanguage NOTIFY languageChanged)
    Q_PROPERTY(QVariantMap colors READ colors NOTIFY themeChanged)
    Q_PROPERTY(QVariantMap lightSurfaceColors READ lightSurfaceColors NOTIFY themeChanged)
    Q_PROPERTY(QVariantMap darkSurfaceColors READ darkSurfaceColors NOTIFY themeChanged)
    Q_PROPERTY(bool dark READ dark NOTIFY themeChanged)
    Q_PROPERTY(QVariantMap strings READ strings NOTIFY languageChanged)
    using Packs = QMap<QString,QJsonObject>;
    Packs m_languages;
    QString m_language;
    QString m_configurationError;
    QSettings settings;
    ThemeEngine engine{settings};
    Q_PROPERTY(QString previewId READ previewId NOTIFY themeChanged)
    Q_PROPERTY(bool followSystem READ followSystem WRITE setFollowSystem NOTIFY themeChanged)
    Q_PROPERTY(QString selectedId READ selectedId NOTIFY themeChanged)
    static bool validMetric(const QString &key, const QVariant &value) {
        const QMap<QString, QPair<int,int>> ranges{
            {"bodySize", {12,20}}, {"controlHeight", {28,44}},
            {"controlRadius", {4,32}}, {"pressDuration", {0,400}},
            {"disclosureDuration", {0,400}}};
        bool ok = false;
        const double number = value.toDouble(&ok);
        return ranges.contains(key) && ok && number == value.toInt() &&
            number >= ranges[key].first && number <= ranges[key].second;
    }
    static QVariantList options(const Packs &packs) {
        QVariantList list;
        for (const auto &pack : packs)
            list.append(QVariantMap{{"id",pack.value("id").toString()},{"name",pack.value("name").toString()}});
        return list;
    }
    void discover(const QString &path) {
        const QDir directory(path);
        for (const auto &name : directory.entryList({"*.json"}, QDir::Files, QDir::Name)) {
            QFile file(directory.filePath(name));
            if (!file.open(QIODevice::ReadOnly) || file.size() > 2*1024*1024) continue;
            const auto pack = QJsonDocument::fromJson(file.readAll()).object();
            const auto id = pack.value("id").toString();
            if (pack.value("version").toInt() != 1 || id.isEmpty() || pack.value("name").toString().isEmpty()) continue;
            // 内置包优先；扩展只提供数据，不能覆盖已有标识或执行脚本。
            if (pack.value("type") == "language" && pack.value("strings").isObject() && !m_languages.contains(id)) {
                bool valid = true;
                for (const auto &text : pack.value("strings").toObject()) valid &= text.isString();
                if (valid) m_languages.insert(id,pack);
            }
        }
    }
public:
    explicit AppearanceRegistry(QObject *parent=nullptr) : QObject(parent) {
        connect(QGuiApplication::styleHints(), &QStyleHints::colorSchemeChanged, this, [this] {
            if (!engine.followSystem) return;
            engine.syncSystem();
            emit catalogChanged();
            emit themeChanged();
        });
        discover(":/appearance");
        discover(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + "/plugins/appearance");
        m_language = settings.value("appearance/language","zh-CN").toString();
        if (!m_languages.contains(m_language)) m_language = "zh-CN";
    }
    QString configurationError() const { return m_configurationError; }
    QVariantList themes() const { return engine.catalog.options(); }
    QVariantList languages() const { return options(m_languages); }
    QString theme() const { return engine.current(); }
    QString language() const { return m_language; }
    bool dark() const { return engine.catalog.dark(theme()); }
    QVariantMap colors() const { return engine.catalog.colors(theme()); }
    QVariantMap metrics() const {
        auto values = engine.catalog.metrics(theme());
        const auto overrides = settings.value("appearance/metricOverrides").toMap();
        for (auto it = overrides.begin(); it != overrides.end(); ++it)
            if (validMetric(it.key(), it.value())) values[it.key()] = it.value();
        return values;
    }
    // 用户尺寸覆盖独立保存，切换主题仍保留偏好；恢复时回到主题包原值。
    Q_INVOKABLE bool setMetric(const QString &key, int value) {
        if (!validMetric(key, value)) return false;
        auto values = settings.value("appearance/metricOverrides").toMap();
        values[key] = value;
        settings.setValue("appearance/metricOverrides", values);
        settings.sync();
        m_configurationError = settings.status() == QSettings::NoError ? QString() : QStringLiteral("外观配置保存失败，请检查设置目录权限；当前预览可能无法在重启后保留。");
        emit themeChanged(); return m_configurationError.isEmpty();
    }
    Q_INVOKABLE void resetMetrics() {
        settings.remove("appearance/metricOverrides"); settings.sync();
        m_configurationError = settings.status() == QSettings::NoError ? QString() : QStringLiteral("恢复默认设置未能保存，请检查设置目录权限。");
        emit themeChanged();
    }
    QVariantMap typography() const { return engine.catalog.typography(theme()); }
    QString extensionPath() const { return ThemeEngine::directory(); }
    QStringList warnings() const { return engine.catalog.warnings(); }
    bool motionEnabled() const { return settings.value("appearance/motionEnabled", true).toBool(); }
    void setMotionEnabled(bool value) {
        if (motionEnabled() == value) return;
        settings.setValue("appearance/motionEnabled", value); emit motionChanged();
    }
    QVariantMap lightSurfaceColors() const { return surfaceColors(false); }
    QVariantMap darkSurfaceColors() const { return surfaceColors(true); }
    QVariantMap surfaceColors(bool darkSurface) const {
        return engine.catalog.colors(darkSurface == dark() ? theme() : darkSurface ? "dark" : "light");
    }
    Q_INVOKABLE QUrl prepareExtensionDirectory() const {
        if (!QDir().mkpath(extensionPath())) return {};
        return QUrl::fromLocalFile(extensionPath());
    }
    Q_INVOKABLE void reloadThemes() {
        engine.reload();
        emit catalogChanged(); emit themeChanged();
    }
    QVariantMap strings() const { return m_languages.value(m_language).value("strings").toObject().toVariantMap(); }
    QString selectedId() const { return engine.selected; }
    QString previewId() const { return engine.pending; }
    bool followSystem() const { return engine.followSystem; }
    void setFollowSystem(bool enabled) { persist(engine.selected, enabled); }
    void setTheme(const QString &id) { persist(id, false); }
    void persist(const QString &id, bool follow) {
        if (!engine.apply(id, follow)) {
            m_configurationError = QStringLiteral("外观配置保存失败，请检查设置目录权限。");
        } else {
            m_configurationError.clear();
            emit catalogChanged();
        }
        emit themeChanged();
    }
    Q_INVOKABLE void previewTheme(const QString &id) {
        if (engine.preview(id)) emit themeChanged();
    }
    Q_INVOKABLE void cancelPreview() {
        if (engine.pending.isEmpty()) return;
        engine.cancel();
        emit themeChanged();
    }
    Q_INVOKABLE void importTheme(const QUrl &url) {
        m_configurationError = engine.install(url);
        emit catalogChanged(); emit themeChanged();
    }
    Q_INVOKABLE void exportTheme(const QUrl &url) {
        m_configurationError = engine.exportTo(url);
        emit themeChanged();
    }
    Q_INVOKABLE void uninstallTheme(const QString &id) {
        m_configurationError = engine.uninstall(id);
        emit catalogChanged(); emit themeChanged();
    }
    void setLanguage(const QString &id) {
        if (!m_languages.contains(id) || m_language == id) return;
        settings.setValue("appearance/language",id); m_language=id; emit languageChanged();
    }
signals:
    void themeChanged();
    void catalogChanged();
    void motionChanged();
    void languageChanged();
};
}
