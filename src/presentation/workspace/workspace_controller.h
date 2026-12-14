#pragma once
#include <QObject>
#include <QSet>
#include <QHash>
#include "plugins/workspace_editor/editor_document.h"
#include "plugins/workspace_viewers/table/table_document.h"
#include "plugins/workspace_viewers/notebook/notebook_document.h"
#include "plugins/workspace_viewers/pdf/pdf_annotations.h"
#include <QVariantList>
#include <QtQml/qqmlregistration.h>
namespace exagent {
// 工作区组织文件页签，编辑文档独立维护版本与撤销栈。
class LanguageWorkspace;
class WorkspaceController : public QObject {
    Q_OBJECT
    QML_NAMED_ELEMENT(WorkspaceController)
    Q_PROPERTY(bool writableWorkspace READ writableWorkspace NOTIFY filesChanged)
    Q_PROPERTY(QString rootPath READ rootPath NOTIFY filesChanged)
    Q_PROPERTY(QVariantList entries READ entries NOTIFY filesChanged)
    Q_PROPERTY(QVariantList tabs READ tabs NOTIFY previewChanged)
    Q_PROPERTY(int activeTab READ activeTab NOTIFY previewChanged)
    Q_PROPERTY(QString activePath READ activePath NOTIFY previewChanged)
    Q_PROPERTY(QString source READ source NOTIFY contentChanged)
    Q_PROPERTY(exagent::EditorDocument* document READ document NOTIFY previewChanged)
    Q_PROPERTY(bool hasUnsaved READ hasUnsaved NOTIFY previewChanged)
    Q_PROPERTY(QString language READ language NOTIFY previewChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    Q_PROPERTY(QVariantMap viewer READ viewer NOTIFY previewChanged)
    Q_PROPERTY(exagent::WorkspaceTableDocument* tableDocument READ tableDocument NOTIFY previewChanged)
    Q_PROPERTY(exagent::WorkspaceNotebookDocument* notebookDocument READ notebookDocument NOTIFY previewChanged)
    Q_PROPERTY(exagent::WorkspacePdfAnnotations* pdfAnnotations READ pdfAnnotations NOTIFY previewChanged)
    Q_PROPERTY(QVariantMap imageInfo READ imageInfo NOTIFY previewChanged)
public:
    QVariantMap viewer() const { return m_active>=0 ? m_files[m_active].viewer : QVariantMap{}; }
    explicit WorkspaceController(QObject *parent = nullptr);
    ~WorkspaceController() override;
    WorkspaceTableDocument *tableDocument()const{return m_active>=0?m_files[m_active].tableEditor:nullptr;}
    WorkspaceNotebookDocument *notebookDocument()const{return m_active>=0?m_files[m_active].notebookEditor:nullptr;}
    WorkspacePdfAnnotations *pdfAnnotations()const{return m_active>=0?m_files[m_active].pdfNotes:nullptr;}
    QVariantMap imageInfo() const { return m_active>=0 ? m_files[m_active].image : QVariantMap{}; }
    Q_INVOKABLE bool imageAvailable(const QUrl &url) const;
    Q_INVOKABLE bool viewerResourceAvailable(const QUrl &url) const { return url.host()=="workspace-images" && imageAvailable(url); }
    Q_INVOKABLE void openLink(const QString &link, const QString &baseFile);
    bool writableWorkspace() const { return !m_preview && !m_root.isEmpty(); }
    QString rootPath() const { return m_root; }
    QVariantList entries() const { return m_entries; }
    QVariantList tabs() const;
    int activeTab() const { return m_active; }
    QString activePath() const;
    QString source() const;
    EditorDocument *document() const;
    Q_INVOKABLE EditorDocument *documentAt(int index) const { return index>=0 && index<m_files.size() ? m_files[index].document : nullptr; }
    bool hasUnsaved() const;
    bool exitApproved() const { return m_exitApproved; }
    Q_INVOKABLE bool saveAll();
    Q_INVOKABLE bool flushDrafts();
    Q_INVOKABLE void approveExit() { m_exitApproved=true; }
    QString language() const;
    QString error() const { return m_error; }
    Q_INVOKABLE void bindReadOnlyFolder(const QString &path);
    Q_INVOKABLE void bindFolder(const QString &path, bool preview);
    Q_INVOKABLE void refresh();
    // 命令入口复用文件树的路径边界，已打开的文件也要检查是否仍存在。
    Q_INVOKABLE bool availableFile(const QString &relative) const { return !regularWorkspaceFile(relative).isEmpty(); }
    Q_INVOKABLE void previewWorkspaceFile(const QString &relative);
    Q_INVOKABLE void pinTab(int index);
    Q_INVOKABLE void openWorkspaceFile(const QString &relative);
    Q_INVOKABLE QVariantList directoryEntries(const QString &relative) const;
    Q_INVOKABLE int revealFile(const QString &relative);
    Q_INVOKABLE void open(const QString &path);
    Q_INVOKABLE void selectTab(int index);
    Q_INVOKABLE void closeTab(int index, bool discard=false);
signals:
    void anchorRequested(const QString &name);
    void fileActivated();
    void exitRequested();
    void closeRequested(int index);
    void contentChanged();
    void filesChanged();
    void previewChanged();
    void errorChanged();
protected:
    bool eventFilter(QObject *watched, QEvent *event) override;
private:
    QHash<QString,LanguageWorkspace*> m_languageHubs;
    bool m_exitApproved=false;
    enum TabMode { FixedTab = 0, PreviewTab = 1 };
    struct File { QString path; QString language; EditorDocument *document=nullptr; QVariantMap image; QVariantMap viewer; WorkspaceTableDocument *tableEditor=nullptr;WorkspaceNotebookDocument *notebookEditor=nullptr;WorkspacePdfAnnotations *pdfNotes=nullptr; TabMode tabMode=FixedTab; };
    struct ViewState { QList<File> files; int active=-1; };
    QHash<QString,ViewState> m_cache;
    QSet<EditorDocument*> m_documents;
    bool m_preview=false;
    QString resolve(const QString &path) const;
    QString regularWorkspaceFile(const QString &relative) const;
    void scan(const QString &directory, int depth, bool revealOnly=false);
    void fail(const QString &message);
    QString m_root;
    QString m_previewRoot;
    QString m_revealedPath;
    QString m_error;
    QVariantList m_entries;
    QList<File> m_files;
    QSet<QString> m_expanded;
    int m_active = -1;
    bool m_restoring = false;
};
}
