#include "activity_group_projection.h"
#include "plugins/ui_configuration/chat_configuration.h"
#include "domain/content/content_block.h"
namespace exagent {
namespace {
bool groupable(const ChatMessage &m) {
    // 只折叠正常进度。失败、待核对、取消、附件及需要决策的记录必须独立可见。
    if (m.role != MessageRole::Tool || m.id.isEmpty() || !m.attachments.isEmpty() || !m.files.isEmpty()
        || (m.status != MessageStatus::Complete && m.status != MessageStatus::Running)
        || m.activity.value("exitCode").toInt() != 0
        || m.activity.value("taskState").toInt() >= int(content::TaskState::Failed)
        || m.activity.contains("approval") || m.activity.contains("human-participation"))
        return false;
    const int kind = m.activity.value("blockKind").toInt();
    return kind != int(content::BlockKind::Diff) && m.title != QStringLiteral("文件修改")
        && kind != int(content::BlockKind::Chart) && kind != int(content::BlockKind::Image)
        && kind != int(content::BlockKind::ImageSequence);
}
}
bool ActivityGroupProjection::sameGroup(const ChatMessage &a, const ChatMessage &b) {
    // 部分执行器只给 runId。缺失的任务标识不能把不同员工或不同轮次串成一条。
    if (groupable(a) != groupable(b) || a.role != b.role || a.originSession != b.originSession)
        return false;
    for (const auto *key : {"serviceId", "taskId", "runId", "memberId", "employeeId", "agentId"})
        if (a.activity.value(key) != b.activity.value(key)) return false;
    return true;
}
void ActivityGroupProjection::reset(const QString &session) {
    m_session = session;
    m_groups.clear();
    m_membership.clear();
    m_previousIds.clear();
    m_expansion.clear();
}
void ActivityGroupProjection::rebuild(const QList<ChatMessage> &messages, int firstLoaded) {
    m_groups.clear(); m_membership.fill(-1, messages.size() - firstLoaded);
    // 每次重建只读取一次显示偏好，已有组的手动状态仍优先。
    const auto defaultExpansion = ChatConfiguration::instance()->snapshot({})["global"].toMap().value("foldMode", Expanded).toInt() == Collapsed ? Collapsed : Expanded;
    QHash<QString, QString> nextIds;
    QHash<QString, int> nextExpansion;
    for (int i = firstLoaded; i < messages.size();) {
        if (!groupable(messages[i])) { ++i; continue; }
        int end = i + 1;
        while (end < messages.size() && sameGroup(messages[i], messages[end])) ++end;
        if (end - i < 2) { i = end; continue; }
        Group g; g.first = i - firstLoaded; g.last = end - firstLoaded - 1;
        // 分页前插后允许沿用组内旧锚点。若失败把一组拆成两段，仅包含锚点的那段可继承 ID。
        for (int j = i; j < end; ++j) {
            const auto &id = messages[j].id;
            if (m_previousIds.value(id) == id) { g.id = id; break; }
        }
        if (g.id.isEmpty()) g.id = messages[i].id;
        int choice = 0;
        int integrations = 0, commands = 0, images = 0, searches = 0;
        for (int j = i; j < end; ++j) {
            const auto &m = messages[j];
            const int kind = m.activity.value("kind").toInt();
            if (kind == Integration) ++integrations; else if (kind == Command) ++commands; else if (kind == Image) ++images; else if (kind == Search) ++searches;
            if (m.status == MessageStatus::Running) g.status = MessageStatus::Running;
            if (!m_choices.isEmpty()) {
                const auto saved = m_choices.value({m_session, m.id});
                if (saved && (!choice || m.id == g.id)) choice = saved;
            }
            nextIds.insert(m.id, g.id);
        }
        QStringList kinds;
        if (integrations) kinds << QStringLiteral("工具 %1").arg(integrations);
        if (commands) kinds << QStringLiteral("命令 %1").arg(commands);
        if (images) kinds << QStringLiteral("图片 %1").arg(images);
        if (searches) kinds << QStringLiteral("搜索 %1").arg(searches);
        const auto label = g.status == MessageStatus::Running ? QStringLiteral("正在执行") : g.status == MessageStatus::Failed ? QStringLiteral("部分操作失败") : g.status == MessageStatus::Cancelled ? QStringLiteral("操作已取消") : QStringLiteral("已完成");
        g.summary = label + QStringLiteral(" %1 项操作").arg(end - i);
        if (!kinds.isEmpty()) g.summary += QStringLiteral(" · ") + kinds.join(QStringLiteral(" · "));
        const int groupIndex = m_groups.size();
        for (int row = g.first; row <= g.last; ++row) m_membership[row] = groupIndex;
        nextExpansion.insert(g.id, choice ? choice : m_expansion.value(g.id, defaultExpansion));
        m_groups.append(g); i = end;
    }
    m_previousIds = std::move(nextIds); m_expansion = std::move(nextExpansion);
}
QVariantMap ActivityGroupProjection::info(int row) const {
    if (row < 0 || row >= m_membership.size() || m_membership[row] < 0) return {};
    const auto &g = m_groups[m_membership[row]];
    return {{"id", g.id}, {"first", g.first}, {"last", g.last}, {"count", g.last - g.first + 1}, {"summary", g.summary}, {"status", int(g.status)}, {"expansion", m_expansion.value(g.id, Expanded)}};
}
bool ActivityGroupProjection::head(int row) const { const auto v = info(row); return !v.isEmpty() && v.value("first").toInt() == row; }
bool ActivityGroupProjection::collapsed(int row) const { return info(row).value("expansion").toInt() == Collapsed; }
bool ActivityGroupProjection::hidden(int row) const { return collapsed(row) && !head(row); }
bool ActivityGroupProjection::toggle(int row) {
    const auto v = info(row); if (v.isEmpty()) return false;
    const auto id = v.value("id").toString();
    m_expansion[id] = m_expansion.value(id, Expanded) == Expanded ? Collapsed : Expanded;
    if (!m_session.isEmpty()) {
        // 用实际点击的成员作锚点，向前分页后仍可恢复整组。
        const Key key{m_session, id};
        m_recent.removeAll(key);
        m_recent.append(key);
        m_choices.insert(key, m_expansion[id]);
        if (m_recent.size() > 128) m_choices.remove(m_recent.takeFirst());
    }
    return true;
}
}
