#pragma once
#include "control_host.h"
#include "plugins/global_navigation/navigation_guard.h"
#include "presentation/workspace/workspace_controller.h"
#include <QCryptographicHash>
#include <QDir>
#include <QPointer>
namespace exagent::control {
// 文本编辑沿用桌面的撤销栈、草稿和冲突检测。每次写入都必须出示上次读取的内容摘要。
template<class Registry> inline void registerEditor(Registry &host, WorkspaceController *workspace) {
  if (!workspace)
    return;
  const QHash<QString, QString> actions{
      {"read",
       "分页读取当前文本，start、length 按 UTF-16 计，最多 16384 个单元。"},
      {"replace", "按摘要和起点替换 change 中的 before 为 after，不自动保存。"},
      {"undo", "按摘要撤销最近一次编辑。"},
      {"redo", "按摘要恢复最近一次编辑。"},
      {"save", "按摘要保存当前文档，不覆盖外部修改。"}};
  for (auto it = actions.begin(); it != actions.end(); ++it) {
    const auto action = it.key();
    QJsonObject types{
        {"project", "string"}, {"workspace", "string"}, {"path", "string"}};
    if (action == "read")
      types["length"] = "integer";
    else
      types["digest"] = "string";
    if (action == "read" || action == "replace")
      types["start"] = "integer";
    if (action == "replace")
      types["change"] = "object";
    host.addTyped(
        "editor." + action, it.value(), types,
        [action, w = QPointer<WorkspaceController>(workspace),
         chat = host.chat](const QJsonObject &p, QString *error) {
          auto fail = [error](QString msg) {
            *error = msg;
            return QJsonObject{};
          };
          const auto path = p["path"].toString();
          if (!w || chat->property("previewMode").toBool() || !w->writableWorkspace() ||
              p["project"] != chat->property("currentProjectId").toString() ||
              p["workspace"] != chat->property("currentWorkspaceId").toString() ||
              w->rootPath() != chat->property("workspacePath").toString() ||
              w->activePath() != path || !w->availableFile(path))
            return fail("工作区或活动文件已变化。");
          auto *d = w->document();
          // PDF 批注等旁路文件不允许通过源码接口访问。
          if (!d || !d->editable() ||
              d->path() != QDir(w->rootPath()).absoluteFilePath(path) ||
              d->characterCount() > 4194304)
            return fail("仅支持当前可编辑的文本文件，最多 4M 字符。");
          auto digest = [d] {
            return QString::fromLatin1(
                QCryptographicHash::hash(d->text().toUtf8(),
                                         QCryptographicHash::Sha256)
                    .toHex());
          };
          QJsonObject result;
          const int start = p["start"].toInt(), size = d->characterCount();
          if (start < 0 || start > size || d->lowSurrogateAt(start))
            return fail("起点超出文档或位于字符内部。");
          if (action == "read") {
            const int length = p["length"].toInt();
            if (length < 1 || length > 16384)
              return fail("读取长度无效。");
            int end = qMin(size, start + length);
            if (d->lowSurrogateAt(end))
              --end;
            if (end == start && start < size)
              return fail("请增加读取长度。");
            result["text"] = d->rangeText(start, end);
            result["next"] = end;
          } else {
            if (NavigationGuard().blocked() ||
                d->state() == EditorDocument::Conflict ||
                digest() != p["digest"])
              return fail("请检查当前弹窗、文件冲突和文档摘要。");
            if (action == "save") {
              if (!d->save(false))
                return fail(d->error().isEmpty()
                                ? QStringLiteral("保存未完成。")
                                : d->error());
            } else {
              if (w->tableDocument() || w->notebookDocument())
                return fail("请使用对应查看器的编辑命令。");
              if (action == "replace") {
                const auto c = p["change"].toObject();
                const auto before = c["before"].toString(),
                           after = c["after"].toString();
                if (c.size() != 2 || !c["before"].isString() ||
                    !c["after"].isString() || before == after ||
                    before.size() > size - start ||
                    size - before.size() + after.size() > 4194304 ||
                    d->lowSurrogateAt(start + before.size()) ||
                    !after.isValidUtf16() || after.contains(QChar::Null) ||
                    after.contains('\r') ||
                    !d->replaceWindow(start, before, after))
                  return fail("替换范围、原文或新内容无效。");
              } else if (action == "undo" && d->undoAvailable())
                d->undo();
              else if (action == "redo" && d->redoAvailable())
                d->redo();
              else
                return fail("当前没有可用的编辑历史。");
            }
          }
          result["digest"] = digest();
          result["size"] = d->characterCount();
          result["state"] = d->state();
          return result;
        });
  }
}
} // namespace exagent::control
