#pragma once
#include "control_host.h"
#include "session_access.h"
#include "plugins/global_navigation/navigation_guard.h"
#include "plugins/supervision/task_state.h"
#include <QCryptographicHash>
#include <QJsonDocument>
namespace exagent::control {
// 会话切换后拒绝沿用上一次的操作目标，授权和实际落盘仍由原控制器处理。
inline void registerSessionActions(Host &host) {
  auto &chat = host.chat;
  auto add = [&](QString name, QString title, QJsonObject fields, auto call,
                 bool read = false) {
    fields["session"] = "string";
    host.addTyped(name, title, fields,
                  [&chat, read, call](const QJsonObject &p, QString *error) {
                    if (chat.previewMode() ||
                        chat.currentSessionId() != p["session"].toString() ||
                        (!read && NavigationGuard().blocked())) {
                      *error = "请核对当前会话、预览状态及模态窗口。";
                      return QJsonObject{};
                    }
                    if (!chat.transfer()->canRead(p["session"].toString())) {
                      *error = "会话不存在。";
                      return QJsonObject{};
                    }
                    return call(p, error);
                  });
  };
  auto digest = [&chat] {
    return QString::fromLatin1(
        QCryptographicHash::hash(chat.draft().toUtf8(),
                                 QCryptographicHash::Sha256)
            .toHex());
  };
  add(
      "sessions.draft", "读取当前会话文本草稿及摘要。", {},
      [&chat, digest](const QJsonObject &, QString *) {
        return QJsonObject{{"text", chat.draft()}, {"digest", digest()}};
      },
      true);
  add("sessions.draft-save", "按摘要保存草稿，不发送。",
      {{"text", "string"}, {"digest", "string"}},
      [&chat, digest](const QJsonObject &p, QString *error) {
        if (p["digest"] != digest()) {
          *error = "草稿已变化。";
          return QJsonObject{};
        }
        const auto text = p["text"].toString();
        chat.setDraft(text);
        if (chat.draft() != text || !chat.saveNow(error)) {
          if (error->isEmpty())
            *error = "草稿未能保存，请核对当前输入框。";
          return QJsonObject{};
        }
        return QJsonObject{{"digest", digest()}};
      });
  auto rows = [&](QString name, QString title, auto load) {
    add(
        name, title, {{"offset", "integer"}},
        [load](const QJsonObject &p, QString *error) {
          int start = p["offset"].toInt();
          if (start < 0) {
            *error = "偏移不可为负。";
            return QJsonObject{};
          }
          const auto list = load();
          QJsonArray result;
          // 按实际编码后的大小分页，过大的单项明确拒绝，避免超出传输层上限。
          int bytes = 0;
          for (int i = start; i < list.size() && result.size() < 25; ++i) {
            const auto value = QJsonValue::fromVariant(list.at(i));
            bytes += QJsonDocument(QJsonArray{value})
                         .toJson(QJsonDocument::Compact)
                         .size();
            if (bytes > 524288) {
              if (result.isEmpty())
                *error = "单项内容过大，请从桌面查看。";
              break;
            }
            result.append(value);
          }
          return QJsonObject{{"items", result}, {"total", int(list.size())}};
        },
        true);
  };
  rows("sessions.turns", "分页查看会话回合摘要。",
       [&chat] { return chat.transfer()->turns(chat.currentSessionId()); });
  rows("agents.activity", "分页查看工作区执行活动。",
       [&chat] { return readableSessionRows(chat, chat.agent()->workspaceActivity(false), {"session"}); });
  rows("mail.targets", "同项目可通信会话。",
       [&chat] { return readableSessionRows(chat, chat.agent()->correspondents(), {"id"}); });
  rows("mail.list", "分页查看当前会话通信。",
       [&chat] { return readableSessionRows(chat, chat.agent()->correspondence(), {"from", "to"}); });
  rows("supervision.list", "分页查看当前会话的监督任务。",
       [&chat] { return readableSessionRows(chat, chat.agent()->supervisedTasks(), {"worker"}); });
  add("reviews.add", "按差异锚点保存行级批注，不发送。",
      {{"anchor", "object"}, {"comment", "string"}},
      [&chat](const QJsonObject &p, QString *error) {
        if (!chat.saveReviewNote(chat.currentSessionId(),
                                 p["anchor"].toObject().toVariantMap(),
                                 p["comment"].toString()))
          *error = "请检查批注锚点与会话。";
        return QJsonObject{{"ok", error->isEmpty()}};
      });
  add("workspaces.link-task", "关联工单链接到当前工作区。",
      {{"project", "string"}, {"workspace", "string"}, {"url", "string"}},
      [&chat](const QJsonObject &p, QString *error) {
        if (p["project"] != chat.currentProjectId() ||
            p["workspace"] != chat.currentWorkspaceId() ||
            !chat.linkWorkspaceTask(chat.currentProjectId(),
                                    chat.currentWorkspaceId(),
                                    p["url"].toString()))
          *error = "工作区已变化或工单链接不可用。";
        return QJsonObject{{"ok", error->isEmpty()}};
      });
  // 派发动作必须单独确认。这里不开放替人审批或绕过决策的接口。
  auto confirmed = [&](QString name, QString title, QJsonObject fields,
                       auto run) {
    fields["confirm"] = "boolean";
    add(name, title, fields, [run](const QJsonObject &p, QString *error) {
      if (!p["confirm"].toBool())
        *error = "需显式确认操作。";
      else if (!run(p))
        *error = "操作未完成，请核对会话状态和权限。";
      return QJsonObject{{"ok", error->isEmpty()}};
    });
  };
  // 追加只消费调用者核对过的同一份草稿，并固定到所见执行回合。
  add("sessions.follow-ups", "读取当前会话的队列与最近引导回执。", {},
      [&chat](const QJsonObject &, QString *) {
        auto *agent = chat.agent();
        return QJsonObject{{"items", QJsonArray::fromVariantList(agent->followUps())},
                           {"guidance", QJsonObject::fromVariantMap(agent->guidance())},
                           {"canGuide", agent->canGuide()}};
      }, true);
  confirmed("sessions.append", "追加当前草稿，方式 1 排队、2 立即引导。",
            {{"run", "string"}, {"digest", "string"}, {"mode", "integer"}},
            [&chat, digest](const QJsonObject &p) {
              const auto session = p["session"].toString();
              const int mode = p["mode"].toInt();
              return (mode == 1 || mode == 2) && !p["run"].toString().isEmpty()
                     && chat.agent()->executionInfo(session, {}).value("id") == p["run"].toString()
                     && digest() == p["digest"].toString() && !chat.designCaptureBusy()
                     && chat.agent()->appendInstruction(session, chat.draft(), mode == 2);
            });
  confirmed("sessions.queue-edit", "修改尚未派发的指令。",
            {{"id", "string"}, {"text", "string"}}, [&chat](const QJsonObject &p) {
              return chat.agent()->changeInstruction(p["session"].toString(), p["id"].toString(),
                                                     p["text"].toString(), false);
            });
  confirmed("sessions.queue-withdraw", "撤回尚未派发的指令。",
            {{"id", "string"}}, [&chat](const QJsonObject &p) {
              return chat.agent()->changeInstruction(p["session"].toString(), p["id"].toString(), {}, true);
            });
  confirmed("sessions.queue-resume", "核对队首后继续当前会话的队列。",
            {{"id", "string"}}, [&chat](const QJsonObject &p) {
              const auto rows = chat.agent()->followUps();
              return !rows.isEmpty() && rows.first().toMap().value("id") == p["id"].toString()
                     && chat.agent()->resumeInstructions(p["session"].toString());
            });
  confirmed("mail.send", "确认后发送同项目会话消息。",
            {{"target", "string"}, {"text", "string"}},
            [&chat](const QJsonObject &p) {
              return chat.transfer()->canRead(p["target"].toString()) &&
                     chat.agent()->sendMail(p["target"].toString(), p["text"].toString());
            });
  confirmed("reviews.send", "确认后将已保存的批注发送给 Agent。",
            {{"id", "string"}}, [&chat](const QJsonObject &p) {
              return chat.sendReviewNote(p["id"].toString());
            });
  confirmed("supervision.create", "创建需决策的监督任务，不替用户审批。",
            {{"target", "string"}, {"text", "string"}},
            [&chat](const QJsonObject &p) {
              return chat.transfer()->canRead(p["target"].toString()) &&
                     chat.agent()->createSupervisedTask(p["target"].toString(), p["text"].toString(), true);
            });
  confirmed("supervision.dispatch", "确认后派发已就绪的监督任务。",
            {{"task", "string"}}, [&chat](const QJsonObject &p) {
              // 结果未知、失败和待审批的任务不能靠重放派发命令继续。
              const auto tasks = chat.agent()->supervisedTasks();
              for (const auto &item : tasks) {
                const auto row = item.toMap();
                if (row.value("id").toString() == p["task"].toString() &&
                    row.value("state", -1).toInt() == supervision::Pending &&
                    chat.transfer()->canRead(row.value("worker").toString()))
                  return chat.agent()->dispatchSupervisedTask(
                      p["task"].toString());
              }
              return false;
            });
}
} // namespace exagent::control
