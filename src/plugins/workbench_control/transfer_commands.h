#pragma once
#include "control_host.h"
#include "plugins/global_navigation/navigation_guard.h"
#include <QUuid>
#include <memory>

namespace exagent::control {
// UI 和命令复用同一份会话快照及附件复制流程，确认令牌只可消费一次。
inline void registerTransferActions(Host &host) {
  enum Status { Preview = 0, Publishing = 1, Published = 2, Failed = 3 };
  struct Operation {
    QString id, source, target, selected, reason;
    Status state = Preview;
    bool existingTarget = false;
  };
  auto job = std::make_shared<Operation>();
  auto &chat = host.chat;
  auto *transfer = chat.transfer();
  QObject::connect(transfer, &ConversationTransfer::published, &host,
                   [job](const QString &id) {
                     if (job->state != Publishing)
                       return;
                     job->state = Published;
                     job->selected = id;
                   });
  QObject::connect(transfer, &ConversationTransfer::failure, &host,
                   [job](const QString &reason) {
                     if (job->state != Publishing)
                       return;
                     job->state = Failed;
                     job->reason = reason;
                   });
  for (const auto mode :
       {ConversationTransfer::Send, ConversationTransfer::Fork,
        ConversationTransfer::Extract, ConversationTransfer::Merge}) {
    const bool create = mode == ConversationTransfer::Fork ||
                        mode == ConversationTransfer::Extract;
    const QString name = mode == ConversationTransfer::Send      ? "copy"
                         : mode == ConversationTransfer::Fork    ? "fork"
                         : mode == ConversationTransfer::Extract ? "extract"
                                                                 : "merge";
    QJsonObject fields{{"session", "string"}, {"last", "integer"}};
    if (mode != ConversationTransfer::Fork)
      fields["first"] = "integer";
    if (!create)
      fields["target"] = "string";
    host.addTyped(
        "sessions." + name + "-preview",
        "预览 " + name + "，回合从 0 计，含末回合；仅整理历史，不触发模型。",
        fields,
        [job, &chat, transfer, mode](const QJsonObject &p, QString *error) {
          const auto source = p["session"].toString();
          if (chat.previewMode() || !chat.projects()->writable() ||
              chat.currentSessionId() != source ||
              NavigationGuard().blocked() || job->state == Publishing) {
            *error = "请核对源会话、写入权限和待处理对话框。";
            return QJsonObject{};
          }
          const auto result =
              transfer->preview(mode, source, p["target"].toString(),
                                p["first"].toInt(), p["last"].toInt());
          *error = result.value("error").toString();
          auto value = QJsonObject::fromVariantMap(result);
          if (result.value("ready").toBool()) {
            *job = Operation{};
            job->id = QUuid::createUuid().toString(QUuid::WithoutBraces);
            job->source = source;
            job->existingTarget = mode == ConversationTransfer::Send || mode == ConversationTransfer::Merge;
            // 复制附件期间用户可以切换会话，实际目标与完成时选中项分别返回。
            job->target = result.value("targetId").toString();
            transfer->setProperty("piniTransferPreview", job->id);
            value["id"] = job->id;
          }
          return value;
        });
  }
  host.addTyped(
      "sessions.transfer-apply",
      "确认执行最近预览的历史整理，复制附件时需再查询状态。",
      {{"id", "string"}, {"session", "string"}, {"confirm", "boolean"}},
      [job, transfer, &chat](const QJsonObject &p, QString *error) {
        if (!p["confirm"].toBool() || job->state != Preview ||
            job->id != p["id"] || job->source != p["session"] ||
            job->source != chat.currentSessionId() || chat.previewMode() ||
            !chat.projects()->writable() || NavigationGuard().blocked() ||
            transfer->property("piniTransferPreview").toString() != job->id) {
          *error = "请重新核对会话和历史整理预览。";
          return QJsonObject{};
        }
        job->state = Publishing;
        if (!transfer->commit()) {
          job->state = Failed;
          *error = job->reason.isEmpty()
                       ? QStringLiteral("会话整理未完成，请重新预览。")
                       : job->reason;
        }
        return QJsonObject{{"id", job->id}, {"state", int(job->state)}};
      });
  host.addTyped(
      "sessions.transfer-status",
      "最近的历史整理，0 预览、1 复制中、2 已发布、3 失败。",
      {{"id", "string"}},
      [job, transfer](const QJsonObject &p, QString *error) {
        if (job->id != p["id"] || !transfer->canRead(job->source) ||
            ((job->existingTarget || job->state == Published) && !transfer->canRead(job->target)) ||
            (job->state == Preview &&
             transfer->property("piniTransferPreview").toString() != job->id)) {
          *error = "历史整理标识已失效。";
          return QJsonObject{};
        }
        return QJsonObject{{"state", int(job->state)},
                           {"targetId", job->target},
                           {"selected", job->selected},
                           {"error", job->reason}};
      });
}
} // namespace exagent::control
