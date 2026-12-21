#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
namespace exagent::teams::skills {
// 独立运行时仅校验快照数据，不依赖桌面插件及技能存储。
inline bool identifier(const QString &id) {
  static const QRegularExpression re(R"(^[A-Za-z0-9][A-Za-z0-9_-]{0,79}\z)");
  return re.match(id).hasMatch();
}
inline bool validPins(const QJsonArray &pins) {
  if (pins.size() > 96)
    return false;
  QSet<QString> seen;
  static const QRegularExpression hash(R"(^[0-9a-f]{64}\z)");
  for (const auto &v : pins) {
    const auto p = v.toObject();
    const auto id = p["id"].toString();
    if (p.size() != 3 || !identifier(id) || seen.contains(id) ||
        p["version"].toString().isEmpty() ||
        p["version"].toString().size() > 128 ||
        !hash.match(p["digest"].toString()).hasMatch())
      return false;
    seen.insert(id);
  }
  return true;
}
}
