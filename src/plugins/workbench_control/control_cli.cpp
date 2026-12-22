#include "control_cli.h"
#include "infrastructure/ipc/rpc_channel.h"
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QStandardPaths>
#include <cstdio>
#ifdef Q_OS_UNIX
#include <unistd.h>
#endif

namespace exagent::control {
QString descriptorPath() { return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + "/control.json"; }
int runCli(QStringList args, bool standard)
{
    args.removeAll("--json");
    QString endpoint = descriptorPath();
    const int option = args.indexOf("--endpoint");
    if (option >= 0 && option + 1 < args.size()) { endpoint = args[option + 1]; args.removeAt(option + 1); args.removeAt(option); }
    const auto method = args.isEmpty() ? QStringLiteral("help") : args.takeFirst();
    if (method == "help" || method == "--help") {
        std::puts("ex-agent-code control <method> [JSON | --stdin] [--json]\n"
                  "  commands.list | commands.describe  查询当前实例的完整命令和参数\n"
                  "  acp.create | acp.configure  创建或配置本机ACP连接；账号选择沿用accounts.select\n"
                  "  capabilities | projects.list | projects.create | projects.open\n"
                  "  groups.scan | groups.scan-result | groups.cancel-scan | groups.import | groups.list | groups.create-folder | groups.archive | groups.restore | groups.remove-member | groups.delete\n"
                  "  workspaces.list | workspaces.bind | workspaces.checkpoint\n"
                  "  teams.plan-template | teams.plan-request | teams.plan-preview | teams.plan-create | teams.plan-approve | teams.workflows | teams.replanning | teams.review-changes | teams.workflow-action | teams.workflow-show\n"
                  "  sessions.list | sessions.create | sessions.select | sessions.show | sessions.send | runs.show\n"
                  "  automations.list | automations.get | automations.create | automations.update | automations.set | automations.archive | automations.restore\n"
                  "  automations.run | automations.runs | automations.approval | automations.decide | automations.stop\n"
                  "  automations.engine | automations.preview | automations.preview-result | automations.background.status | automations.background.set | automations.background.handoff\n"
                  "  skills.list | skills.get | skills.run\n"
                  "  sharing.offer | sharing.status | sharing.grant | sharing.reclaim | sharing.invites | sharing.cancel-invite | sharing.close | sharing.audit\n"
                  "  mobile.status | mobile.start | mobile.stop | mobile.offer | mobile.devices | mobile.revoke\n"
                  "  ssh.hosts | ssh.add | ssh.probe | ssh.bind | ssh.check | ssh.worktree | ssh.workspaces\n"
                  "  ssh.run | ssh.read | ssh.runs | ssh.request | ssh.disconnect\n"
                  "  ssh.terminal | ssh.file-open | ssh.file-sync | ssh.file-compare | ssh.file-rebase\n"
                  "  ssh.deploy | ssh.deployment | ssh.deployment-start | ssh.deployment-status | ssh.deployment-stop\n"
                  "  ssh.transfer | ssh.transfer-request | ssh.transfer-cancel\n"
                  "  ssh.pairs | ssh.pair-probe | ssh.pair-create | ssh.pair-call | ssh.peer\n"
                  "  bots.list | bots.create | bots.get | bots.prepare | bots.update | bots.set | bots.open | bots.new-chat | bots.send\n"
                  "  bots.memory | bots.save-memory | bots.route | bots.adopt-native | bots.channel-list | bots.channel-add | bots.channel-set\n"
                  "  bots.channel-start | bots.channel-stop | bots.channel-status | bots.channel-events | bots.channel-activity | bots.channel-retry | bots.channel-revoke\n"
                  "  plugins.list | plugins.inspect | plugins.install | plugins.upgrade | plugins.get\n"
                  "  plugins.approve | plugins.enable | plugins.rollback | plugins.invoke | plugins.panels | plugins.panel\n"
                  "  plugins.request | plugins.workers | plugins.stop-worker | plugins.sources | plugins.add-source\n"
                  "  plugins.browse | plugins.acquire | plugins.acquisition | plugins.cancel-acquisition\n"
                  "  --endpoint <file>  连接指定隔离实例的 control.json\n"
                  "  参数及返回值使用 JSON，对象 ID 由 list 命令获取。");
        return 0;
    }
    // 原 control 调用方沿用旧返回值，pini 将连接失败与已派发但结果未知分开。
    const auto status = [standard](int code) {
        if (!standard || code == -32602 || code == -32601) return 2;
        if (code == -32001) return 3;
        if (code == -32002) return 5;
        return 4;
    };
    auto fail = [status](int code, const QString &message) {
        const QJsonObject body{{"ok", false}, {"error", QJsonObject{{"code", code}, {"message", message}}}};
        std::puts(QJsonDocument(body).toJson(QJsonDocument::Compact).constData());
        return status(code);
    };
    if (args.size() > 1) return fail(-32602, QStringLiteral("请提供单个 JSON 对象或 --stdin。"));
    // 发布需回传不可变历史与技能确认。仅流程保存扩大输入，给 JSON-RPC 信封预留 1 KiB。
    const qsizetype inputLimit = method == "teams.graph-save" ? ipc::MaxFrame - 1024 : 64 * 1024;
    QByteArray input;
    if (args.value(0) == "--stdin") {
        QFile stream;
        if (!stream.open(stdin, QIODevice::ReadOnly)) return fail(-32602, QStringLiteral("无法读取标准输入。"));
        while (input.size() < inputLimit + 1) {
            auto bytes = stream.read(inputLimit + 1 - input.size());
            if (bytes.isEmpty()) {
                if (stream.error() != QFileDevice::NoError) return fail(-32602, QStringLiteral("读取标准输入失败。"));
                break;
            }
            input += bytes;
        }
    } else input = args.value(0, "{}").toUtf8();
    const auto invalid = [&] { return fail(-32602, QStringLiteral("参数必须是 %1 KiB 内的 JSON 对象。").arg(inputLimit / 1024)); };
    if (input.size() > inputLimit) return invalid();
    const auto document = QJsonDocument::fromJson(input);
    if (!document.isObject() || (method == "teams.graph-save" && document.toJson(QJsonDocument::Compact).size() > inputLimit))
        return invalid();
    QFile file(endpoint);
    const QFileInfo info(endpoint);
    if (!info.isAbsolute() || info.isSymLink() || info.size() > 4096 || !file.open(QIODevice::ReadOnly))
        return fail(-32001, QStringLiteral("未找到可用的 EX 桌面实例，请先打开应用。"));
    const auto exposed = QFileDevice::ReadGroup | QFileDevice::WriteGroup | QFileDevice::ExeGroup
        | QFileDevice::ReadOther | QFileDevice::WriteOther | QFileDevice::ExeOther;
    if (info.permissions() & exposed) return fail(-32001, QStringLiteral("桌面连接文件权限过宽，请重启 EX 修复连接文件。"));
#ifdef Q_OS_UNIX
    if (info.ownerId() != uint(getuid())) return fail(-32001, QStringLiteral("桌面连接文件不属于当前用户。"));
#endif
    const auto descriptor = QJsonDocument::fromJson(file.read(4097)).object();
    if (descriptor["version"].toDouble(-1) != 1 || descriptor["token"].toString().size() != 64
        || !descriptor["socket"].toString().startsWith("ex-control-")) return fail(-32001, QStringLiteral("桌面连接描述无效。"));
    auto *socket = new QLocalSocket;
    ipc::RpcChannel channel(socket);
    QEventLoop loop;
    QJsonObject output;
    int result = 2;
    QString hello, request;
    QObject::connect(socket, &QLocalSocket::connected, &loop, [&] {
        QJsonObject auth{{"version", 1}, {"token", descriptor["token"]}};
        if (standard) auth["schemaVersion"] = 1;
        hello = channel.request("control.hello", auth);
        if (hello.isEmpty()) loop.quit();
    });
    QObject::connect(&channel, &ipc::RpcChannel::responseReceived, &loop, [&](const QString &id, const QJsonValue &value) {
        if (id == hello) {
            request = channel.request(method, document.object(), 10000);
            if (request.isEmpty()) loop.quit();
        } else if (id == request) {
            output = {{"ok", true}, {"result", value}};
            result = 0;
            loop.quit();
        }
    });
    QObject::connect(&channel, &ipc::RpcChannel::requestFailed, &loop, [&](const QString &, int code, const QString &message) {
        // 握手期间尚未派发业务命令，退出后按连接失败处理。
        if (standard && request.isEmpty()) { loop.quit(); return; }
        if (standard && code == -32001 && !request.isEmpty()) code = -32002;
        if (standard) result = status(code);
        output = {{"ok", false}, {"error", QJsonObject{{"code", code}, {"message", message}}}};
        loop.quit();
    });
    QObject::connect(&channel, &ipc::RpcChannel::disconnected, &loop, &QEventLoop::quit);
    QObject::connect(socket, &QLocalSocket::errorOccurred, &loop, &QEventLoop::quit);
    QTimer::singleShot(12000, &loop, &QEventLoop::quit);
    socket->connectToServer(descriptor["socket"].toString());
    loop.exec();
    if (standard && output.isEmpty() && request.isEmpty()) return fail(-32001, QStringLiteral("无法连接或认证桌面实例，命令未发送。"));
    if (output.isEmpty()) return fail(-32002, QStringLiteral("桌面连接中断或超时，修改结果待核对，请勿自动重放。"));
    std::puts(QJsonDocument(output).toJson(QJsonDocument::Compact).constData());
    return result;
}
}
