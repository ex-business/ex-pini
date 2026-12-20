#pragma once
#include "transfer_commands.h"
#include "task_commands.h"
#include "git_commands.h"
#include "session_commands.h"
#include "control_host.h"
#include "editor_commands.h"
#include "plugins/global_navigation/navigation_guard.h"
#include <QJsonDocument>
#include <QPointer>
namespace exagent::control {
// 只有已装载的桌面贡献 UI
// 业务命令。固定桥接函数和内置目录，不接受调用方提供的对象路径、方法名或脚本。
inline void registerProjectActions(Host &host) {
  registerSessionActions(host);
  registerTransferActions(host);
  registerTaskCenter(host);
  registerGitActions(host);
}
// 窗口和编辑器操作需返回原桌面执行，不能在后台另建编辑器。
template<class Registry> inline void registerDesktop(Registry &host,QObject *window) {
  registerEditor(
      host,
      window->property("commandWorkspace").value<WorkspaceController *>());
  const auto catalog =
      QJsonDocument::fromJson(
          window->property("desktopCommandCatalog").toString().toUtf8())
          .object();
  for (auto it = catalog.begin(); it != catalog.end(); ++it) {
    const auto name = it.key();
    const auto entry = it.value().toObject();
    if (host.hasMethod(name) || entry["description"].toString().isEmpty() ||
        !entry["fields"].isObject())
      continue;
    host.addTyped(
        name, entry["description"].toString(), entry["fields"].toObject(),
        [name, root = QPointer<QObject>(window), read = entry["read"].toBool()](
            const QJsonObject &input, QString *error) {
          if (!root || (!read && NavigationGuard().blocked())) {
            *error = QStringLiteral("桌面尚未就绪或有待处理的模态窗口。");
            return QJsonObject{};
          }
          QString output;
          const auto params = QString::fromUtf8(
              QJsonDocument(input).toJson(QJsonDocument::Compact));
          if (!QMetaObject::invokeMethod(
                  root.data(), "desktopCommand", Qt::DirectConnection,
                  Q_RETURN_ARG(QString, output), Q_ARG(QString, name),
                  Q_ARG(QString, params)) ||
              output.size() > 262144 || output.toUtf8().size() > 262144) {
            *error = QStringLiteral(
                "桌面命令返回异常或超出范围，请先核对实际状态。");
            return QJsonObject{};
          }
          const auto doc = QJsonDocument::fromJson(output.toUtf8());
          if (!doc.isObject()) {
            *error = QStringLiteral("桌面未返回有效结果。");
            return QJsonObject{};
          }
          const auto result = doc.object();
          *error = result["failure"].toString();
          return result;
        });
  }
}
} // namespace exagent::control
