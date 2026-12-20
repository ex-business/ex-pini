#pragma once
#include "plugins/workspace_editor/editor_document.h"
#include "ssh_service.h"
namespace exagent::ssh {
class RemoteWorkspace final : public QObject {
  Q_OBJECT
  Q_PROPERTY(QString mirror READ mirror NOTIFY changed)
  Q_PROPERTY(QString detail READ detail NOTIFY changed)
  Q_PROPERTY(QString documentWorkspace READ documentWorkspace NOTIFY changed)
  Q_PROPERTY(QString documentFile READ documentFile NOTIFY changed)
  Q_PROPERTY(QString remoteText READ remoteText NOTIFY changed)
  Q_PROPERTY(QString remoteVersion READ remoteVersion NOTIFY changed)
public:
  RemoteWorkspace(control::Host &, Service &);
  QString mirror() const { return m_mirror; }
  void editorState(const QString &path, int state, bool saved);
  QString documentWorkspace() const {
    return m_data["files"]
        .toObject()[m_fileKey]
        .toObject()["workspace"]
        .toString();
  }
  QString documentFile() const {
    return m_data["files"].toObject()[m_fileKey].toObject()["file"].toString();
  }
  QString detail() const { return m_detail; }
  QString remoteText() const { return m_remoteText; }
  QString remoteVersion() const { return m_remoteVersion; }
  Q_INVOKABLE QVariantMap operate(const QString &, const QVariantMap & = {});
signals:
  void changed();

private:
  QJsonObject execute(const QString &, const QJsonObject &, QString *);
  bool save(const QJsonObject &, QString *);
  QJsonObject pair(const QString &) const;
  control::Host &m_host;
  Service &m_ssh;
  QString m_path, m_detail, m_fileKey, m_remoteText, m_remoteVersion;
  QJsonObject m_data;
  QString m_mirror;
  int m_editorState = EditorDocument::Clean;
  bool m_valid = true, m_fileBusy = false;
};
} // namespace exagent::ssh
