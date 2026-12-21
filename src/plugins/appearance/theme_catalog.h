#pragma once
#include <QJsonObject>
#include <QMap>
#include <QStringList>
#include <QVariantMap>

namespace exagent {
// 主题插件只提供数据；解析、范围校验与缺省合并不依赖 QML 界面。
class ThemeCatalog {
public:
    void load(const QString &extensionPath);
    QVariantList options() const;
    bool contains(const QString &id) const { return packs.contains(id); }
    bool dark(const QString &id) const;
    QVariantMap colors(const QString &id) const;
    QVariantMap metrics(const QString &id) const;
    QVariantMap typography(const QString &id) const;
    QStringList warnings() const { return errors; }
    bool validate(const QJsonObject &pack) const;
    QJsonObject package(const QString &id) const { return packs.value(id); }
    QString managedPath(const QString &id) const { return managed.value(id); }
    void setSystemMode(bool enabled, bool dark) { follow = enabled; systemDark = dark; }
    bool supports(const QString &id, bool darkMode) const;
private:
    QJsonObject resolved(const QString &id) const;
    bool follow = false, systemDark = false;
    QMap<QString, QString> managed;
    void discover(const QString &path);
    QMap<QString, QJsonObject> packs;
    QJsonObject defaults;
    QStringList errors;
};
}
