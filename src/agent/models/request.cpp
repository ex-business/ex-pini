#include "request.h"
#include "agent/runtime_run.h"
#include "agent/cli/session_binding.h"

namespace exagent::models {
void bindProfile(QVariantMap &config, const QString &requested, const QJsonObject &selected)
{
    const auto profile = selected["id"].toString();
    config.insert("account", selected["kind"].toInt());
    config.insert("credentialFile", selected["credentialFile"].toString());
    if (profile == requested) return;

    // 限额切号只恢复目标账号的线程字段，不能从历史绑定覆盖当前模型、凭据与授权。
    const auto binding = config.value("profileBindings").toMap().value(profile).toMap();
    for (const auto key : {"threadId", "identity", "boundAccount", "boundCwd", "responseId", "apiCwd"}) {
        if (binding.contains(key)) config.insert(key, binding.value(key));
        else config.remove(key);
    }
}

QJsonObject Request::envelope(int account) const
{
    return {{"conversationId", conversation}, {"runId", run}, {"cwd", directory}, {"account", account}};
}

QJsonObject Request::managed(const QVariantMap &config, const QJsonObject &profile, const QString &home,
                             bool configuration, bool team, const context::Turn &turn) const
{
    const int kind = config["account"].toInt();
    auto request = envelope(kind);
    request.insert("terminalPolicy", config["terminalPolicy"].toInt());
    request.insert("model", config["model"].toString());
    request.insert("write", config["write"].toBool());
    request.insert("fullAccess", config["fullAccess"].toBool());
    request.insert("identity", config["identity"].toString());
    request.insert("profileId", profile["id"].toString());
    request.insert("accountHome", home);
    if (configuration && (kind == agent::SystemCodex || kind == agent::DedicatedCodex)) {
        request.insert("configurationEffort", "medium");
        team = true;
    }
    if (team) request.insert("teamMode", 1);

    // 只传目标协议需要的绑定信息，账号或目录变化时不复用其他线程。
    if (kind == agent::OpenAIResponses) {
        request.insert("credentialFile", config["credentialFile"].toString());
        if (config["apiCwd"].toString() == directory)
            request.insert("responseId", config["responseId"].toString());
    } else if (kind == agent::ModelGateway) {
        request.insert("gateway", profile["gateway"]);
        request.insert("credentialFile", profile["credentialFile"]);
        request.insert("engine", QStringLiteral("模型 API"));
    } else {
        if (config["boundAccount"].toInt() == kind && config["boundCwd"].toString() == directory)
            request.insert("threadId", config["threadId"].toString());
        if (kind == agent::AcpNative) {
            request.insert("acp", profile["acp"]);
            request.insert("engine", QStringLiteral("ACP Agent"));
        }
    }
    turn.attachTo(request);
    return request;
}

QJsonObject Request::native(const QJsonObject &source, const QVariantMap &binding,
                            const context::Turn &turn) const
{
    const bool pi = source["provider"] == cli::Pi;
    auto request = envelope(pi ? agent::PiNative : agent::ClaudeNative);
    request.insert("source", source);
    request.insert("program", binding["program"].toString());
    request.insert("model", binding["model"].toString());
    request.insert("write", binding["write"].toBool());
    request.insert("fullAccess", binding["fullAccess"].toBool());
    request.insert("engine", pi ? QStringLiteral("Pi") : QStringLiteral("Claude Code"));
    turn.attachTo(request);
    return request;
}

QJsonObject Request::reconcile(const QVariantMap &activity, const QString &profile, const QString &home) const
{
    // 对账只携带原回合身份，不能附加新指令或复用当前草稿。
    auto request = envelope(activity["account"].toInt());
    request.insert("reconcile", true);
    for (const auto key : {"identity", "threadId", "turnId"})
        request.insert(key, activity[key].toString());
    request.insert("profileId", profile);
    request.insert("accountHome", home);
    return request;
}
}
