#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "requirement_document_notes.h"
#include <QJsonArray>
#include <QTextDocument>
#include <QUuid>

namespace exagent::teams {
using namespace runtime_detail;
QString TeamRuntime::newRequirementNoteRequestId() const {
    // 界面保留一次提交的请求标识，失败重试不重复追加批注。
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}
QVariantMap TeamRuntime::requirementDocumentNotes(const QString &id, int revision) const {
    const auto parent=find(m_data,"requirements",id);
    const auto *project=m_host.chat.projects()->catalog.find(parent["project"].toString());
    const auto versions=parent["versions"].toArray();
    if (!project || project->kind()!=ProjectKind::Normal || revision<1 || revision>versions.size())
        return {{"error",QStringLiteral("需求版本已变化，请重新打开后编辑。")}};
    const auto digest=orchestration::RequirementDocumentNotes::digest(versions[revision-1].toObject());
    QString error;
    const auto root=orchestration::RequirementDocumentNotes(m_store.directory()).read(&error);
    QVariantList notes;
    for (const auto &v : root["notes"].toArray()) {
        const auto note=v.toObject();
        if (note["requirement"]==id && note["project"]==project->id && note["revision"]==revision && note["digest"]==digest)
            notes.append(note.toVariantMap());
    }
    return {{"digest",digest},{"notes",notes},{"error",error}};
}
bool TeamRuntime::annotateRequirementDocument(const QVariantMap &request) {
    auto input=QJsonObject::fromVariantMap(request);
    m_versionError.clear();
    // 宿主所有权保护需求和批注写入；重新读冻结修订，不信任界面缓存的版本与项目。
    if (!writable()) m_versionError=QStringLiteral("请在可写项目中管理交付版本。");
    const auto runtime=m_versionError.isEmpty()?m_store.read(&m_versionError):QJsonObject{};
    const auto parent=find(runtime,"requirements",input["requirement"].toString());
    const auto versions=parent["versions"].toArray();
    const auto version=versions.isEmpty()?QJsonObject{}:versions.last().toObject();
    const auto *project=m_host.chat.projects()->catalog.find(parent["project"].toString());
    if (m_versionError.isEmpty() && (input.size()!=6 || !project || project->kind()!=ProjectKind::Normal
        || project->id==ProjectCatalog::inboxId() || input["revision"]!=version["revision"]
        || input["digest"]!=orchestration::RequirementDocumentNotes::digest(version)
        || !input["quote"].isString() || !input["text"].isString()))
        m_versionError=QStringLiteral("文档版本已变化或不属于此版本，请重新打开成果后批注。");
    if (m_versionError.isEmpty()) {
        QTextDocument plain;
        plain.setMarkdown(version["description"].toString()+"\n\n"+version["acceptance"].toString());
        // 富文本选择返回显示文字，按相同 Markdown 解析核对，不能凭客户端引用伪造原文。
        if (!input["quote"].toString().isEmpty() && !plain.toPlainText().contains(input["quote"].toString()))
            m_versionError=QStringLiteral("文档批注参数无效。");
    }
    bool ok=false;
    if (m_versionError.isEmpty()) {
        input["project"]=project->id; input["createdAt"]=now();
        ok=orchestration::RequirementDocumentNotes(m_store.directory()).append(input,&m_versionError);
    }
    emit changed();
    return ok;
}
}
