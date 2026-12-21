#pragma once
#include <QObject>
#include <QSettings>
#include <QUrl>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

namespace exagent {
// 首页与会话分别保存偏好，插件壁纸只在跟随主题时参与选择。
class WallpaperStore final : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QVariantMap home READ home NOTIFY changed)
    Q_PROPERTY(QVariantMap chat READ chat NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
public:
    explicit WallpaperStore(QObject *parent = nullptr);
    QVariantMap home() const { return m_home; }
    QVariantMap chat() const { return m_chat; }
    QString error() const { return m_error; }
    Q_INVOKABLE void choose(bool chat, int mode, const QUrl &file = {});
    Q_INVOKABLE void adjust(bool chat, int strength, bool motion);
    Q_INVOKABLE bool configure(bool chat, const QVariantMap &patch, int revision);
    Q_INVOKABLE QString scene() const;
signals:
    void changed();
private:
    QVariantMap read(bool chat);
    void save(bool chat, QVariantMap values, const QByteArray &replacement = {});
    QSettings prefs;
    QVariantMap m_home, m_chat;
    QString m_error;
};
}
