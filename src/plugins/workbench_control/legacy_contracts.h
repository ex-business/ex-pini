#pragma once
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QSet>
#include <cmath>

namespace exagent::control {
// 已有插件按命令区分同名字段。未注册或字段漂移时不向客户端发布错误契约。
inline QJsonObject legacySpec(const QString &name,
                              const QSet<QString> &fields) {
  static const QHash<QString, QString> signatures{
#include "legacy_contracts.inc"
  };
  const auto it = signatures.constFind(name);
  if (it == signatures.cend())
    return {};
  QJsonObject properties;
  QJsonArray required;
  for (auto part : it.value().split(' ', Qt::SkipEmptyParts)) {
    const bool optional = part.endsWith('?');
    if (optional)
      part.chop(1);
    const auto key = part.section(':', 0, 0), type = part.section(':', 1);
    if (!fields.contains(key))
      return {};
    if (!optional)
      required.append(key);
    QJsonObject rule{{"type", type}};
    if (type == "array")
      rule["items"] = QJsonObject{{"type", "string"}};
    if (name == "teams.trigger-takeover" && key == "state")
      rule["enum"] = QJsonArray{0, 1};
    properties[key] = rule;
  }
  if (properties.size() != fields.size())
    return {};
  QJsonObject schema{{"type", "object"},
                     {"properties", properties},
                     {"required", required},
                     {"additionalProperties", false}};
  if (name == "automations.create")
    schema["oneOf"] =
        QJsonArray{QJsonObject{{"required", QJsonArray{"schedule"}}},
                   QJsonObject{{"required", QJsonArray{"intervalSeconds"}}}};
  return {{"inputSchema", schema}};
}
// 只在标准 CLI 明确协商后对旧接口执行额外校验，内部调用和旧 control
// 客户端保持原行为。
inline QString checkLegacy(const QJsonObject &spec, const QJsonObject &input) {
  const auto schema = spec["inputSchema"].toObject();
  if (schema.isEmpty())
    return {};
  for (const auto &key : schema["required"].toArray())
    if (!input.contains(key.toString()))
      return QStringLiteral("缺少参数：%1").arg(key.toString());
  const auto properties = schema["properties"].toObject();
  for (auto it = input.begin(); it != input.end(); ++it) {
    const auto type = properties[it.key()].toObject()["type"].toString();
    const auto v = it.value();
    const auto choices = properties[it.key()].toObject()["enum"].toArray();
    if (!choices.isEmpty() && !choices.contains(v))
      return QStringLiteral("参数不在允许范围：%1").arg(it.key());
    if (type == "array" && v.isArray()) {
      for (const auto &value : v.toArray())
        if (!value.isString())
          return QStringLiteral("数组元素必须是字符串：%1").arg(it.key());
      continue;
    }
    if ((type == "string" && v.isString()) ||
        (type == "integer" && v.isDouble() &&
         std::trunc(v.toDouble()) == v.toDouble()) ||
        (type == "boolean" && v.isBool()) || (type == "object" && v.isObject()))
      continue;
    return QStringLiteral("参数类型不符或未声明：%1").arg(it.key());
  }
  if (schema.contains("oneOf") &&
      input.contains("schedule") == input.contains("intervalSeconds"))
    return QStringLiteral("请选择一种调度定义。");
  return {};
}
} // namespace exagent::control
