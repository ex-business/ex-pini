#pragma once
#include "control_host.h"
#include <algorithm>

namespace exagent::control {
// 活动、信箱和监督列表还包含其他会话的标题或原文，必须先按关联会话过滤再分页计数。
inline QVariantList readableSessionRows(ChatController &chat, const QVariantList &rows,
                                        std::initializer_list<QString> keys) {
  if (rows.isEmpty())
    return {};
  const auto readable = chat.transfer()->pageReader();
  QVariantList visible;
  for (const auto &item : rows) {
    const auto row = item.toMap();
    if (std::all_of(keys.begin(), keys.end(), [&](const QString &key) {
          return readable(row.value(key).toString());
        }))
      visible.append(item);
  }
  return visible;
}
} // namespace exagent::control
