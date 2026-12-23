#pragma once
#include "graph_delivery.h"
#include <QRegularExpression>
#include <QSet>

namespace exagent::teams::delivery {
// 所有回执共用相同的计数单位。保留原始证据，拒绝静默裁剪或合并。
inline constexpr int itemCharacterLimit = 240;
inline QString itemInstructions() {
    return QStringLiteral("checked、missing、changes 每组最多 %1 项，每项必须非空、单行、组内唯一，"
                          "最多 %2 个 UTF-16 码元，建议每项控制在 120 字内。已核实项与缺项不得重复。")
        .arg(graphItemLimit).arg(itemCharacterLimit);
}

inline QString itemIssue(const QJsonValue &value, const QString &key) {
    static const QRegularExpression controls(
        QStringLiteral("[\\x00-\\x1f\\x{202a}-\\x{202e}\\x{2066}-\\x{2069}]"));
    if (!value.isArray() || value.toArray().size() > graphItemLimit)
        return QStringLiteral("回执 %1 必须是最多 %2 项的数组。").arg(key).arg(graphItemLimit);
    QSet<QString> seen;
    for (const auto &entry : value.toArray()) {
        const auto item = entry.toString();
        if (item.size() > itemCharacterLimit)
            return QStringLiteral("回执 %1 第 %2 项长 %3 个 UTF-16 码元，超过上限 %4。")
                .arg(key).arg(seen.size()+1).arg(item.size()).arg(itemCharacterLimit);
        if (item.trimmed().isEmpty() || controls.match(item).hasMatch() || seen.contains(item))
            return QStringLiteral("回执 %1 第 %2 项必须为非空、单行且不重复的有效文本。")
                .arg(key).arg(seen.size()+1);
        seen.insert(item);
    }
    return {};
}

// 只识别条目开头独立的编号，范围编号整体匹配，禁止用前缀、数组顺序或正文相似度猜测。
inline QString gapId(const QString &text) {
    static const QRegularExpression pattern(
        QStringLiteral(R"(^\s*([A-Z]{1,12}[0-9]+(?:[-–][0-9]+)*)\s*[｜|]\s*\S)"));
    return pattern.match(text).captured(1);
}

// 仅允许仍未解决的缺项更新描述。checked 可含多条同编号的部分观察，只有原缺项全文才抵扣。
// 重号或无编号沿用原文核对；有歧义时不允许一个更新同时覆盖多项。
inline bool reconcileGaps(const QJsonArray &before, const QJsonObject &report, QJsonArray *remaining) {
    const auto checked = report["checked"].toArray();
    const auto missing = report["missing"].toArray();
    auto unique = [](const QJsonArray &items) {
        QHash<QString, QString> index;
        for (const auto &entry : items) {
            const auto text = entry.toString();
            const auto key = gapId(text);
            if (!key.isEmpty()) index.insert(key, index.contains(key) ? QString{} : text);
        }
        return index;
    };
    const auto prior = unique(before), current = unique(missing);
    QJsonArray pending;
    for (const auto &item : before) {
        if (checked.contains(item)) continue;
        if (missing.contains(item)) {
            pending.append(item);
            continue;
        }
        const auto key = gapId(item.toString());
        if (key.isEmpty() || prior.value(key) != item.toString() || current.value(key).isEmpty())
            return false;
        pending.append(current.value(key));
    }
    if (remaining) *remaining = pending;
    return true;
}
} // namespace exagent::teams::delivery
