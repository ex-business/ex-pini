#include "agent/context/operation_skill.h"
#include "plugins/team_directory/projects/project_orchestrator.h"
#include "control_host.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QRegularExpression>

namespace exagent::control {
namespace {
const QMap<QString, QString> Builtins{
    {"pini-operations", operations::instructions()},
    {"pini-project-orchestrator", teams::orchestrator::skill()},
    {"ex-cli", QStringLiteral("先用 control capabilities 获取当前桌面命令。projects.list、workspaces.list 和 sessions.list 返回桌面使用的对象 ID。所有写操作使用这些 ID。sessions.send 发送独立输入并继承目标会话已有权限。自动化默认关闭；支持 intervalSeconds 固定周期，或 schedule.kind=1 的五字段 cron、kind=2 的 RRULE，日历须指定 IANA timeZone，RRULE另需带偏移的 dtstart。automations.preview 返回请求ID，再用 preview-result 读取；update须携带revision。background.set enabled=1启动独立后台监督，桌面退出排空既有回合后由后台接管。用automation-background start|stop|status管理离线宿主；归档保留历史，不重放中断任务。CLI 输出 JSON，连接中断时核对对象状态后再决定是否重试。")},
    {"ex-checkpoint", QStringLiteral("先读取 workspaces.list 中的 checkpoint。checkpoint 的 state 为整数，0 待办、1 进行中、2 待审查、3 完成。使用 workspaces.checkpoint 传入 project、workspace、comment、state 和读取时的 revision，保存简短进度及下一步。版本变化时重新读取并保留仍然有效的用户说明。")}
};
QString workspaceRoot(Host &host, const QJsonObject &p)
{
    const auto *workspace = host.chat.projects()->catalog.workspace(p["project"].toString(), p["workspace"].toString());
    return workspace ? workspace->path : QString{};
}
QString skillBody(const QString &root, const QString &skill, QString *error)
{
    if (Builtins.contains(skill)) return Builtins.value(skill);
    static const QRegularExpression name("^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}$");
    if (!name.match(skill).hasMatch()) { *error = QStringLiteral("技能或工作区无效。"); return {}; }
    // 工作区已有的同名文件保留原语义，绑定的摘要仍须与实际内容相符。
    if (root.isEmpty() || !QFileInfo::exists(QDir(root).filePath(".agents/skills/"+skill+"/SKILL.md"))) {
        const auto catalog=teams::skills::load(error);
        if(!error->isEmpty()) return {};
        const auto item=catalog["items"].toObject()[skill].toObject();
        if(!item.isEmpty())return item["text"].toString();
        *error=QStringLiteral("技能尚未安装。");return {};
    }
    const auto base = QFileInfo(QDir(root).filePath(".agents/skills")).canonicalFilePath();
    const QFileInfo info(QDir(base).filePath(skill + "/SKILL.md"));
    if (base.isEmpty() || !base.startsWith(QFileInfo(root).canonicalFilePath() + '/') || !info.isFile() || info.isSymLink() || !info.canonicalFilePath().startsWith(base + '/')) {
        *error = QStringLiteral("工作区技能不存在或路径超出技能目录。"); return {};
    }
    QFile file(info.canonicalFilePath());
    if (info.size() > 65536 || !file.open(QIODevice::ReadOnly)) { *error = QStringLiteral("技能正文不可读取或超过 64 KiB。"); return {}; }
    const auto bytes = file.read(65537);
    if (bytes.size() > 65536 || file.error() != QFileDevice::NoError) { *error = QStringLiteral("技能读取失败。"); return {}; }
    return QString::fromUtf8(bytes);
}
}
void registerSkills(Host &host)
{
    // 每个已注册操作使用原命令和实时类型契约，不能另建绕过认证和参数检查的执行入口。
    host.add("skills.operations", {"prefix"}, [&host](const QJsonObject &p, QString *error) {
        auto result = host.invoke("commands.list", p, error);
        if (error->isEmpty()) result["skill"] = "pini-operations";
        return result;
    });
    host.addTyped("skills.describe", QStringLiteral("查询内置操作技能的参数及原命令。仅用于发现，不执行。"),
                  {{"method","string"}}, [&host](const QJsonObject &p, QString *error) {
        auto result = host.invoke("commands.describe", p, error);
        if (error->isEmpty()) result["skill"] = "pini-operations";
        return result;
    });
    host.add("skills.list", {"project", "workspace"}, [&host](const QJsonObject &p, QString *error) {
        QJsonArray items;
        for (auto it = Builtins.begin(); it != Builtins.end(); ++it) items.append(QJsonObject{{"id", it.key()}, {"source", 1}});
        const auto root = workspaceRoot(host, p);
        if ((!p["project"].isUndefined() || !p["workspace"].isUndefined()) && root.isEmpty()) {
            *error = QStringLiteral("工作区不存在。"); return QJsonObject{};
        }
        const auto managed=teams::skills::load(error)["items"].toObject();
        if(!error->isEmpty())return QJsonObject{};
        for(auto it=managed.begin();it!=managed.end();++it)
            if(!Builtins.contains(it.key()) && (root.isEmpty() || !QFileInfo::exists(QDir(root).filePath(".agents/skills/"+it.key()+"/SKILL.md"))))
                items.append(QJsonObject{{"id",it.key()},{"source",it.value().toObject()["source"]}});
        const auto base = QDir(root).filePath(".agents/skills");
        if (!root.isEmpty()) {
            const auto dirs = QDir(base).entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
            for (const auto &name : dirs) {
                if (items.size() >= 100) break;
                QString ignored;
                if (!Builtins.contains(name) && !skillBody(root, name, &ignored).isEmpty()) items.append(QJsonObject{{"id", name}, {"source", 2}});
            }
        }
        return QJsonObject{{"items", items}, {"executable", QCoreApplication::applicationFilePath()}};
    });
    host.add("skills.get", {"project", "workspace", "skill"}, [&host](const QJsonObject &p, QString *error) {
        const auto body = skillBody(workspaceRoot(host, p), p["skill"].toString(), error);
        return QJsonObject{{"id", p["skill"]}, {"text", body}};
    });
    host.add("skills.run", {"session", "skill", "request"}, [&host](const QJsonObject &p, QString *error) {
        QString root;
        bool found = false;
        for (const auto &v : host.chat.projects()->rows()) {
            const auto row = v.toMap();
            if (row.value("kind").toInt() != ProjectNavigator::SessionRow || row.value("session").toString() != p["session"].toString()) continue;
            found = true;
            const auto *workspace = host.chat.projects()->catalog.workspace(row.value("project").toString(), row.value("workspace").toString());
            if (workspace) root = workspace->path;
        }
        if (!found || p["request"].toString().trimmed().isEmpty()) { *error = QStringLiteral("请指定目标会话和技能任务。"); return QJsonObject{}; }
        const auto body = skillBody(root, p["skill"].toString(), error);
        if (!error->isEmpty()) return QJsonObject{};
        // 默认技能已由派发层注入，不重复占用用户上下文。
        const bool builtInOperations = p["skill"].toString() == "pini-operations";
        const auto prompt = builtInOperations ? p["request"].toString() : QStringLiteral("用户选择的技能 %1\n%2\n\n用户任务\n%3\n\nEX CLI 路径\n%4")
            .arg(p["skill"].toString(), body, p["request"].toString(), QCoreApplication::applicationFilePath());
        if (prompt.size() > 65536) { *error = QStringLiteral("技能与任务的合计正文超过 64K 字符。"); return QJsonObject{}; }
        // 仅显式选择内置操作技能时请求交互入口，由会话统一检查扩展协议和上下文容量。
        const auto origin = builtInOperations
            ? AgentController::InputOrigin::InteractiveControl : AgentController::InputOrigin::Background;
        const auto run = host.chat.agent()->submitIndependent(p["session"].toString(), prompt, origin);
        if (run.isEmpty()) { *error = QStringLiteral("技能派发失败，请检查目标会话权限、账号和活动任务。"); return QJsonObject{}; }
        return QJsonObject{{"run", run}, {"session", p["session"]}, {"skill", p["skill"]}, {"state", 0}};
    });
}
}
