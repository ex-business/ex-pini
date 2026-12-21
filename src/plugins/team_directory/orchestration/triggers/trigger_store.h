#pragma once
#include <QJsonObject>
#include <QString>
#include <functional>
namespace exagent::teams::orchestration {
enum class TriggerKind : int { Manual = 1, Message = 2, Schedule = 3, System = 4, Condition = 5, Delegation = 6 };
enum class ResultOutlet : int { Local = 1, Source = 2, Excerpt = 3 };
enum class DeliveryState : int { Unconfirmed=1, Written=2, Queued=3, Accepted=4, Failed=5, Pending=6 };
enum class TriggerState : int { Draft = 0, Enabled = 1, Paused = 2 };
enum class RouteMode : int { NewGoal = 1, ContinueObject = 2 };
enum class TriggerEventState : int { Queued = 0, Dispatching = 1, Running = 2, Complete = 3, Unknown = 4, Failed = 5, Pending = 6, Held = 7 };
// 路由账本与团队执行账本分离；事件先持久化再派发，未知结果绝不自动重放。
class TriggerStore {
public:
    explicit TriggerStore(QString directory);
    QJsonObject read(QString *error) const;
    bool update(const std::function<bool(QJsonObject &,QString *)> &change,QString *error);
    static bool valid(const QJsonObject &root);
    static bool validTrigger(const QJsonObject &record,QString *error);
private:
    QString m_directory;
};
}
