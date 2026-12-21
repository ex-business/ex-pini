#pragma once
#include "theme_catalog.h"
#include <QSettings>
#include <QUrl>

namespace exagent {
// 主题引擎只处理数据和选择状态，不持有窗口、会话或模型。
class ThemeEngine {
public:
    explicit ThemeEngine(QSettings &settings);
    void reload();
    void syncSystem();
    QString current() const;
    bool preview(const QString &id);
    void cancel() { pending.clear(); syncSystem(); }
    bool apply(const QString &id, bool follow);
    QString install(const QUrl &url);
    QString exportTo(const QUrl &url) const;
    QString uninstall(const QString &id);
    static QString directory();
    ThemeCatalog catalog;
    QString selected, pending;
    bool followSystem = false;
private:
    QSettings &prefs;
};
}
