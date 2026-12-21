#include "control_cli.h"
#include <QCoreApplication>
#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <cstdio>

namespace {
int usageError(const QString &message) {
  QJsonObject out{
      {"ok", false},
      {"error", QJsonObject{{"code", -32602}, {"message", message}}}};
  std::puts(QJsonDocument(out).toJson(QJsonDocument::Compact).constData());
  return 2;
}
} // namespace
int main(int argc, char **argv) {
  QCoreApplication app(argc, argv);
  // 与桌面进程共用本机认证目录，不创建第二个数据宿主。
  app.setOrganizationName("EX Business");
  app.setApplicationName("EX Agent Code");
  auto args = app.arguments().mid(1);
  QStringList endpoint;
  int i = args.indexOf("--endpoint");
  if (i >= 0) {
    if (args.count("--endpoint") != 1 || i + 1 >= args.size() ||
        !QDir::isAbsolutePath(args[i + 1]))
      return usageError("请指定唯一的绝对路径 --endpoint。");
    endpoint << "--endpoint" << args[i + 1];
    args.removeAt(i + 1);
    args.removeAt(i);
  }
  args.removeAll("--json");
  if (args.isEmpty() || args == QStringList{"--help"} ||
      args == QStringList{"help"}) {
    std::puts("pini skill list [module]\n"
              "pini skill describe <module.action>\n"
              "pini skill call <module.action> [JSON | --stdin]\n"
              "pini list [module]\n"
              "pini describe <module> <action>\n"
              "pini <module> <action> [JSON | --stdin] [--endpoint "
              "<absolute-path>] [--json]\n"
              "pini projects list\n"
              "pini flows preview --stdin\n"
              "默认输出一行 JSON。退出码 0 成功，2 参数错误，3 无法连接，4 "
              "业务拒绝，5 结果未知，禁止自动重放。");
    return 0;
  }
  if (args == QStringList{"--version"}) {
    std::puts(R"({"ok":true,"result":{"name":"pini","protocol":1}})");
    return 0;
  }
  static const QRegularExpression name("^[a-zA-Z][a-zA-Z0-9_-]*$");
  auto valid = [](const QString &s) { return name.match(s).hasMatch(); };
  // 技能只是标准 CLI 的入口。保持同一端点、类型协商、认证和错误码，不代理任意脚本。
  const bool skill = args.first() == "skill";
  if (skill) {
    args.removeFirst();
    const auto verb = args.value(0);
    if (verb == "call") {
      args.removeFirst();
      if (args.isEmpty() || (args.first() != "capabilities" && !args.first().contains('.')) ||
          args.last() == "--help")
        return usageError("用法：pini skill call 模块.动作 [JSON | --stdin]");
    } else if (verb != "list" && verb != "describe") {
      return usageError("请指定 skill list、describe 或 call。");
    }
  }
  QStringList call;
  if (args.first() == "list") {
    if (args.size() > 2 || (args.size() == 2 && !valid(args[1])))
      return usageError("用法：pini list [模块]");
    call << (skill ? "skills.operations" : "commands.list");
    if (args.size() == 2)
      call << QString::fromUtf8(
          QJsonDocument(QJsonObject{{"prefix", args[1] + "."}})
              .toJson(QJsonDocument::Compact));
  } else if (args == QStringList{"capabilities"}) {
    call << "capabilities";
  } else {
    bool describe = args.first() == "describe";
    if (describe)
      args.removeFirst();
    // 兼容多级动作 automations.background.status，目录返回值可原样用于调用。
    if (!args.isEmpty() && args.last() == "--help") {
      args.removeLast();
      describe = true;
    }
    if (args.isEmpty())
      return usageError("请指定命令名称。");
    auto method = args.takeFirst();
    if (!method.contains('.') && method != "capabilities" && !args.isEmpty())
      method += "." + args.takeFirst();
    if ((method != "capabilities" && !method.contains('.')) ||
        args.size() > (describe ? 0 : 1))
      return usageError("用法：pini [describe] <模块> <动作> [JSON | --stdin]");
    for (const auto &part : method.split('.'))
      if (!valid(part))
        return usageError("命令名称无效。");
    if (describe)
      call << (skill ? "skills.describe" : "commands.describe")
           << QString::fromUtf8(QJsonDocument(QJsonObject{{"method", method}})
                                    .toJson(QJsonDocument::Compact));
    else {
      call << method;
      if (!args.isEmpty())
        call << args.last();
    }
  }
  return exagent::control::runCli(call + endpoint, true);
}
