#include <QCryptographicHash>
#include "plugins/global_navigation/navigation_guard.h"
#include "plugins/team_directory/team_runtime.h"
#include <QJsonArray>
namespace exagent::builtin {
using Object = QJsonObject;
namespace {
Object checked(const QVariantMap &result, QString *error) {
  *error = result.value("error").toString();
  return Object::fromVariantMap(result);
}
Object done(const QString &reason, QString *error) {
  *error = reason;
  return {{"ok", reason.isEmpty()}};
}
} // namespace
void registerConversationCommands(control::Host &host, teams::TeamRuntime *r) {
  host.addTyped("sessions.planning-access", "读取当前团队、需求或流程会话的模式和可选工作区。0 只读，1 工作区写入。",
                {{"session", "string"}}, [r](const Object &p, QString *e) {
                  auto state = r->planningAccess(p["session"].toString());
                  if (state.isEmpty()) *e = QStringLiteral("请核对当前会话和执行状态。");
                  return Object::fromVariantMap(state);
                });
  host.addTyped("sessions.planning-bind", "为当前本地规划会话所属空项目绑定首个目录并切换为工作区写入。",
                {{"session", "string"}, {"path", "string"}, {"confirm", "boolean"}},
                [r](const Object &p, QString *e) {
                  if (p["confirm"] != true || NavigationGuard().blocked()) {
                    *e = QStringLiteral("请检查工作区和写入授权。");
                    return Object{};
                  }
                  return checked(r->bindPlanningFolder(p["session"].toString(),
                      QUrl::fromLocalFile(p["path"].toString())), e);
                });
  // 切换只影响当前会话的桌面发送，不向后台 sessions.send 或远端调用传递写入能力。
  host.addTyped("sessions.planning-write", "确认当前会话写入。workspace 和 path 须匹配 planning-access 返回的同一目录。",
                {{"session", "string"}, {"workspace", "string"}, {"path", "string"}, {"confirm", "boolean"}},
                [r](const Object &p, QString *e) {
                  if (p["confirm"] != true || NavigationGuard().blocked()) {
                    *e = QStringLiteral("请检查工作区和写入授权。");
                    return Object{};
                  }
                  return checked(r->selectPlanningAccess(p["session"].toString(), 1,
                      p["workspace"].toString(), p["path"].toString()), e);
                });
  host.addTyped("sessions.planning-readonly", "将当前团队、需求或流程会话切回只读。",
                {{"session", "string"}}, [r](const Object &p, QString *e) {
                  return checked(r->selectPlanningAccess(p["session"].toString(), 0, {}, {}), e);
                });
  host.addTyped("sessions.planning-send",
                "确认发送当前规划会话纯文本草稿。按草稿摘要和当前权限复核，target 须为当前 workspace、path 或未绑定时的空对象。",
                {{"session","string"},{"digest","string"},{"mode","integer"},{"target","object"},{"confirm","boolean"}},
                [r, &host](const Object &p, QString *e) {
                  const auto id = p["session"].toString();
                  auto &chat = host.chat;
                  const auto state = r->planningAccess(id);
                  Object target;
                  if (state.contains("workspace"))
                    target = {{"workspace",state["workspace"].toString()}, {"path",state["path"].toString()}};
                  const auto digest = QString::fromLatin1(QCryptographicHash::hash(
                      chat.draft().toUtf8(), QCryptographicHash::Sha256).toHex());
                  // 只消费用户确认的当前纯文本草稿，避免夹带页面附件、历史选区或覆写并发编辑。
                  if (p["confirm"] != true || state.isEmpty() || p["mode"] != state["mode"].toInt() ||
                      p["target"] != target || p["digest"] != digest || NavigationGuard().blocked() ||
                      chat.agent()->busy() || !chat.agent()->account() || !chat.designSelection().isEmpty() ||
                      !chat.agent()->contextLabel().isEmpty() || chat.draft().trimmed().isEmpty()) {
                    *e = QStringLiteral("请核对当前会话和执行状态。");
                    return Object{};
                  }
                  if (!chat.sendMessage()) {
                    *e = chat.errorMessage().isEmpty() ? QStringLiteral("请核对当前会话和执行状态。") : chat.errorMessage();
                    return Object{};
                  }
                  return Object{{"session",id},{"run",chat.agent()->executionInfo(id, {})["id"].toString()}};
                });
  host.addTyped("teams.recheck-reply", "确认发送当前补验询问的纯文本草稿，不能用于批准交付。",
                {{"session","string"},{"request","string"},{"digest","string"},{"confirm","boolean"}},
                [r, &host](const Object &p, QString *e) {
                  auto &chat = host.chat;
                  const auto id = p["session"].toString();
                  const auto tag = r->participationTag(id);
                  const auto digest = QString::fromLatin1(QCryptographicHash::hash(
                      chat.draft().toUtf8(), QCryptographicHash::Sha256).toHex());
                  // 后台派发不保留人工标签。只允许显式确认的当前草稿沿桌面聊天入口发送。
                  if (p["confirm"] != true || id.isEmpty() || id != chat.currentSessionId() ||
                      !r->pendingDeliveryInput(p["request"].toString()) || tag["kind"].toInt() != 4 || tag["request"].toString() != p["request"].toString() ||
                      p["digest"] != digest || NavigationGuard().blocked() || chat.agent()->busy() ||
                      !chat.agent()->account() || !chat.designSelection().isEmpty() ||
                      !chat.agent()->contextLabel().isEmpty() || chat.draft().trimmed().isEmpty()) {
                    *e = QStringLiteral("请核对当前询问、人工参与标签和草稿。");
                    return Object{};
                  }
                  if (!chat.sendMessage()) {
                    *e = chat.errorMessage().isEmpty() ? QStringLiteral("请核对当前会话和执行状态。") : chat.errorMessage();
                    return Object{};
                  }
                  return Object{{"session",id},{"request",p["request"]}};
                });
  host.addTyped("projects.context",
                "读取项目的团队、员工、技能标识、流程库与绑定版本。",
                {{"project", "string"}}, [r](const Object &p, QString *e) {
                  return checked(r->projectRouting(p["project"].toString()), e);
                });
  host.addTyped("flows.publish",
                "分享已保存的流程到本机库。version 为 0 "
                "选草稿，正整数选历史版本。revision 取项目上下文顶层值，roles "
                "为节点 ID 到职位名映射。需用户同意并传 confirm=true。",
                {{"project", "string"},
                 {"name", "string"},
                 {"version", "integer"},
                 {"revision", "integer"},
                 {"roles", "object"},
                 {"confirm", "boolean"}},
                [r](const Object &p, QString *e) {
                  if (!p["confirm"].toBool())
                    return done("尚未确认发布。", e);
                  return done(r->shareWorkflow(
                                  p["project"].toString(), p["version"].toInt(),
                                  p["name"].toString(), p["revision"].toInt(),
                                  p["roles"].toObject().toVariantMap()),
                              e);
                });
  host.addTyped("flows.bind-preview", "只读预览完整绑定，比较 before 与 config。issues 为项目缺口，checks 按意图列出任职问题和匹配结果。不会启动任务。",
                {{"project","string"},{"revision","integer"},{"config","object"}},
                [r](const Object &p, QString *e) {
                  return checked(r->previewProjectBinding(p["project"].toString(),
                      p["revision"].toInt(-1), p["config"].toObject()), e);
                });
  host.addTyped(
      "flows.bind",
      "完整替换绑定。revision 取 binding.revision，config 包含 team 和 routes "
      "数组，每项含 id、version 和 intent（0 默认、1 缺陷、2 审查、3 "
      "新功能）。需用户同意并传 confirm=true。",
      {{"project", "string"},
       {"revision", "integer"},
       {"config", "object"},
       {"confirm", "boolean"}},
      [r](const Object &p, QString *e) {
        if (!p["confirm"].toBool())
          return done("尚未确认绑定。", e);
        const auto project = p["project"].toString();
        const auto revision = p["revision"].toInt(-1);
        const auto config = p["config"].toObject();
        auto result = done(r->bindProjectRoutes(project, revision, config.toVariantMap()), e);
        if (!e->isEmpty()) return result;
        // 确认已写入后再核对配置缺口，避免回读异常导致客户端重放写请求。
        const auto verification = r->previewProjectBinding(project, revision + 1, config);
        result["verification"] = Object::fromVariantMap(verification);
        return result;
      });
  Object route{
      {"project", "string"}, {"requirement", "string"}, {"intent", "integer"}};
  host.addTyped("flows.preview",
                "预览派发。intent 为 -1 自动、0 默认、1 缺陷、2 审查、3 "
                "新功能。检查 ready 和 issues，未就绪禁止启动。出现 localWeb 时须逐批授权后调用 flows.run-local-web。",
                route, [r](const Object &p, QString *e) {
                  auto plan = Object::fromVariantMap(r->requirementRoute(
                      p["project"].toString(), p["requirement"].toString(),
                      p["intent"].toInt()));
                  // 未授权或未配齐时保留逐职位问题，不能把业务阻塞误报成通信失败。
                  if (!plan.contains("issues"))
                    *e = plan["error"].toString();
                  plan["ready"] = !plan["stamp"].toString().isEmpty() &&
                                  plan["error"].toString().isEmpty();
                  return plan;
                });
  route["stamp"] = "string";
  route["confirm"] = "boolean";
  host.addTyped("flows.run-local-web",
                "使用 flows.preview 返回 localWeb 的相同参数和 stamp。须向用户展示工作区、确认版需求、交接副本及宿主离线取证范围，"
                "仅用户明确授权本批后传 confirm=true。最终由用户签收，超时核对 teams.graph-runs，禁止自动重放。",
                route, [r](const Object &p, QString *e) {
                  if (p["confirm"] != true || NavigationGuard().blocked())
                    return done("请先确认本批交接与浏览器范围并检查工作区。", e);
                  return done(r->runLocalWebRoute(p["project"].toString(), p["requirement"].toString(),
                                                   p["intent"].toInt(), p["stamp"].toString()), e);
                });
  host.addTyped("flows.deliver", "从一句需求按项目已绑定的默认网页流程启动。须确认本批交接副本及宿主离线浏览器操作，保留人工签收。request 为唯一 UUID，禁止自动重放。",
                {{"project","string"},{"workspace","string"},{"request","string"},{"goal","string"},
                 {"template","string"},{"version","integer"},{"revision","integer"},{"confirm","boolean"}},
                [r](const Object &p, QString *e) {
                  if (p["confirm"] != true || NavigationGuard().blocked())
                    return done("请先确认本批交接与浏览器范围并检查工作区。",e);
                  return r->startLocalWeb(p,e);
                });
  // 04 首批只读协作信箱。以原派发为稳定索引，不复制员工正文，不把入账推断为已读或唤醒。
  host.addTyped("teams.mailbox", "按项目、批次、员工查看已记录的任务交接索引。只读，不发送消息或触发调度。",
                {{"project","string"},{"id","string"},{"member","string"}},
                [r](const Object &p, QString *e) {
                  r->reload();
                  if (!r->error().isEmpty()) return done(r->error(),e);
                  const auto run=Object::fromVariantMap(r->workflowGraphRunDetails(p["id"].toString()));
                  const auto view=run["executionOverview"].toObject();
                  const auto member=p["member"].toString();
                  const auto deny=[&](){return done(QStringLiteral("协作信箱不可用，请核对项目、批次和任职范围。"),e);};
                  if (member.isEmpty() || p["project"].toString().isEmpty() || run["id"]!=p["id"] ||
                      view["source"]!=run["id"] || view["project"]!=p["project"] ||
                      run["project"]!=p["project"] || view["team"]!=run["team"]) return deny();
                  QHash<QString,Object> work;
                  bool assigned=false;
                  for (const auto &v : view["responsibilities"].toArray()) {
                    const auto row=v.toObject();
                    const auto id=row["task"].toString();
                    if (id.isEmpty() || work.contains(id)) return deny();
                    work.insert(id,row);
                    assigned |= row["member"]==member;
                  }
                  if (!assigned) return deny();
                  QJsonArray items;
                  QSet<QString> seen;
                  for (const auto &v : view["attempts"].toArray()) {
                    const auto attempt=v.toObject();
                    const auto row=work.value(attempt["task"].toString());
                    if (row["member"]!=member) continue;
                    const auto dispatch=attempt["dispatch"].toString();
                    if (attempt["workflow"]!=run["id"] || attempt["assignment"]!=row["assignment"] ||
                        attempt["node"]!=row["node"] || dispatch.isEmpty() || seen.contains(dispatch)) return deny();
                    seen.insert(dispatch);
                    Object item{{"dispatch",dispatch},{"task",row["task"]},{"node",row["node"]},
                                {"attempt",attempt["attempt"]},{"state",attempt["state"]},
                                {"assignment",row["assignment"]},{"updatedAt",attempt["updatedAt"]}};
                    // 旧派发不继承重试后的依赖与文件版本。正文始终走任务详情的实时授权。
                    if (row["dispatch"]==dispatch) {
                      for (auto dep : row["dependencies"].toArray())
                        if (!work.contains(dep.toString())) return deny();
                      item["dependencies"]=row["dependencies"];
                      if (row.contains("deliveryVersion")) item["deliveryVersion"]=row["deliveryVersion"];
                    }
                    items.append(item);
                  }
                  const auto messages=r->collaborationInbox(run["id"].toString(),member,e);
                  if (!e->isEmpty()) return Object{};
                  Object result{{"member",member},{"items",items},{"messages",messages}};
                  for (auto key : {"project","source","team","version","requirement","revision"})
                    result[key]=view[key];
                  return result;
                });
  host.addTyped("teams.collaboration-resolve","仅在用户确认裁决后，用原问题、冲突任务和派发号恢复原岗位答复，仍须独立复核。",
                {{"project","string"},{"id","string"},{"question","string"},{"task","string"},{"dispatch","string"},
                 {"ruling","string"},{"confirm","boolean"}},[r](const Object &p,QString *e){
                  if (p["confirm"]!=true || NavigationGuard().blocked()) return done("需要用户确认裁决。",e);
                  return done(r->resolveCollaboration(p),e);
                });
  host.addTyped("flows.revise", "仅在用户确认本批修订内容后调用。绑定当前签收令牌、技术报告和文件版本，交原开发修改后完整复验，禁止自动重放。",
                {{"id","string"},{"token","string"},{"report","string"},{"version","string"},{"change","string"},{"confirm","boolean"}},
                [r](const Object &p, QString *e) {
                  if (p["confirm"] != true || NavigationGuard().blocked())
                    return done("请核对当前工作区和本次修订授权。",e);
                  return done(r->reviseLocalWeb(p),e);
                });
  host.addTyped("flows.run",
                "限普通流程。使用 flows.preview 的相同参数和 stamp，用户授权执行后传 "
                "confirm=true。可能产生模型费用，超时查询 "
                "teams.graph-runs，禁止自动重放。",
                route, [r](const Object &p, QString *e) {
                  if (!p["confirm"].toBool())
                    return done("尚未确认启动。", e);
                  return done(r->runRequirementRoute(
                                  p["project"].toString(),
                                  p["requirement"].toString(),
                                  p["intent"].toInt(), p["stamp"].toString()),
                              e);
                });
  host.addTyped("requirements.notes", "读取指定版本的批注和文档摘要。",
                {{"requirement", "string"}, {"revision", "integer"}},
                [r](const Object &p, QString *e) {
                  r->reload();
                  auto result = checked(
                      r->requirementDocumentNotes(p["requirement"].toString(),
                                                  p["revision"].toInt()),
                      e);
                  result["newId"] = r->newRequirementNoteRequestId();
                  return result;
                });
  host.addTyped(
      "requirements.annotate",
      "提交批注。record 含 id（notes 返回的 "
      "newId）、requirement、revision、digest、quote 和 text。重试保持原 id。",
      {{"record", "object"}}, [r](const Object &p, QString *e) {
        if (!r->annotateRequirementDocument(
                p["record"].toObject().toVariantMap()))
          return done(r->versionError().isEmpty()
                          ? QStringLiteral("批注保存失败。")
                          : r->versionError(),
                      e);
        return Object{{"ok", true}};
      });
  host.addTyped("requirements.conversation", "查看需求关联会话与计划标题。",
                {{"flow", "string"}}, [r](const Object &p, QString *e) {
                  r->reload();
                  auto id = p["flow"].toString();
                  auto result =
                      checked(r->requirementConversationDetails(id), e);
                  if (e->isEmpty())
                    result["titles"] = QJsonArray::fromStringList(
                        r->requirementPlanTitles(id));
                  return result;
                });
  host.addTyped(
      "acceptance.materials", "查看验收报告版本与文件目录。",
      {{"request", "string"}}, [r](const Object &p, QString *) {
        r->reload();
        auto id = p["request"].toString();
        return Object{
            {"versions",
             QJsonArray::fromVariantList(r->acceptanceReportVersions(id))},
            {"files", QJsonArray::fromVariantList(r->acceptanceFiles(id))}};
      });
  host.addTyped("notifications.pending", "读取待提醒的人工参与事项。", {},
                [r](const Object &, QString *) {
                  r->reload();
                  return Object{
                      {"items", QJsonArray::fromVariantList(
                                    r->pendingParticipationNotices())}};
                });
  host.addTyped("notifications.ack",
                "仅确认已收到对应级别的提醒，不批准事项。level 为 0 至 2。",
                {{"id", "string"}, {"level", "integer"}},
                [r](const Object &p, QString *e) {
                  return done(r->acknowledgeParticipationNotice(
                                  p["id"].toString(), p["level"].toInt())
                                  ? ""
                                  : "提醒不可用。",
                              e);
                });
  host.addTyped(
      "participation.context", "查询会话当前人工参与事项与标签。",
      {{"session", "string"}}, [r](const Object &p, QString *) {
        r->reload();
        auto s = p["session"].toString();
        return Object{
            {"request", Object::fromVariantMap(r->participationContext(s))},
            {"tag", Object::fromVariantMap(r->participationTag(s))}};
      });
  host.addTyped(
      "participation.choice",
      "仅在当前会话追加候选草稿，option 从 0 开始，不发送或审批。",
      {{"session", "string"}, {"request", "string"}, {"option", "integer"}},
      [r, &host](const Object &p, QString *e) {
        auto s = p["session"].toString();
        if (host.chat.currentSessionId() != s)
          return done("请先打开对应会话。", e);
        return done(r->prepareParticipationChoice(s, p["request"].toString(),
                                                  p["option"].toInt())
                        ? ""
                        : "选项已失效。",
                    e);
      });
}
} // namespace exagent::builtin
