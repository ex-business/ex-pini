#pragma once
#include <QJsonObject>
namespace exagent::teams::proposal {
enum class State : int { Pending = 0, Applied = 1, Invalid = 2 };
// 仅“绑定后整理草稿”有此状态。1 明确未发，可按原回合恢复；2 开始提交，结果待核对；3 已获本机回合号。
enum class DraftContinuation : int { Prepared = 1, Checking = 2, Submitted = 3 };
// 0 待核对、1 已应用；意图先落盘，崩溃后按目标摘要对账，不盲目重放。
QJsonObject readReceipt(const QString &key, QString *error);
bool writeReceipt(const QString &key, const QJsonObject &record,
                  QString *error);
QString receiptPath(const QString &key);
} // namespace exagent::teams::proposal
