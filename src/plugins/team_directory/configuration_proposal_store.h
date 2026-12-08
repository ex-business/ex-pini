#pragma once
#include <QJsonObject>
namespace exagent::teams::proposal {
enum class State : int { Pending = 0, Applied = 1, Invalid = 2 };
// 0 待核对、1 已应用；意图先落盘，崩溃后按目标摘要对账，不盲目重放。
QJsonObject readReceipt(const QString &key, QString *error);
bool writeReceipt(const QString &key, const QJsonObject &record,
                  QString *error);
QString receiptPath(const QString &key);
} // namespace exagent::teams::proposal
