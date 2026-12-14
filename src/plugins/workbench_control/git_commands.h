#pragma once
#include "control_host.h"
#include "plugins/git_changes/git_actions.h"
#include "plugins/global_navigation/navigation_guard.h"
#include <QFileInfo>
#include <QJsonDocument>
#include <QUuid>
#include <memory>
namespace exagent::control {
// 单独追踪 CLI 的异步 Git 操作。审阅凭据仅对本次暂存快照、当前仓库及分支有效。
inline void registerGitActions(Host &host) {
  struct Job {
    GitActions actions;
    QString id, branch, operation, project, workspace;
  };
  auto job = std::make_shared<Job>();
  const QJsonObject context{{"project", "string"}, {"workspace", "string"}};
  auto add = [&](QString op, QString title, QJsonObject fields) {
    for (auto it = context.begin(); it != context.end(); ++it)
      fields[it.key()] = it.value();
    if (op != "status")
      fields["branch"] = "string";
    if (op != "review" && op != "status")
      fields["confirm"] = "boolean";
    host.addTyped(
        "git." + op, title, fields,
        [job, op, &chat = host.chat](const QJsonObject &p, QString *error) {
          auto fail = [error](QString why) {
            *error = why;
            return QJsonObject{};
          };
          const auto project = chat.currentProjectId(),
                     workspace = chat.currentWorkspaceId(),
                     folder = chat.repositoryPath(),
                     branch = p["branch"].toString();
          if (chat.previewMode() || project != p["project"] ||
              workspace != p["workspace"] || folder.isEmpty() ||
              QFileInfo(folder).canonicalFilePath() != folder)
            return fail("请核对项目与仓库路径。");
          auto &a = job->actions;
          const bool same = project == job->project &&
                            workspace == job->workspace && folder == a.folder();
          // 清单过大时不返回截断结果，也不允许使用不完整审阅继续提交。
          QJsonArray staged;
          if ((op == "status" || op == "commit") && same &&
              job->operation == "review" &&
              a.state() == GitActions::Succeeded) {
            staged = QJsonArray::fromStringList(a.staged());
            if (QJsonDocument(staged).toJson(QJsonDocument::Compact).size() >
                524288)
              return fail("暂存清单过大，请在桌面完成审阅和提交。");
          }
          if (op == "status") {
            if (!same || job->id != p["id"])
              return fail("操作标识已变化或不属于当前工作区。");
            return QJsonObject{
                {"id", job->id},        {"operation", job->operation},
                {"state", a.state()},   {"branch", job->branch},
                {"notice", a.notice()}, {"detail", a.detail().left(8192)},
                {"staged", staged}};
          }
          if (a.busy() || NavigationGuard().blocked())
            return fail("已有 Git 操作或未处理弹窗。");
          if (op != "review" && !p["confirm"].toBool())
            return fail("需显式确认 Git 操作。");
          if (op == "commit" &&
              (!same || job->operation != "review" || job->branch != branch ||
               job->id != p["review"] || a.state() != GitActions::Succeeded))
            return fail("需要本仓库最新的成功审阅标识。");
          a.setFolder(folder);
          if (op == "review")
            a.reviewCommit(branch);
          else if (op == "commit")
            a.commit(p["message"].toString());
          else if (op == "push")
            a.push(branch);
          else
            a.stageFile(branch, p["path"].toString(), op == "unstage");
          if (!a.busy())
            return fail("Git 未接受本次操作。");
          job->id = QUuid::createUuid().toString(QUuid::WithoutBraces);
          job->project = project;
          job->workspace = workspace;
          job->branch = branch;
          job->operation = op;
          return QJsonObject{{"id", job->id}, {"state", a.state()}};
        });
  };
  add("stage", "确认暂存单个相对路径，返回操作 ID。", {{"path", "string"}});
  add("unstage", "确认取消单个文件暂存，返回操作 ID。", {{"path", "string"}});
  add("review", "审阅当前分支暂存快照，用 git.status 读取清单。", {});
  add("commit", "确认后提交与审阅 ID 匹配的暂存快照。",
      {{"review", "string"}, {"message", "string"}});
  add("push", "确认推送当前分支到 origin。", {});
  add("status", "查询最近操作，1 运行中、2 成功、3 失败。", {{"id", "string"}});
}
} // namespace exagent::control
