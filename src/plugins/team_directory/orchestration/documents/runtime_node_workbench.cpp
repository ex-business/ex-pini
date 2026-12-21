#include "plugins/team_directory/team_runtime.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "node_outputs.h"
#include <QCryptographicHash>
#include <QFileInfo>
#include <QUrl>
namespace exagent::teams {
QVariantMap TeamRuntime::projectNodeDetails(const QString &release,const QString &taskId,const QString &after) {
    // 复用版本冻结的任务归属，拒绝凭会话或文件路径跨项目读取。
    QJsonObject version;for(const auto &v:m_versionData["releases"].toArray())if(v.toObject()["id"]==release)version=v.toObject();
    if(version.isEmpty())return {{"error",QStringLiteral("版本不存在。")}};
    QVariantMap row;for(const auto &v:projectVersionBoard(version["project"].toString()))if(v.toMap()["id"]==release)for(const auto &item:v.toMap()["tasks"].toList())if(item.toMap()["id"]==taskId)row=item.toMap();
    if(row.isEmpty())return {{"error",QStringLiteral("节点不属于当前版本。")}};
    const auto task=runtime_detail::find(m_data,"tasks",taskId),binding=runtime_detail::find(m_data,"bindings",task["binding"].toString());
    if(binding["project"]!=version["project"])return {{"error",QStringLiteral("节点会话归属不匹配。")}};
    const auto document=projectVersionDocument(release,taskId);
    QVariantList files;for(const auto &v:document.value("outputs").toMap().value("items").toList()){auto file=v.toMap();const QFileInfo path(QUrl(file.value("url").toString()).toLocalFile());file["directory"]=path.canonicalPath();files.append(file);}
    // 独立验收有专属会话，消息快照和跳转必须指向执行本轮任务的同一会话。
    // 版本归属不能替代实时会话授权，撤权后既不读历史，也不暴露跳转标识。
    LocalAssignmentContext access;
    QString error;
    const bool readable = context(binding["assignment"].toString(), binding["grant"].toString(),
                                  task["workspace"].toString(), "conversation.read", &access, &error);
    const auto session = readable ? runtime_detail::executionSession(task, binding) : QString{};
    QJsonObject conversation;
    if (!session.isEmpty() && !task["run"].toString().isEmpty())
        conversation = m_host.chat.conversationRunSnapshot(session, task["run"].toString(), after, &error);
    return {{"task",row},{"document",document},{"files",files},{"conversation",conversation.toVariantMap()},{"conversationError",error},{"session",session}};
}
}
