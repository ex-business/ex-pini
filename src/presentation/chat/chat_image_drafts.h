#pragma once

#include <QHash>
#include <QImage>
#include <QObject>
#include <QSet>
#include <QThreadPool>
#include <QUrl>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

namespace exagent {
// 未发送的图片只留在当前桌面引擎。会话和未选接收人的输入框必须分别传入自己的归属标识。
class ChatImageDrafts final : public QObject {
    Q_OBJECT
    QML_NAMED_ELEMENT(ChatImageDrafts)
    QML_SINGLETON
    Q_PROPERTY(int revision READ revision NOTIFY revisionChanged)
    Q_PROPERTY(bool canPaste READ canPaste NOTIFY canPasteChanged)
public:
    explicit ChatImageDrafts(QObject *parent = nullptr);
    int revision() const { return m_revision; }
    bool canPaste() const;
    Q_INVOKABLE bool paste(const QString &owner);
    Q_INVOKABLE void add(const QString &owner, const QUrl &file);
    Q_INVOKABLE void remove(const QString &owner, int index);
    Q_INVOKABLE void clear(const QString &owner);
    Q_INVOKABLE void dismissError(const QString &owner);
    Q_INVOKABLE QString largePreview(const QString &owner, int index) const;
    Q_INVOKABLE bool move(const QString &from, const QString &to);
    Q_INVOKABLE bool busy(const QString &owner) const;
    Q_INVOKABLE QString error(const QString &owner) const;
    Q_INVOKABLE QVariantList previews(const QString &owner) const;
    Q_INVOKABLE QVariantList payload(const QString &owner) const;
signals:
    void revisionChanged();
    void canPasteChanged();
private:
    struct Picture {
        QByteArray bytes;
        QString name, preview;
    };
    struct Draft {
        QList<Picture> pictures;
        QSet<quint64> pending;
        QString error;
    };
    void enqueue(const QString &owner, const QUrl &url, const QImage &bitmap, const QByteArray &bytes);
    void changed();
    void reject(const QString &owner, const QString &reason);
    QHash<QString, Draft> m_drafts;
    QThreadPool m_pool;
    int m_revision = 0;
    quint64 m_ticket = 0;
    int m_jobs = 0;
    qint64 m_inputBytes = 0;
};
}
