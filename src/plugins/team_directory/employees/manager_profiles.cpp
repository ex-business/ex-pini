#include "plugins/team_directory/runtime_helpers.h"
#include <QDir>
#include <QSaveFile>

namespace exagent::teams {
namespace {
enum class RoleState { Enabled = 1, Disabled = 2 };
enum class ManagerMode { Assist = 1, Supervised = 2, Automatic = 3 };
bool validProfile(const QJsonObject &p, const QString &team, const QString &member) {
    const int mode = p["mode"].toInt(), state = p["state"].toInt();
    if (p.size() != 11 || p["team"] != team || p["member"] != member || p["schema"] != 1 ||
        p["revision"].toInt(-1) < 0 || mode < int(ManagerMode::Assist) || mode > int(ManagerMode::Automatic) ||
        (state != int(RoleState::Enabled) && state != int(RoleState::Disabled))) return false;
    for (const auto key : {"name", "style", "responsibility", "rules", "escalation"}) {
        const auto value = p[key].toString();
        if (value.trimmed().isEmpty() || value.contains(QChar::Null) ||
            value.size() > (QString::fromLatin1(key) == "name" ? 48 : 1024)) return false;
    }
    return true;
}
}
QVariantMap TeamRuntime::managerProfile(const QString &team, const QString &member, const QVariantMap &changes) {
    using namespace runtime_detail;
    const auto fail = [](const QString &error) { return QVariantMap{{"error",error}}; };
    for (const auto &id : {team,member})
        if (QUuid(id).isNull() || QUuid(id).toString(QUuid::WithoutBraces) != id)
            return fail(QStringLiteral("请重新选择团队和员工。"));
    const bool saving = !changes.isEmpty();
    if (saving && !writable()) return fail(QStringLiteral("当前实例只读。"));
    const QString dir = rootPath() + "/manager-profiles";
    const QString path = dir + "/" + member + ".json";
    QLockFile lock(path + ".lock");
    if (QFileInfo(dir).isSymLink() || (saving && (!QDir().mkpath(dir) || !lock.tryLock(0))))
        return fail(QStringLiteral("经理配置目录不可用或正在保存，请稍后重试。"));
    // 员工必须仍属于原团队。角色文件独立保存，不创建任职或授予项目能力。
    m_directory.reload();
    if (!m_directory.error().isEmpty()) return fail(m_directory.error());
    const auto directory = QJsonObject::fromVariantMap(m_directory.data());
    if (find(directory,"teams",team).isEmpty() || find(directory,"members",member)["teamId"] != team)
        return fail(QStringLiteral("员工归属已变化，请重新选择。"));
    QJsonObject current{{"schema",1},{"team",team},{"member",member},{"revision",0},
        {"mode",int(ManagerMode::Automatic)},{"state",int(RoleState::Enabled)},
        {"name","交付负责人"},{"responsibility","跟踪目标到独立验收，协调跨岗阻塞"},
        {"style","简洁汇报，优先说明阻塞和证据"},{"rules","设计先独立评审。无依赖任务并行。验收缺证先补验。"},
        {"escalation","超出授权、业务冲突、结果无法核实或达到整改上限时上报"}};
    const QFileInfo info(path);
    if (info.isSymLink()) return fail(QStringLiteral("经理配置路径异常。"));
    if (info.exists()) {
        QFile source(path);
        if (!info.isFile() || !source.open(QIODevice::ReadOnly) || source.size() > 32768)
            return fail(QStringLiteral("无法读取经理配置。"));
        current = QJsonDocument::fromJson(source.read(32769)).object();
        if (!validProfile(current,team,member) || current["revision"].toInt() < 1)
            return fail(QStringLiteral("经理配置损坏或归属不符，已保护原文件。"));
    }
    if (!saving) return current.toVariantMap();
    // 同一把锁内核对修订和原子替换，禁止覆盖另一个窗口的更新。
    auto next = QJsonObject::fromVariantMap(changes);
    if (!validProfile(next,team,member)) return fail(QStringLiteral("请检查身份、管理模式及必填内容。"));
    if (current["revision"] != next["revision"] || current["revision"].toInt() == INT_MAX)
        return fail(QStringLiteral("经理配置版本已变化，请重新读取后核对。"));
    next["revision"] = current["revision"].toInt() + 1;
    QSaveFile file(path);
    const auto bytes = QJsonDocument(next).toJson(QJsonDocument::Compact);
    if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) ||
        file.write(bytes) != bytes.size() || !file.commit()) return fail(QStringLiteral("保存经理配置失败。"));
    return next.toVariantMap();
}
}

#include "plugins/team_directory/projects/manager_rules.h"
QVariantMap exagent::teams::TeamRuntime::previewManagerRules(const QString &input) const {
    return manager::compileRules(input).toVariantMap();
}
