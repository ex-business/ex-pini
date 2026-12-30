#include "plugins/network_workers/protocol.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::teams {
using namespace runtime_detail;
bool TeamRuntime::context(const QString &assignment, const QString &grant, const QString &workspace,
                          const QString &capability, LocalAssignmentContext *out, QString *error) {
    m_directory.reload();
    if (!m_directory.error().isEmpty()) {
        *error = m_directory.error();
        return false;
    }
    const auto all = projectCapabilities();
    if (!resolveLocalAssignment(QJsonObject::fromVariantMap(m_directory.data()), assignment, grant, workspace,
                                capability, {all, all, all}, out, error))
        return false;
    const auto *w = m_host.chat.projects()->catalog.workspace(out->projectId, workspace);
    if (!w || w->state != WorkspaceState::Active || w->launch.value("host", "local") != "local" ||
        !QFileInfo(w->path).isDir()) {
        *error = QStringLiteral("授权工作区已失效，或不在当前本地实例运行。");
        return false;
    }
    return true;
}

bool TeamRuntime::validateBinding(const QJsonObject &binding, LocalAssignmentContext *out, QString *error, const QJsonObject &snapshot) {
    if (binding["state"] != 1) {
        *error = QStringLiteral("任职会话绑定尚未完成或已停用。");
        return false;
    }
    if (!context(binding["assignment"].toString(), binding["grant"].toString(),
                 binding["workspace"].toString(), "execution.run", out, error))
        return false;
    if (identityDigest(out->execution) != binding["identityDigest"].toString()) {
        *error = QStringLiteral("任职身份已变化，不能沿用原角色的模型上下文，请创建新专属会话。");
        return false;
    }
    // 先实时解析身份、执行授权与工作区。只还原业务配置，凭据、工具权限和授权始终来自当前任职。
    if (snapshot.contains("batch")) {
        const auto batch = snapshot.value("batch").toObject();
        auto &execution = out->execution;
        if (batch["binding"] != binding["id"] || batch["settings"] != binding["settingsDigest"] ||
            snapshot["member"] != execution.memberId || snapshot["team"] != execution.teamId ||
            snapshot["position"] != execution.positionId || snapshot["grade"] != execution.gradeProfileId) {
            *error = QStringLiteral("批次任职或专属会话绑定已变化，请核对原授权。");
            return false;
        }
        execution.model.adapter = snapshot["adapter"].toString();
        execution.model.modelId = snapshot["model"].toString();
        execution.profileRevision = snapshot["revision"].toInt();
        execution.skills.clear();
        for (const auto &item : snapshot["skills"].toArray()) {
            const auto pin = item.toObject();
            execution.skills.append(SkillReference{pin["id"].toString(),pin["version"].toString(),pin["digest"].toString()});
        }
    }
    const auto session = binding["session"].toString();
    const auto identity = m_host.chat.agent()->networkSessionIdentity(session);
    const auto settings = QJsonObject::fromVariantMap(m_host.chat.agent()->teamSessionSettings(session));
    const auto *workspace = m_host.chat.projects()->catalog.workspace(out->projectId, out->workspaceId);
    auto stable = settings;
    stable.remove("ready");
    if (!workspace || settings["executionCwd"].toString() != QFileInfo(workspace->path).canonicalFilePath() ||
        identity.value("project").toString() != out->projectId ||
        identity.value("workspace") != binding["workspace"].toVariant() ||
        settings["adapter"] != out->execution.model.adapter ||
        settings["model"] != out->execution.model.modelId || settings["fullAccess"] != 0 ||
        settings["autoSwitch"] != 0 || digest(stable) != binding["settingsDigest"].toString()) {
        *error = QStringLiteral("专属会话模型、目录或权限已变化，请重新核对绑定。");
        return false;
    }
    if (settings["write"] == 1) {
        LocalAssignmentContext allowed;
        if (!context(binding["assignment"].toString(), binding["grant"].toString(),
                     binding["workspace"].toString(), "repository.write", &allowed, error))
            return false;
    }
    if ((settings["adapter"] == "openai" || settings["adapter"] == "model_gateway") && settings["tools"] != 0) {
        *error = QStringLiteral("团队 OpenAI 执行仅开放受工作区约束的文件工具，不开放任意 Shell。");
        return false;
    }
    if ((settings["adapter"] != "openai" && settings["adapter"] != "model_gateway") && settings["write"] == 1 && !nativeWriteAllowed(binding, error))
        return false;
    const auto extension = m_host.chat.agent()->sessionExtension(session, "micro-team");
    if (extension.value("binding") != binding["id"].toVariant()) {
        *error = QStringLiteral("专属会话任职身份不一致。");
        return false;
    }
    return true;
}

bool TeamRuntime::nativeWriteAllowed(const QJsonObject &binding, QString *error) {
    // 原生 CLI 无逐工具拦截协议，不能把部分写权限伪装成精细工具沙箱。
    // 只有显式授予全部变更能力的任职可使用其可写模式，否则保持只读。
    for (const auto &cap : {"repository.write", "artifact.write", "review.create", "git.stage", "git.commit",
                            "git.push", "git.merge", "knowledge.propose"}) {
        LocalAssignmentContext allowed;
        if (!context(binding["assignment"].toString(), binding["grant"].toString(),
                     binding["workspace"].toString(), cap, &allowed, error))
            return false;
    }
    return true;
}

QString TeamRuntime::bind(const QVariantMap &request) {
    return bindAssignment(request, {});
}

QString TeamRuntime::bindAssignment(const QVariantMap &request, const QString &setupId, bool sharedTeam) {
    auto p = QJsonObject::fromVariantMap(request);
    const QSet<QString> fields{"assignment", "grant", "workspace", "session", "profile"};
    for (auto it = p.begin(); it != p.end(); ++it)
        if (!fields.contains(it.key())) {
            m_error = QStringLiteral("绑定包含未知字段。");
            emit changed();
            return {};
        }
    LocalAssignmentContext ctx;
    if (!writable() || !context(p["assignment"].toString(), p["grant"].toString(), p["workspace"].toString(),
                                "execution.run", &ctx, &m_error)) {
        emit changed();
        return {};
    }
    reload();
    if (!m_error.isEmpty())
        return {};
    // 仅已确认的复用允许同一任职跨项目建专属会话。落盘时再次核验真实路径，拒绝同目录和嵌套授权。
    const auto conflicts=[&](const QJsonObject &other) {
        if (other["assignment"]!=p["assignment"]) return false;
        if (!sharedTeam || other["project"]==ctx.projectId || other["workspace"]==ctx.workspaceId)
            return true;
        const auto &catalog=m_host.chat.projects()->catalog;
        const auto *a=catalog.workspace(ctx.projectId,ctx.workspaceId);
        const auto *b=catalog.workspace(other["project"].toString(),other["workspace"].toString());
        if (!a || !b) return true;
        const auto left=QFileInfo(a->path).canonicalFilePath().toCaseFolded();
        const auto right=QFileInfo(b->path).canonicalFilePath().toCaseFolded();
        return left.isEmpty() || right.isEmpty() || left==right || left.startsWith(right+"/") || right.startsWith(left+"/");
    };
    for (const auto &v : m_data["bindings"].toArray()) {
        const auto b = v.toObject();
        if ((!setupId.isEmpty() && (b["id"] == setupId || conflicts(b))) ||
            (b["state"] == 1 && b["assignment"] == p["assignment"] && b["workspace"] == p["workspace"])) {
            m_error = QStringLiteral("此任职工作区已有专属会话，请使用现有绑定。");
            emit changed();
            return {};
        }
    }
    auto session = p["session"].toString();
    if (session.isEmpty()) {
        if (ctx.execution.model.adapter != "codex" && ctx.execution.model.adapter != "openai" && ctx.execution.model.adapter != "model_gateway") {
            m_error = QStringLiteral("Pi/Claude 请先导入并配置原生聊天，再选择该专属会话。");
            emit changed();
            return {};
        }
        const auto profile = p["profile"].toString();
        if (profile.isEmpty()) {
            m_error = QStringLiteral("新建执行会话需要选择账号。");
            emit changed();
            return {};
        }
        LocalAssignmentContext write;
        QString ignored;
        bool mayWrite = context(p["assignment"].toString(), p["grant"].toString(), ctx.workspaceId,
                                "repository.write", &write, &ignored);
        if (ctx.execution.model.adapter != "openai" && ctx.execution.model.adapter != "model_gateway" && mayWrite &&
            !nativeWriteAllowed(
                {{"assignment", p["assignment"]}, {"grant", p["grant"]}, {"workspace", ctx.workspaceId}},
                &ignored)) {
            m_error = QStringLiteral(
                "原生 CLI 可写模式需要全部变更授权；请补齐授权，或关闭写权限／改用 OpenAI 文件工具。");
            emit changed();
            return {};
        }
        const auto definitions = QJsonObject::fromVariantMap(m_directory.data());
        const auto member = find(definitions, "members", ctx.execution.memberId);
        // 自主初始化先持久化任职归属，手动绑定保留原有的两阶段确认。
        QVariantMap extensions;
        if (!setupId.isEmpty())
            extensions.insert("micro-team", QVariantMap{{"binding", setupId}, {"setup", 1}});
        session = m_host.chat.createTeamConversation(
            ctx.projectId, ctx.workspaceId,
            QStringLiteral("团队 · %1").arg(member["name"].toString()).left(120), &m_error, extensions);
        if (session.isEmpty() || !m_host.chat.agent()->configureTeamConversation(
                                     session, ctx.execution.model.adapter, ctx.execution.model.modelId,
                                     profile, mayWrite, false, &m_error)) {
            emit changed();
            return {};
        }
    }
    for (const auto &v : m_data["bindings"].toArray())
        if (v.toObject()["session"] == session) {
            m_error = QStringLiteral("同一会话不能承担不同任职或工作区。");
            emit changed();
            return {};
        }
    const auto identity = m_host.chat.agent()->networkSessionIdentity(session);
    auto settings = QJsonObject::fromVariantMap(m_host.chat.agent()->teamSessionSettings(session));
    settings.remove("ready");
    const auto *boundWorkspace = m_host.chat.projects()->catalog.workspace(ctx.projectId, ctx.workspaceId);
    if (!boundWorkspace ||
        settings["executionCwd"].toString() != QFileInfo(boundWorkspace->path).canonicalFilePath() ||
        identity.value("project").toString() != ctx.projectId ||
        identity.value("workspace").toString() != ctx.workspaceId ||
        settings["adapter"] != ctx.execution.model.adapter ||
        settings["model"] != ctx.execution.model.modelId || settings["fullAccess"] != 0 ||
        settings["autoSwitch"] != 0) {
        m_error = QStringLiteral("会话需匹配任职模型与项目工作区，关闭完全访问和自动切号。");
        emit changed();
        return {};
    }
    LocalAssignmentContext write;
    QString ignored;
    if (settings["write"] == 1 && !context(p["assignment"].toString(), p["grant"].toString(), ctx.workspaceId,
                                           "repository.write", &write, &ignored)) {
        m_error = ignored;
        emit changed();
        return {};
    }
    if ((settings["adapter"] == "openai" || settings["adapter"] == "model_gateway") && settings["tools"] != 0) {
        m_error = QStringLiteral("团队 OpenAI 会话须关闭 Shell 工具。");
        emit changed();
        return {};
    }
    if ((settings["adapter"] != "openai" && settings["adapter"] != "model_gateway") && settings["write"] == 1 &&
        !nativeWriteAllowed(
            {{"assignment", p["assignment"]}, {"grant", p["grant"]}, {"workspace", ctx.workspaceId}},
            &m_error)) {
        emit changed();
        return {};
    }
    const auto id = setupId.isEmpty() ? uuid() : setupId;
    QJsonObject row{{"id", id},
                    {"assignment", p["assignment"]},
                    {"grant", p["grant"]},
                    {"project", ctx.projectId},
                    {"workspace", ctx.workspaceId},
                    {"session", session},
                    {"settingsDigest", digest(settings)},
                    {"identityDigest", identityDigest(ctx.execution)},
                    {"state", 0}};
    if (!setupId.isEmpty()) {
        // 已有归属的空会话只提交一次有效绑定，绝不将停用记录解释为待完成。
        LocalAssignmentContext checked;
        row["state"] = 1;
        if (!validateBinding(row, &checked, &m_error)) {
            emit changed();
            return {};
        }
    }
    if (!commit([&](QJsonObject &root, QString *error) {
            auto rows = root["bindings"].toArray();
            if (!setupId.isEmpty()) {
                for (const auto &value : rows) {
                    const auto other = value.toObject();
                    if (other["id"] == id || other["session"] == session || conflicts(other)) {
                        *error = QStringLiteral("初始化期间任职会话已变更，未覆盖已有绑定。");
                        return false;
                    }
                }
            }
            rows.append(row);
            root["bindings"] = rows;
            return true;
        }))
        return {};
    if (!setupId.isEmpty()) return id;
    if (!m_host.chat.agent()->setSessionExtension(session, "micro-team", {{"binding", id}}, &m_error)) {
        emit changed();
        return {};
    }
    row["state"] = 1;
    if (!commit([&](QJsonObject &root, QString *) { return replace(root, "bindings", row); }))
        return {};
    return id;
}

bool TeamRuntime::bindingAction(const QString &id, int state) {
    if (!writable() || (state != 0 && state != 1))
        return false;
    reload();
    auto binding = find(m_data, "bindings", id);
    if (binding.isEmpty()) {
        m_error = QStringLiteral("任职会话绑定不存在。");
        emit changed();
        return false;
    }
    if (state == 1) {
        QString error;
        if (!m_host.chat.agent()->setSessionExtension(binding["session"].toString(), "micro-team",
                                                      {{"binding", id}}, &error)) {
            m_error = error;
            emit changed();
            return false;
        }
        binding["state"] = 1;
        LocalAssignmentContext ctx;
        if (!validateBinding(binding, &ctx, &m_error)) {
            emit changed();
            return false;
        }
        for (const auto &v : m_data["bindings"].toArray()) {
            const auto other = v.toObject();
            if (other["id"] != id && other["state"] == 1 && other["assignment"] == binding["assignment"] &&
                other["workspace"] == binding["workspace"]) {
                m_error = QStringLiteral("此任职工作区已有活动绑定。");
                emit changed();
                return false;
            }
        }
    }
    binding["state"] = state;
    return commit([&](QJsonObject &root, QString *) { return replace(root, "bindings", binding); });
}
} // namespace exagent::teams
