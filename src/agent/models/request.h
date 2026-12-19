#pragma once
#include "agent/context/engine.h"

namespace exagent::models {
void bindProfile(QVariantMap &config, const QString &requested, const QJsonObject &selected);

// 仅包含宿主核验过的运行标识，不从消息正文读取账号或工具权限。
struct Request {
    QString conversation;
    QString run;
    QString directory;

    QJsonObject managed(const QVariantMap &config, const QJsonObject &profile, const QString &home,
                        bool configuration, bool team, const context::Turn &turn) const;
    QJsonObject native(const QJsonObject &source, const QVariantMap &binding,
                       const context::Turn &turn) const;
    QJsonObject reconcile(const QVariantMap &activity, const QString &profile, const QString &home) const;

private:
    QJsonObject envelope(int account) const;
};
}
