#include "provider.h"
#include <QRegularExpression>
#include <QUrlQuery>
namespace exagent::tasklinks::remote {
namespace {
QString repository(const Link &l) {
  return QUrl(l.url).path().section('/', 1, 2);
}
QString prefix(const Link &l) { return "/repos/" + repository(l); }
class Github final : public Provider {
public:
  Request request(Operation op, const Link &link,
                  const QVariantMap &p) const override {
    auto root = prefix(link);
    auto item =
        root + (link.kind == PullRequest ? "/pulls/" : "/issues/") + link.key;
    Request r = base(link, item);
    if (op == Discover) {
      auto term = p.value("query").toString();
      term.replace('\\', "\\\\");
      term.replace('"', "\\\"");
      auto url = r.network.url();
      url.setPath("/search/issues");
      QUrlQuery q;
      q.addQueryItem("q",
                     "repo:" + repository(link) + " " +
                         (p.value("pulls").toBool() ? "is:pr " : "is:issue ") +
                         (term.isEmpty() ? QString{} : "\"" + term + "\""));
      q.addQueryItem("sort", "updated");
      q.addQueryItem("order", "desc");
      q.addQueryItem("per_page", "30");
      int page = p.value("cursor", "1").toString().toInt();
      if (page < 1 || page > 34) {
        r.error = QStringLiteral("GitHub分页超出1000条搜索限制。");
        return r;
      }
      q.addQueryItem("page", QString::number(page));
      url.setQuery(q);
      r.network.setUrl(url);
    } else if (op == Files || op == Reviews || op == Checks) {
      auto url = r.network.url();
      if (op == Checks) {
        const auto sha = p.value("headSha").toString();
        if (!QRegularExpression("^[0-9a-f]{40,64}$").match(sha).hasMatch()) {
          r.error = QStringLiteral("PR提交版本无效。");
          return r;
        }
        url.setPath(root + "/commits/" + sha + "/check-runs");
      } else
        url.setPath(item + (op == Files ? "/files" : "/reviews"));
      QUrlQuery q;
      q.addQueryItem("per_page", "30");
      int page = p.value("cursor", "1").toString().toInt();
      if (page < 1 || page > 100) {
        r.error = QStringLiteral("PR分页参数无效。");
        return r;
      }
      q.addQueryItem("page", QString::number(page));
      url.setQuery(q);
      r.network.setUrl(url);
    } else if(op==ReviewThreads || op==ResolveThread || op==ThreadDetail){
      if(link.kind!=PullRequest){r.error=QStringLiteral("仅PR支持审查线程。");return r;}
      auto url=r.network.url();url.setPath("/graphql");r.network.setUrl(url);
      const QString fields="id isResolved viewerCanResolve viewerCanUnresolve path line pullRequest { url } comments(first:1) { nodes { body } }";
      QJsonObject variables;QString query;
      if(op==ReviewThreads){
        const auto cursor=p.value("cursor").toString();if(cursor.size()>1024){r.error=QStringLiteral("线程分页无效。");return r;}
        variables={{"owner",repository(link).section('/',0,0)},{"repo",repository(link).section('/',1,1)},{"number",link.key.toInt()},{"after",cursor.isEmpty() || cursor=="1"?QJsonValue(QJsonValue::Null):QJsonValue(cursor)}};
        query="query($owner:String!,$repo:String!,$number:Int!,$after:String){repository(owner:$owner,name:$repo){pullRequest(number:$number){reviewThreads(first:30,after:$after){nodes{"+fields+"} pageInfo{hasNextPage endCursor}}}}}";
      }else{
        const auto id=p.value("threadId").toString();if(!QRegularExpression("^[A-Za-z0-9_=-]{1,256}$").match(id).hasMatch()){r.error=QStringLiteral("线程标识无效。");return r;}
        variables={{"id",id}};
        if(op==ThreadDetail)query="query($id:ID!){node(id:$id){... on PullRequestReviewThread{"+fields+"}}}";
        else {r.mutation=true;const auto operation=p.value("resolved").toBool()?"resolveReviewThread":"unresolveReviewThread";query="mutation($id:ID!){"+QString(operation)+"(input:{threadId:$id}){thread{"+fields+"}}}";}
      }
      jsonBody(r,{{"query",query},{"variables",variables}});
    } else if(op==WorkflowRuns || op==WorkflowDetail || op==RerunWorkflow){
      if(link.kind!=PullRequest){r.error=QStringLiteral("仅PR支持工作流操作。");return r;}
      auto url=r.network.url();
      if(op==WorkflowRuns){
        const auto sha=p.value("headSha").toString();
        if(!QRegularExpression("^[0-9a-f]{40,64}$").match(sha).hasMatch()){r.error=QStringLiteral("工作流提交版本无效。");return r;}
        url.setPath(root+"/actions/runs");QUrlQuery query;query.addQueryItem("head_sha",sha);query.addQueryItem("per_page","30");const int page=p.value("cursor","1").toString().toInt();if(page<1 || page>100){r.error=QStringLiteral("工作流分页无效。");return r;}query.addQueryItem("page",QString::number(page));url.setQuery(query);
      }else{
        const auto id=p.value("runId").toString();
        if(!QRegularExpression("^[1-9][0-9]{0,18}$").match(id).hasMatch()){r.error=QStringLiteral("工作流标识无效。");return r;}
        url.setPath(root+"/actions/runs/"+id+(op==RerunWorkflow?"/rerun-failed-jobs":""));
        if(op==RerunWorkflow){r.method="POST";r.mutation=true;}
      }
      r.network.setUrl(url);
    } else if(op==MergePull){
      const auto sha=p.value("headSha").toString();const int method=p.value("mergeMethod").toInt();
      if(link.kind!=PullRequest || !QRegularExpression("^[0-9a-f]{40,64}$").match(sha).hasMatch() || method<1 || method>3){r.error=QStringLiteral("PR合并版本或方式无效。");return r;}
      auto url=r.network.url();url.setPath(item+"/merge");r.network.setUrl(url);
      jsonBody(r,{{"sha",sha},{"merge_method",method==1?"merge":method==2?"squash":"rebase"}},"PUT");r.mutation=true;
    } else if (op == Edit) {
      QJsonObject fields;
      if (p.contains("title"))
        fields["title"] = p.value("title").toString();
      if (p.contains("description"))
        fields["body"] = p.value("description").toString();
      jsonBody(r, fields, "PATCH");
      r.mutation = true;
    } else if (op == Transition) {
      auto state = p.value("stateId").toString();
      if (state != "open" && state != "closed") {
        r.error = QStringLiteral("GitHub状态无效。");
        return r;
      }
      jsonBody(r, {{"state", state}}, "PATCH");
      r.mutation = true;
    } else if (op == SubmitReview) {
      auto event = p.value("event").toInt();
      if (link.kind != PullRequest || event < 1 || event > 3) {
        r.error = QStringLiteral("PR审查动作无效。");
        return r;
      }
      auto url = r.network.url();
      url.setPath(item + "/reviews");
      r.network.setUrl(url);
      jsonBody(r, {{"event", event == 1   ? "COMMENT"
                             : event == 2 ? "APPROVE"
                                          : "REQUEST_CHANGES"},
                   {"body", p.value("body").toString()},
                   {"commit_id", p.value("headSha").toString()},
                   {"comments", QJsonArray::fromVariantList(
                                    p.value("comments").toList())}});
      r.mutation = true;
    } else if (op != Detail && op != Workflow)
      r.error = QStringLiteral("GitHub操作暂不支持。");
    if (r.mutation && r.network.rawHeader("Authorization").isEmpty())
      r.error = QStringLiteral("远端写入需要配置GH_TOKEN。");
    return r;
  }
  QVariantMap decode(Operation op, const Link &link, const QJsonValue &v,
                     const QVariantMap &p) const override {
    auto o = v.toObject();
    if (op == Detail) {
      auto actual = parse(o["html_url"].toString());
      if (actual.url != link.url)
        return {{"error", QStringLiteral("GitHub响应不属于当前任务。")}};
      bool merged = o["merged"].toBool();
      auto result = issue(link, o["title"].toString(), o["body"].toString(),
                          o["updated_at"].toString(), o["state"].toString(),
                          merged ? "merged" : o["state"].toString(),
                          merged                   ? 3
                          : o["state"] == "closed" ? 2
                          : o["draft"].toBool()    ? 4
                                                   : 1);
      if (link.kind == PullRequest) {
        result["headSha"] = o["head"].toObject()["sha"].toString();
        result["baseSha"] = o["base"].toObject()["sha"].toString();
        result["baseRef"] = o["base"].toObject()["ref"].toString();
        result["headRef"] = o["head"].toObject()["ref"].toString();
        result["changedFiles"] = o["changed_files"].toInt();
      }
      result["workflow"] =
          merged ? QVariantList{}
                 : QVariantList{QVariantMap{{"id", "open"},
                                            {"label", QStringLiteral("打开")}},
                                QVariantMap{{"id", "closed"},
                                            {"label", QStringLiteral("关闭")}}};
      result["version"] = fingerprint(result);
      return result;
    }
    if (op == Discover) {
      QVariantList items;
      for (auto entry : o["items"].toArray()) {
        auto item = entry.toObject();
        auto l = parse(item["html_url"].toString());
        if (l.kind == Invalid || repository(l) != repository(link))
          continue;
        items.append(issue(l, item["title"].toString(), {},
                           item["updated_at"].toString(),
                           item["state"].toString(), item["state"].toString(),
                           item["state"] == "closed" ? 2 : 1));
      }
      int page = p.value("cursor", "1").toString().toInt();
      return {{"items", items},
              {"next", page * 30 < qMin(1000, o["total_count"].toInt())
                           ? QString::number(page + 1)
                           : QString{}},
              {"limited", o["incomplete_results"].toBool() ||
                              o["total_count"].toInt() > 1000}};
    }
    if (op == Files || op == Reviews || op == Checks) {
      auto entries = op == Checks ? o["check_runs"].toArray() : v.toArray();
      QVariantList items;
      for (const auto &entry : entries) {
        auto e = entry.toObject();
        if (op == Files)
          items.append(
              QVariantMap{{"path", e["filename"].toString()},
                          {"previousPath", e["previous_filename"].toString()},
                          {"statusLabel", e["status"].toString()},
                          {"patch", e["patch"].toString().left(262144)},
                          {"truncated", e["patch"].toString().size() > 262144},
                          {"additions", e["additions"].toInt()},
                          {"deletions", e["deletions"].toInt()}});
        else if (op == Reviews)
          items.append(
              QVariantMap{{"id", QString::number(e["id"].toInteger())},
                          {"author", e["user"].toObject()["login"].toString()},
                          {"statusLabel", e["state"].toString()},
                          {"body", e["body"].toString().left(65536)},
                          {"commit", e["commit_id"].toString()}});
        else
          items.append(QVariantMap{
              {"id", QString::number(e["id"].toInteger())},
              {"commit", e["head_sha"].toString()},
              {"name", e["name"].toString()},
              {"statusLabel",
               e["status"].toString() + " / " + e["conclusion"].toString()},
              {"summary",
               e["output"].toObject()["summary"].toString().left(65536)}});
      }
      int page = p.value("cursor", "1").toString().toInt();
      return {{"items", items},
              {"next", entries.size() == 30 && page < 100
                           ? QString::number(page + 1)
                           : QString{}}};
    }
    if(op==ReviewThreads || op==ResolveThread || op==ThreadDetail){
      if(!o["errors"].toArray().isEmpty())return {{"error",QStringLiteral("GitHub线程请求失败，请核对权限和状态。")}};
      const auto data=o["data"].toObject();QJsonArray nodes;QJsonObject page;
      if(op==ReviewThreads){const auto connection=data["repository"].toObject()["pullRequest"].toObject()["reviewThreads"].toObject();if(!connection["nodes"].isArray())return {{"error",QStringLiteral("线程列表响应无效。")}};nodes=connection["nodes"].toArray();page=connection["pageInfo"].toObject();}
      else nodes={op==ThreadDetail?data["node"]:data[p.value("resolved").toBool()?"resolveReviewThread":"unresolveReviewThread"].toObject()["thread"]};
      QVariantList rows;
      for(const auto &value:nodes){const auto node=value.toObject();if(node["pullRequest"].toObject()["url"].toString()!=link.url || !node["isResolved"].isBool())continue;
        rows.append(QVariantMap{{"id",node["id"].toString()},{"resolved",node["isResolved"].toBool()},{"canResolve",node["viewerCanResolve"].toBool()},{"canUnresolve",node["viewerCanUnresolve"].toBool()},{"path",node["path"].toString()},{"line",node["line"].toInt()},{"body",(node["comments"].toObject()["nodes"].toArray().isEmpty()?QJsonValue():node["comments"].toObject()["nodes"].toArray().at(0)).toObject()["body"].toString().left(65536)},{"statusLabel",node["isResolved"].toBool()?QStringLiteral("已解决"):QStringLiteral("未解决")}});
      }
      if(op!=ReviewThreads){if(rows.size()!=1)return {{"error",QStringLiteral("线程不属于当前PR或结果无法确认。")}};auto row=rows.first().toMap();if(op==ResolveThread && row.value("resolved").toBool()!=p.value("resolved").toBool())return {{"error",QStringLiteral("线程状态读回不一致。")}};return row;}
      return {{"items",rows},{"next",page["hasNextPage"].toBool()?page["endCursor"].toString():QString()}};
    }
    if(op==RerunWorkflow)return {{"accepted",true}};
    if(op==WorkflowRuns || op==WorkflowDetail){
      QVariantList rows;const auto entries=op==WorkflowRuns?o["workflow_runs"].toArray():QJsonArray{o};
      for(const auto &entry:entries){
        const auto run=entry.toObject();bool belongs=false;
        for(const auto &pr:run["pull_requests"].toArray())if(QString::number(pr.toObject()["number"].toInteger())==link.key)belongs=true;
        if(!belongs || run["head_sha"].toString()!=p.value("headSha").toString())continue;
        rows.append(QVariantMap{{"id",QString::number(run["id"].toInteger())},{"name",run["name"].toString()},{"statusLabel",run["status"].toString()+" / "+run["conclusion"].toString()},{"headSha",run["head_sha"].toString()},{"completed",run["status"]=="completed"},{"conclusion",run["conclusion"].toString()},{"canRerun",run["status"]=="completed" && (run["conclusion"]=="failure" || run["conclusion"]=="timed_out" || run["conclusion"]=="cancelled")},{"attempt",run["run_attempt"].toInt()}});
      }
      if(op==WorkflowDetail)return rows.size()==1?rows.first().toMap():QVariantMap{{"error",QStringLiteral("工作流不属于当前PR或提交已变化。")}};
      const int page=p.value("cursor","1").toString().toInt();return {{"items",rows},{"next",entries.size()==30 && page<100?QString::number(page+1):QString()},{"limited",entries.size()==30 && page==100}};
    }
    if(op==MergePull){
      if(!o["merged"].isBool() || !o["merged"].toBool() || !QRegularExpression("^[0-9a-f]{40,64}$").match(o["sha"].toString()).hasMatch())return {{"error",QStringLiteral("PR合并结果无法确认，请到平台核对。")}};
      return {{"mergeSha",o["sha"].toString()}};
    }
    if (op == SubmitReview) {
      if (o["commit_id"].toString() != p.value("headSha").toString() ||
          o["id"].toInteger() <= 0)
        return {{"error", QStringLiteral("审查响应无法确认，请勿重复提交。")}};
      return {{"id", QString::number(o["id"].toInteger())},
              {"statusLabel", o["state"].toString()}};
    }
    return {};
  }
};
} // namespace
std::unique_ptr<Provider> githubProvider() {
  return std::make_unique<Github>();
}
} // namespace exagent::tasklinks::remote
