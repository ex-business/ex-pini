#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>

namespace exagent::teams::adaptive {
// 扩展阶段仅限原授权中的只读策划、设计岗位。前置项必须已出现，保证依赖无环。
inline bool validPhases(const QJsonValue &value,bool staged=false) {
    if (!value.isArray() || value.toArray().size()>(staged?14:4)) return false;
    static const QRegularExpression code("^[A-Z]{1,12}[0-9]+(?:[-–][0-9]+)*$");
    static const QRegularExpression unsafe("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]|PINI_|验收标准：");
    QSet<QString> outputs;
    int index=0;
    for (const auto &v:value.toArray()) {
        const auto row=v.toObject();
        const auto text=row["expected"].toString().trimmed();
        const auto key=row["code"].toString();
        if (row.size()!=4 || (row["role"]!=1 && row["role"]!=3) || !row["needs"].isArray() ||
            key.size()>32 || !code.match(key).hasMatch() || text.isEmpty() || text.size()>160 ||
            unsafe.match(row["expected"].toString()).hasMatch() || outputs.contains(text)) return false;
        outputs.insert(text);
        QSet<int> seen;
        for (const auto &d:row["needs"].toArray()) {
            const auto i=d.toInt();
            if (i<1 || i>index || seen.contains(i)) return false;
            seen.insert(i);
        }
        ++index;
    }
    return true;
}
}
