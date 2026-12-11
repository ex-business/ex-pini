#include "../team_runtime.h"
#include "../runtime_helpers.h"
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
    QString error;QJsonObject conversation;
    if(!task["run"].toString().isEmpty())conversation=m_host.chat.conversationRunSnapshot(binding["session"].toString(),task["run"].toString(),after,&error);
    return {{"task",row},{"document",document},{"files",files},{"conversation",conversation.toVariantMap()},{"conversationError",error},{"session",binding["session"].toString()}};
}
}
