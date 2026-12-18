#include "account_commands.h"
#include "account_profiles.h"
#include "plugins/workbench_control/control_host.h"
#include <QJsonArray>
namespace exagent::accounts {
void registerCommands(control::Host &host) {
  auto &chat = host.chat;
  // 命令行与输入框共用接力边界。未明确确认时只返回预览，不发送、不切换。
  host.add("accounts.relay", {"session","project","workspace","profile","model","fields","confirm"},
      [&chat](const QJsonObject &p, QString *error) {
        if (!p["confirm"].isBool() || !p["fields"].isObject() || !p["profile"].isString() ||
            !p["session"].isString() || !p["project"].isString() ||
            (p.contains("workspace") && !p["workspace"].isString()) ||
            (p.contains("model") && !p["model"].isString())) {
          *error = QStringLiteral("运行参数无效。");
          return QJsonObject{};
        }
        const auto result = chat.relayModel(p.toVariantMap(),p["confirm"].toBool());
        *error = result.value("error").toString();
        return QJsonObject::fromVariantMap(result);
      });
  host.add("accounts.relay-return", {"session"}, [&chat](const QJsonObject &p, QString *error) {
    if (!p["session"].isString() || !chat.returnFromRelay(p["session"].toString()))
      *error = QStringLiteral("原会话当前不可用");
    return QJsonObject{{"session",chat.currentSessionId()}};
  });
  host.add("accounts.list", {}, [&chat](const QJsonObject &, QString *) {
    return QJsonObject{
        {"items",
         QJsonArray::fromVariantList(
             chat.agent()->accountProfiles()->property("rows").toList())}};
  });
  host.add(
      "accounts.create", {"kind", "name", "credentialFile", "model", "scope"},
      [&chat](const QJsonObject &p, QString *error) {
        auto *profiles =
            qobject_cast<accounts::Profiles *>(chat.agent()->accountProfiles());
        const auto id =
            profiles->create(p["kind"].toInt(), p["name"].toString(),
                             p["credentialFile"].toString(),
                             p["model"].toString(), p["scope"].toString());
        if (id.isEmpty())
          *error = profiles->error();
        return QJsonObject{{"id", id}};
      });
  host.add(
      "accounts.select", {"id", "model", "automatic"},
      [&chat](const QJsonObject &p, QString *error) {
        if (!p["automatic"].isBool() ||
            !chat.agent()->useProfile(p["id"].toString(), p["model"].toString(),
                                      p["automatic"].toBool()))
          *error = QStringLiteral("账号切换失败，请核对模型、权限和账号状态。");
        return QJsonObject{{"selected", chat.agent()->selectedProfile()},
                           {"running", chat.agent()->runningProfile()}};
      });
}
} // namespace exagent::accounts
