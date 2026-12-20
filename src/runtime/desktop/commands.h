#pragma once
#include "plugins/workbench_control/desktop_commands.h"
namespace exagent::runtime::desktop {
// 窗口仅提供已有命令目录中的处理器，项目逻辑继续在工作台宿主内运行。
struct WindowCommands {
  QObject *chat = nullptr;
  QHash<QString, control::Host::Handler> handlers;
  QVariantMap catalog;
  bool hasMethod(const QString &name) const { return handlers.contains(name); }
  void addTyped(const QString &name, const QString &desc,
                const QJsonObject &types, control::Host::Handler callback) {
    catalog[name] =
        QVariantMap{{"description", desc}, {"types", types.toVariantMap()}};
    handlers.insert(name, std::move(callback));
  }
  QVariantMap invoke(const QString &name, const QVariantMap &params) {
    QString error;
    QJsonObject result;
    if (name.isEmpty())
      result["blocked"] = NavigationGuard().blocked();
    else if (handlers.contains(name))
      result = handlers[name](QJsonObject::fromVariantMap(params), &error);
    else
      error = QStringLiteral("桌面未提供此命令。");
    return {{"result", result.toVariantMap()}, {"error", error}};
  }
};
} // namespace exagent::runtime::desktop
