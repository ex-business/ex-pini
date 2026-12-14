#pragma once
#include "control_host.h"
#include "plugins/global_navigation/navigation_guard.h"
#include "plugins/task_links/remote/task_remote.h"
#include <QJsonDocument>
#include <QUuid>
#include <memory>

namespace exagent::control {
// 发现与详情独立保存，异步请求按项目、工作区及随机标识收取。每次换目标都创建新上下文。
inline void registerTaskCenter(Host &host) {
  struct Context {
    std::unique_ptr<TaskRemote> remote;
    QString project, workspace, id, url;
    bool refreshRequired = false;
    QJsonObject search;
  };
  auto search = std::make_shared<Context>(),
       detail = std::make_shared<Context>();
  auto add = [&](QString name, QString title, QJsonObject fields,
                 bool write = false) {
    const bool start = name == "discover" || name == "inspect";
    if (start) {
      fields["project"] = "string";
      fields["workspace"] = "string";
    } else
      fields["id"] = "string";
    if (write) {
      fields["confirm"] = "boolean";
      fields["version"] = "string";
    }
    host.addTyped(
        "issues." + name, title, fields,
        [&chat = host.chat, search, detail, name, start,
         write](const QJsonObject &p, QString *error) {
          auto fail = [error](QString reason) {
            *error = reason;
            return QJsonObject{};
          };
          const auto project = chat.currentProjectId(),
                     workspace = chat.currentWorkspaceId();
          if (chat.previewMode() || workspace.isEmpty() || project.isEmpty())
            return fail("请选择正式项目工作区。");
          const auto id = p["id"].toString();
          auto ctx = (name == "discover" || (!start && id == search->id))
                         ? search
                         : detail;
          if (start) {
            if (project != p["project"] || workspace != p["workspace"])
              return fail("当前工作区已变化。");
            if (ctx->remote && ctx->remote->busy())
              return fail("上次请求未完成。");
            if (name == "discover") {
              const int provider = p["provider"].toInt();
              const auto filter = p["filter"].toObject();
              if (provider < tasklinks::GithubIssue ||
                  provider > tasklinks::JiraIssue ||
                  !filter["query"].isString() || filter.size() != 1)
                return fail("平台或筛选无效。");
            }
            ctx->remote = std::make_unique<TaskRemote>();
            ctx->id = QUuid::createUuid().toString(QUuid::WithoutBraces);
            ctx->project = project;
            ctx->workspace = workspace;
            ctx->url = p["url"].toString();
            ctx->refreshRequired = false;
            if (name == "discover")
              ctx->search = p;
          } else if (!ctx->remote || ctx->id != id ||
                     ctx->workspace != workspace || ctx->project != project)
            return fail("请求已失效或不属于当前工作区。");
          auto &r = *ctx->remote;
          if (name == "status") {
            const int offset = p["offset"].toInt();
            if (offset < 0)
              return fail("偏移不能为负。");
            const auto rows = ctx->refreshRequired ? QVariantList{} : r.rows();
            QJsonArray items;
            int bytes = 0;
            for (int i = offset; i < rows.size() && items.size() < 25; ++i) {
              auto row = QJsonValue::fromVariant(rows.at(i));
              bytes += QJsonDocument(QJsonArray{row})
                           .toJson(QJsonDocument::Compact)
                           .size();
              if (bytes > 262144) {
                if (items.isEmpty())
                  items.append(QJsonObject{{"omitted", true}, {"offset", i}});
                break;
              }
              items.append(row);
            }
            auto item = QJsonObject::fromVariantMap(r.item());
            if (QJsonDocument(item).toJson(QJsonDocument::Compact).size() >
                262144)
              item = QJsonObject{{"omitted", true}};
            return QJsonObject{
                {"id", id},
                {"state", r.state()},
                {"uncertain", r.uncertain()},
                {"error", r.error().left(4096)},
                {"notice", r.notice().left(4096)},
                {"section", r.section()},
                {"more", !ctx->refreshRequired && !r.next().isEmpty()},
                {"refreshRequired", ctx->refreshRequired},
                {"item", item},
                {"items", items},
                {"total", int(rows.size())}};
          }
          if (name == "cancel") {
            if (r.state() != TaskRemote::Reading)
              return fail("只允许取消读取中的请求。");
            r.cancel();
            return QJsonObject{{"id", id}, {"state", r.state()}};
          }
          if (r.busy())
            return fail("请求进行中，请稍后读取。");
          if (name == "discover" || name == "more") {
            if (ctx != search || (name == "more" && r.next().isEmpty()))
              return fail("没有下一页搜索结果。");
            const auto q = ctx->search;
            r.discover(q["provider"].toInt(), q["scope"].toString(),
                       q["filter"].toObject()["query"].toString(),
                       q["pulls"].toBool(), name == "more");
          } else if (ctx != detail)
            return fail("请先读取工单详情。");
          else if (name == "inspect")
            r.inspect(p["url"].toString());
          else if (name == "refresh") {
            // 新版本重新加载详情并清空补丁、分区与分页游标，禁止跨版本继续翻页。
            r.inspect(ctx->url);
            ctx->refreshRequired = false;
          } else if (ctx->refreshRequired)
            return fail("请先刷新工单详情。");
          else if (name == "section")
            r.loadSection(p["section"].toInt(), p["more"].toBool());
          else if (write) {
            // 使用平台版本、宿主的权限预检和未决账本。禁止通过 CLI
            // 擅自解除未决保护。
            const auto version = p["version"].toString();
            if (!p["confirm"].toBool() || r.uncertain() ||
                r.state() != TaskRemote::Ready ||
                r.item().value("version").toString() != version ||
                NavigationGuard().blocked())
              return fail("请确认工单版本、操作及未决状态。");
            bool ok = false;
            if (name == "edit") {
              const auto content = p["content"].toObject();
              if (content.size() != 2 || !content["title"].isString() ||
                  !content["description"].isString())
                return fail("需要完整标题和描述。");
              ok = r.edit(version, content["title"].toString(),
                          content["description"].toString(), false);
            }
            if (name == "transition")
              ok = r.transition(version, p["stateId"].toString());
            if (name == "review") {
              const auto review = p["review"].toObject();
              if (review.size() != 2 || !review["body"].isString() ||
                  !review["comments"].isArray())
                return fail("请提供审查正文及批注列表。");
              ok = r.submitReview(version, p["event"].toInt(),
                                  review["body"].toString(),
                                  review["comments"].toArray().toVariantList());
            }
            if (name == "thread")
              ok = r.resolveThread(version, p["thread"].toString(),
                                   p["resolved"].toBool());
            if (name == "rerun")
              ok = r.rerunWorkflow(version, p["run"].toString());
            if (name == "merge")
              ok = r.mergePull(version, p["method"].toInt());
            if (ok)
              ctx->refreshRequired = true;
            if (!ok)
              return fail(
                  r.error().isEmpty()
                      ? QStringLiteral("平台操作未受理，请核对版本与权限。")
                      : r.error());
          }
          if (!r.busy())
            return fail(r.error().isEmpty()
                            ? QStringLiteral("当前状态无法启动此请求。")
                            : r.error());
          return QJsonObject{{"id", ctx->id}, {"state", r.state()}};
        });
  };
  add("discover",
      "搜索平台工单，provider 2 GitHub、3 Linear、4 Jira，filter.query "
      "可为空。",
      {{"provider", "integer"},
       {"scope", "string"},
       {"filter", "object"},
       {"pulls", "boolean"}});
  add("inspect", "读取工单或 PR 链接。", {{"url", "string"}});
  add("status", "按请求 ID 查询状态与结果，offset 从 0 开始。",
      {{"offset", "integer"}});
  add("more", "继续搜索下一页。", {});
  add("refresh", "刷新已选工单。", {});
  add("cancel", "取消正在进行的读取。", {});
  add("section", "加载 PR 分区，6 文件、7 审查、8 检查、11 工作流、14 线程。",
      {{"section", "integer"}, {"more", "boolean"}});
  add("edit", "确认修改工单，content 包含 title 与 description。",
      {{"content", "object"}}, true);
  add("transition", "确认按平台状态 ID 流转。", {{"stateId", "string"}}, true);
  add("review", "确认提交审查，review 含 body 和 comments。",
      {{"event", "integer"}, {"review", "object"}}, true);
  add("thread", "确认解决或重新打开 PR 线程。",
      {{"thread", "string"}, {"resolved", "boolean"}}, true);
  add("rerun", "确认重新运行所选 CI。", {{"run", "string"}}, true);
  add("merge", "确认按所选合并方式合并 PR。", {{"method", "integer"}}, true);
}
} // namespace exagent::control
