#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
// 产物是按任务与内容摘要保存的快照，不把模型宣称的路径当作已经存在的文件。
QJsonObject publishNodeOutputs(const QString &root,const QJsonObject &task,const QString &workspace,QString *error,bool &reused);
QJsonObject nodeOutputs(const QString &root,const QString &task,const QString &digest);
}
