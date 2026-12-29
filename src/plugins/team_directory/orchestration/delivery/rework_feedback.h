#pragma once
#include <QJsonObject>
#include <QVariantList>
#include <functional>

namespace exagent::teams::delivery {
int relevance(const QString &goal,const QJsonObject &entry);
QVariantList experienceRows(const QJsonObject &root,const QJsonObject &run);
enum class FeedbackUse { Repair, History, Detail };
// 本轮反馈只取已授权的依赖。跨任务经验由调用方另行核对项目知识和成果读取权限。
QString reworkFeedback(const QJsonObject &root, const QJsonObject &task,
                       const QJsonObject &binding, FeedbackUse use, int budget,
                       const std::function<bool(const QJsonObject &)> &validate = {});
}
