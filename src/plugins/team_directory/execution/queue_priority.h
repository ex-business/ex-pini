#pragma once
#include <QHash>
#include <QString>

namespace exagent::teams::queuePriority {
// 等待保护只影响候选排序，不绕过依赖、权限、目录或容量检查。
inline constexpr qint64 protectedAfterMs=90000;
template<class Candidate>
bool earlier(const Candidate &a,const Candidate &b,const QHash<QString,QString> &lastStart) {
    if (a.age>=protectedAfterMs || b.age>=protectedAfterMs) return a.age>b.age;
    if (a.round!=b.round) return a.round<b.round;
    if (a.load!=b.load) return a.load<b.load;
    if (lastStart.value(a.workflow)!=lastStart.value(b.workflow))
        return lastStart.value(a.workflow)<lastStart.value(b.workflow);
    return a.unlocks>b.unlocks;
}
}
