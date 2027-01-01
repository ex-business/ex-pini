#include "plugins/team_directory/projects/manager_binding.h"
#include "application/project/project_resource_manager.h"
#include "plugins/team_directory/configuration/configuration_defaults.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/skills/skill_catalog.h"
#include "project_routes.h"
#include "plugins/team_directory/orchestration/delivery/delivery_lineage.h"
#include "plugins/team_directory/orchestration/delivery/rework_feedback.h"
#include "plugins/team_directory/orchestration/requirements/project_task.h"
#include "runtime/workflow/graph_history.h"
#include "plugins/team_directory/orchestration/delivery/evidence_items.h"
#include "plugins/team_directory/orchestration/requirements/project_requirement.h"
#include "plugins/team_directory/conversation/dialogue.h"
#include "runtime/workflow/delivery_plan.h"
#include <QCryptographicHash>
#include <QCache>
#ifdef Q_OS_UNIX
#include <sys/stat.h>
#endif
#include <QDebug>
#include <QDir>
#include <QDirIterator>
#include <QRegularExpression>
#include "runtime/workflow/adaptive_delivery.h"
#include <QSaveFile>
#include <QScopeGuard>

namespace exagent::teams {
using namespace runtime_detail;
namespace {
struct Role {
  QString name, person, skill, instructions;
};
const QList<Role> defaultRoles{
    {"前端开发", "陆宸", "pini-web-build",
     "依据通过的需求与设计实现离线交互。先确认共享状态、输入边界与回退行为，更"
     "新后逐条核对统计和可见反馈。"},
    {"视觉设计", "林音", "pini-web-design",
     "以用户主要操作组织页面。给出原创视觉、尺寸与状态规范，验证紧凑布局、文字"
     "对比、焦点与悬停。"},
    {"独立评审", "顾远", "pini-web-review",
     "从原目标独立检查本轮交接。复算边界，提出可复现的问题和明确修改要求；复审"
     "核对每项整改，不替代最终实测。"},
    {"需求策划", "夏青", "pini-web-planning",
     "从一句目标自主定义产品范围、主要对象、领域约束和异常反馈。把合理假设写清"
     "，明确每个验收编号的可观测成功条件。"},
    {"独立验收", "何安", "pini-web-verification",
     "独立设计操作路径，核对本版页面、源码、每组原始实拍与记录。分开记录失败与"
     "缺证，不沿用旧版结论。"}};
// AI 决定岗位、人员、专项技能及分阶段任务。授权能力、阶段顺序和签收人由宿主固定。
QList<Role> deliveryRoles(const QJsonObject &recipe) {
  if (recipe.isEmpty()) return defaultRoles;
  QList<Role> result;
  QSet<QString> names, jobs;
  const auto shared=recipe.value("exchange").toObject();
  const auto staff = shared["mode"]==2 ? shared["staff"].toObject() : recipe["staff"].toObject();
  const auto skillSource=shared["mode"]==2 ? shared["skillSource"].toString() : recipe["source"].toString();
  // 复杂视觉项目允许增加独立设计评审，其他岗位和写权限顺序保持不变。
  QStringList keys{"developer","designer","reviewer","planner","tester"};
  // 简单项目可显式合并两项只读创作职责，开发、独立评审与验收仍分别任职。
  if (staff.contains("productDesigner"))
    keys=QStringList{"developer","productDesigner","reviewer","tester"};
  else if (staff.contains("designReviewer")) keys << "designReviewer";
  if (staff.size()!=keys.size()) return {};
  for (const auto &key : keys) {
    const auto item = staff[key].toObject();
    const auto name = item["person"].toString().trimmed();
    const auto job = item["job"].toString().trimmed();
    const auto skill = item["skill"].toString().trimmed();
    if (item.size()!=3 || names.contains(name) || jobs.contains(job) ||
        name.isEmpty() || name.size()>24 || job.isEmpty() || job.size()>24 ||
        skill.isEmpty() || skill.size()>300) return {};
    names.insert(name);
    jobs.insert(job);
    result.append(Role{job,name,"ai-"+skillSource.left(20)+"-"+key,skill});
  }
  return result;
}

// 复用岗位只沿用基础技能。本项目的专项指令仅进入本项目节点，不覆盖其他项目的员工配置。
QString stageSkill(const QJsonObject &recipe,int stage) {
  if (recipe.value("exchange").toObject()["mode"]!=2 || stage<1 || stage>6) return {};
  const auto staff=recipe["staff"].toObject();
  QStringList keys{"planner","reviewer","designer","designReviewer","developer","tester"};
  if (!staff.contains("designReviewer")) keys[3]="reviewer";
  if (staff.contains("productDesigner")) keys[0]=keys[2]="productDesigner";
  return staff[keys.at(stage-1)].toObject()["skill"].toString().trimmed();
}

const QJsonArray readAccess{"project.discover",  "repository.read",
                            "execution.run",     "conversation.read",
                            "conversation.send", "artifact.read",
                            "review.create"};
const QJsonArray writeAccess = [] {
  auto access = readAccess;
  for (const auto *cap :
       {"repository.write", "knowledge.propose", "artifact.write", "git.stage",
        "git.commit", "git.merge", "git.push"})
    access.append(cap);
  return access;
}();
// 只冻结本项目授权链及引用的技能，其他团队发布或安装技能不应打断已确认的初始化。
QJsonObject setupScope(const QJsonObject &directory, const QJsonObject &catalog,
                       const QString &project, const QString &team) {
  QJsonObject selected, pins, items;
  QSet<QString> used;
  auto include = [&](const QJsonArray &refs) {
    for (const auto &ref : refs)
      used.insert(ref.toObject()["id"].toString());
  };
  auto take = [&](const QString &table, const QString &field,
                  const QSet<QString> &keys, const QString &link = "id") {
    QSet<QString> ids;
    QJsonArray rows;
    for (const auto &value : directory[table].toArray()) {
      const auto row = value.toObject();
      if (!keys.contains(row[field].toString())) continue;
      rows.append(row);
      ids.insert(row[link].toString());
      include(row["skills"].toArray());
    }
    selected[table] = rows;
    return ids;
  };
  take("teams", "id", {team});
  const auto positions = take("positions", "teamId", {team});
  take("grades", "positionId", positions);
  const auto members = take("members", "teamId", {team});
  const auto endpoints = take("assignments", "memberId", members, "endpointId");
  take("endpoints", "id", endpoints);
  const auto bindings = take("bindings", "projectId", {project});
  take("grants", "bindingId", bindings);
  const auto refs = catalog["bindings"].toObject();
  for (auto it = refs.begin(); it != refs.end(); ++it) {
    if (it.key() != "team:" + team && it.key() != "project:" + project &&
        !it.key().startsWith("node:" + project + ":")) continue;
    pins[it.key()] = it.value();
    include(it.value().toArray());
  }
  const auto installed = catalog["items"].toObject();
  for (const auto &id : used) items[id] = installed.value(id);
  return {{"directory", selected}, {"bindings", pins}, {"items", items}};
}

bool setupMatches(const QJsonObject &plan, const QJsonObject &directory,
                  const QJsonObject &catalog) {
  // 老断点没有局部快照，继续使用原始全量比对，不追认当前状态。
  if (!plan.contains("scopeVersion"))
    return plan["directory"] == digest(directory) && plan["skills"] == digest(catalog);
  return plan["scopeVersion"] == 2 &&
         plan["scope"] == digest(setupScope(directory, catalog, plan["project"].toString(),
                                            plan["team"].toString()));
}

QString acceptance(const QString &goal) {
  QString body = QStringLiteral("AC01｜直接离线打开，原创界面完整，标准和紧凑 "
                                "PC 视口可操作，无外部依赖。\n");
  if (goal.contains(QRegularExpression("游戏|解谜|闯关|小游戏")))
    return body + QStringLiteral("AC02｜从开始到关键玩法和状态变化有真实操作证"
                                 "据，规则和反馈一致。\nAC03｜验证边界输入、结"
                                 "算或阶段完成，重开后本局恢复初始状态。");
  if (goal.contains(QRegularExpression("调度|排程|调配|管理|排班")))
    return body + QStringLiteral(
                      "AC02｜组合筛选并核对选中值与匹配结果，完成核心业务操作，"
                      "核对共享资源、明细及汇总联动。\nAC03｜实际"
                      "触发一次约束拦截并核对无误写，调整和撤销后统计正确。");
  return body +
         QStringLiteral(
             "AC02｜按用户目标走完主要使用路径，内容与交互结果可直接核对。\nAC0"
             "3｜验证次要路径、返回操作及键盘可达性，确认界面状态一致。");
}
QJsonObject webGraph(const QString &criteria, const QStringList &members,
                     QVariantMap &positions, const QJsonObject &recipe = {}) {
  const auto roles = deliveryRoles(recipe);
  if (roles.isEmpty()) return {};
  // 使用与项目编排助手相同的阶段、审批和独立复验协议，预览时用岗位占位。
  QJsonObject input{
      {"mode", int(deliveryPlan::Mode::Browser)},
      {"name", "自主交付 · 离线网页"},
      {"scope",
       "仅交付本地离线 PC "
       "网页，按目标自主决定细节，使用原创本地素材和示例内容。仅开发在交付目录"
       "写入，入口 "
       "index.html。禁止安装、联网、员工取证脚本、故障模拟、单元测试、Git "
       "操作与发布。"
       // 离线宿主只能操作网页内目标。系统弹层不可定位，按键完成也不能证明选值改变。
       "宿主离线浏览器支持网页内点击与按键，无法可靠操作系统菜单、原生 select "
       "弹层或系统对话框。"
       "策划、设计、评审须核对关键路径可操作性。用户未指定控件时，筛选、选项和"
       "确认请用可聚焦的页内按钮组或页内列表，"
       "呈现选中值、结果及重置反馈，保留键盘支持。开发和验收必须用实际操作及前"
       "后画面证明状态变化，不能仅凭动作成功判通过。"},
      {"criteria", criteria}};
  const QStringList keys{"developer", "designer", "reviewer", "planner",
                         "tester"};
  if (!members.isEmpty() && members.size()!=roles.size()) return {};
  const auto roleIndex=[&](int index) {
    if (roles.size()!=4) return index;
    return index==3 ? 1 : index==4 ? 3 : index;
  };
  for (int i = 0; i < keys.size(); ++i) {
    const auto j=roleIndex(i);
    input[keys[i]] = members.isEmpty() ? roles[j].name : members.at(j);
  }
  QString error;
  auto graph = deliveryPlan::build(input, &error);
  if (!error.isEmpty())
    return {};
  auto nodes = graph["nodes"].toArray();
  for (int i = 0; i < nodes.size(); ++i) {
    auto node = nodes[i].toObject();
    if (node["kind"] != 1)
      continue;
    const auto stage = deliveryPlan::stage(node);
    const int job = stage==deliveryPlan::Stage::DesignReview && roles.size()>keys.size()
        ? keys.size() : roleIndex(keys.indexOf(deliveryPlan::role(stage)));
    if (job < 0)
      return {};
    if (!members.isEmpty()) node["employee"]=members.at(job);
    positions[node["id"].toString()] = roles[job].name;
    if (members.isEmpty()) {
      node["employee"] = "";
      node["role"] = roles[job].name;
    }
    if (!recipe.isEmpty()) {
      auto prompt = node["prompt"].toString();
      const auto step = recipe["steps"].toArray().at(int(stage)-1).toString();
      const auto special=stageSkill(recipe,int(stage));
      prompt.insert(prompt.indexOf("范围："), "本阶段交付："+step+"\n"+
          (special.isEmpty()?QString{}:QStringLiteral("本项目专项方法：")+special+"\n"));
      node["prompt"] = prompt;
    }
    if (stage == deliveryPlan::Stage::Development) {
      auto prompt = node["prompt"].toString();
      prompt.insert(
          prompt.indexOf('\n') + 1,
          QStringLiteral(
              "PINI_COLLAB=1\n先自主拆分，遇到跨岗依赖请相关员工答疑。"));
      node["prompt"] = prompt;
    }
    nodes[i] = node;
  }
  graph["nodes"] = nodes;
  return graph;
}

// 只复用完全相同的公开流程。用户调整过的节点、提示和审批边界不能被同名模板替换。
QJsonObject matchingRoute(const QJsonObject &library, const QString &criteria, const QJsonObject &recipe = {}) {
  QVariantMap slotsByNode;
  auto expected = webGraph(criteria, {}, slotsByNode, recipe);
  for (const auto &value : library["templates"].toArray()) {
    const auto entry = value.toObject();
    const auto versions = entry["versions"].toArray();
    if (versions.isEmpty() || expected.isEmpty())
      continue;
    expected["name"] = entry["name"];
    if (versions.last().toObject()["graph"] == expected)
      return {{"intent", 0}, {"id", entry["id"]}, {"version", versions.size()}};
  }
  return {};
}
// 接管只核对目录元数据，不把文件名或内容发送给规划模型。链接和特殊文件一律停止。
constexpr qint64 proofLimit=512LL*1024*1024;
// 缓存只在宿主本线程保存摘要，不存原文件。重启、签收和元数据不可靠的平台一律重读。
struct FileDigest { QByteArray stamp; QString hash; };
QByteArray fileIdentity(QFile &file,bool &stable) {
#ifdef Q_OS_UNIX
  struct stat fd{},path{};
  stable=::fstat(file.handle(),&fd)==0 && ::lstat(QFile::encodeName(file.fileName()).constData(),&path)==0 &&
      S_ISREG(fd.st_mode) && S_ISREG(path.st_mode) && fd.st_dev==path.st_dev && fd.st_ino==path.st_ino;
  if (!stable) return {};
  const auto stamp=[](const struct stat &s) {
#ifdef Q_OS_DARWIN
    const auto m=s.st_mtimespec,c=s.st_ctimespec;
#else
    const auto m=s.st_mtim,c=s.st_ctim;
#endif
    const qint64 data[]{qint64(s.st_dev),qint64(s.st_ino),qint64(s.st_size),qint64(s.st_mode),
                        m.tv_sec,m.tv_nsec,c.tv_sec,c.tv_nsec};
    return QByteArray(reinterpret_cast<const char*>(data),sizeof(data));
  };
  const auto result=stamp(fd);
  stable=result==stamp(path);
  return result;
#else
  Q_UNUSED(file);
  stable=true;
  return {};
#endif
}
bool inspectWorkspace(const Project &p, const WorkspaceBinding &w, bool &existing, qint64 *bytes=nullptr) {
  existing=false;
  QString error;
  if (resources::describe(p, w, false, {}, &error).isEmpty() ||
      !error.isEmpty())
    return false;
  const QSet<QString> allowed{
      "requirements",      "design", "design/brand", "design/illustrations",
      "design/prototypes", "src",    "docs",         "deliveries",
      "evidence"};
  QDirIterator entries(w.path,
                       QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden |
                           QDir::System,
                       QDirIterator::Subdirectories);
  int count=0;
  while (entries.hasNext()) {
    if (++count>20000) return false;
    const auto relative = QDir(w.path).relativeFilePath(entries.next());
    if (entries.fileInfo().isSymLink())
      return false;
    if (relative == ".pini" || relative.startsWith(".pini/"))
      continue;
    const auto info=entries.fileInfo();
    if ((!info.isDir() && !info.isFile()) || !info.isReadable()) return false;
    // 预览只统计文件大小，不在授权前读取正文。超过上限后只记录超限标志。
    if (bytes && info.isFile() && *bytes<=proofLimit)
      *bytes+=qMin<qint64>(info.size(),proofLimit+1);
    if (!info.isDir() || !allowed.contains(relative)) existing=true;
  }
  return true;
}
// 仅在接管确认后取基线。按相对路径和内容生成有序摘要，不向模型暴露原文件名或正文。
// 排除宿主私有交接和本批交付，遇到链接、超预算或不稳定文件时不出具一致证明。
QJsonObject workspaceProof(const QString &path,const QString &delivery,bool incremental=false) {
  static thread_local QCache<QString,FileDigest> cache(20000);
  const QDir root(path);
  if (!root.exists() || !root.isReadable() || !QFileInfo(path).isExecutable() || QFileInfo(path).isSymLink()) return {};
  QStringList dirs{QString()};
  QJsonObject entries;
  int files=0;
  qint64 remaining=proofLimit;
  while (!dirs.isEmpty()) {
    const auto dir=dirs.takeLast();
    QDirIterator it(root.filePath(dir),QDir::AllEntries|QDir::NoDotAndDotDot|QDir::Hidden|QDir::System);
    while (it.hasNext()) {
      const auto key=root.relativeFilePath(it.next());
      const auto info=it.fileInfo();
      if (info.isSymLink() || !info.isReadable()) return {};
      if (key==".pini" || key==delivery) {
        if (!info.isDir()) return {};
        continue;
      }
      if (entries.size()>=20000) return {};
      if (info.isDir()) {
        if (!info.isExecutable()) return {};
        dirs.append(key);
        entries[key]=0;
        continue;
      }
      if (!info.isFile() || info.size()>remaining) return {};
      QFile file(info.filePath());
      if (!file.open(QIODevice::ReadOnly)) return {};
      QCryptographicHash hash(QCryptographicHash::Sha256);
      qint64 size=info.size();
      remaining-=size;
      bool stable=false;
      const auto stamp=fileIdentity(file,stable);
      if (!stable || size<0 || file.size()!=size) return {};
      const auto *cached=incremental && !stamp.isEmpty()?cache.object(file.fileName()):nullptr;
      if (cached && cached->stamp==stamp) {
        if (fileIdentity(file,stable)!=stamp || !stable) return {};
        entries[key]=cached->hash;
        ++files;
        continue;
      }
      while (size>0) {
        const auto chunk=file.read(qMin<qint64>(size,1024*1024));
        if (chunk.isEmpty()) return {};
        hash.addData(chunk);
        size-=chunk.size();
      }
      if (!file.atEnd() || file.error()!=QFileDevice::NoError || file.size()!=info.size() ||
          QFileInfo(file).lastModified()!=info.lastModified()) return {};
      if (fileIdentity(file,stable)!=stamp || !stable) return {};
      const auto hex=QString::fromLatin1(hash.result().toHex());
      entries[key]=hex;
      if (!stamp.isEmpty()) cache.insert(file.fileName(),new FileDigest{stamp,hex});
      ++files;
    }
  }
  return {{"hash",digest(entries)},{"files",files},{"directories",entries.size()-files}};
}
// 只有需要发布新流程时才检查实例流程目录，复用已发布模板不要求写入这里。
bool canPublishGraph() {
  const QFileInfo folder(rootPath()+"/graphs");
  return !folder.isSymLink() && (!folder.exists() ||
         (folder.isDir() && folder.isWritable() && folder.isExecutable()));
}
bool blank(const Project &p,const WorkspaceBinding &w) {
  bool existing=false;
  return inspectWorkspace(p,w,existing) && !existing;
}
QVariantMap failed(const QString &why) {
  return {{"error", why.isEmpty()
                        ? QStringLiteral("未收到启动回执，请核对当前项目记录。")
                        : why}};
}

// 断点只保存在实例私有目录，不从交付目录读取授权指令。按项目保留原回执。
enum class SetupState : int { Pending = 1, Started = 2, Blocked = 3 };
QString setupPath(const QString &project) {
  return rootPath() + "/autonomous-" + project + ".json";
}
QJsonObject loadSetup(const QString &project) {
  if (QUuid(project).isNull())
    return {};
  QFile in(setupPath(project));
  if (!in.exists() || QFileInfo(in).isSymLink() ||
      !in.open(QIODevice::ReadOnly) || in.size() > 65536)
    return {};
  const auto record = QJsonDocument::fromJson(in.readAll()).object();
  return record["project"] == project ? record : QJsonObject{};
}
// 原子安装前失败且目录修订未前进，才允许用户重新预览建队。撤权后的目录不能据此重建。
bool stoppedAfterInstall(const QJsonObject &prior,const QJsonObject &directory) {
  if (prior["state"]!=int(SetupState::Blocked)) return false;
  return !prior.contains("beforeInstall") || prior["beforeInstall"]!=directory["revision"] ||
         !find(directory,"teams",prior["team"].toString()).isEmpty();
}
bool saveSetup(QJsonObject plan, SetupState state) {
  plan["state"] = int(state);
  const auto file = setupPath(plan["project"].toString());
  if (QFileInfo(file).isSymLink())
    return false;
  QSaveFile out(file);
  const auto bytes = QJsonDocument(plan).toJson(QJsonDocument::Compact);
  return out.open(QIODevice::WriteOnly) &&
         out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) &&
         out.write(bytes) == bytes.size() && out.commit();
}
} // namespace

// 目标只认本机确认过的原始批次。摘要引用随批次固化，撤权时账本中的有效状态仍为最终依据。
QJsonObject routes::exchangeLink(const QString &project,const QString &batch) {
  const auto setup=loadSetup(project);
  if (setup["state"]==int(SetupState::Blocked) || (!batch.isEmpty() && setup["adaptiveRun"]!=batch)) return {};
  return setup["approvedLink"].toObject();
}

// 只采用启动确认时冻结的本批授权，不能从员工输出或旧版记录推断下载权限。
QJsonObject routes::managerBinding(const QJsonObject &batch) {
  if (!batch.contains("managerDigest")) return {};
  const auto setup=loadSetup(batch["project"].toString());
  const auto binding=setup["manager"].toObject();
  if (setup["adaptiveRun"]!=batch["id"] || setup["state"]==int(SetupState::Blocked) ||
      binding["team"]!=batch["team"] || binding["workspace"]!=batch["localWeb"].toObject()["workspace"] ||
      binding["project"]!=batch["project"] || digest(binding)!=batch["managerDigest"]) return {};
  return binding;
}
bool routes::csvCaptureAllowed(const QJsonObject &batch) {
  const auto web=batch["localWeb"].toObject();
  const auto setup=loadSetup(batch["project"].toString());
  return !batch["id"].toString().isEmpty() && setup["csvRun"]==batch["id"] &&
      setup["team"]==batch["team"] && setup["workspace"]==web["workspace"] && setup["path"]==web["root"];
}

// 新批次直接保存原始摘要，签收不依赖可被覆盖的项目初始化断点。旧批只认同一批次的原记录。
bool routes::freezeOriginalFiles(QJsonObject &batch,QString *error) {
  const auto setup=loadSetup(batch["project"].toString());
  if (setup.contains("adaptiveRun") && setup["adaptiveRun"]==batch["id"]) {
    const auto scope=batch["localWeb"].toObject();
    const auto recipe=setup["recipe"].toObject();
    const auto phases=recipe.contains("phases")?recipe.value("phases"):QJsonValue(QJsonArray{});
    if (setup["team"]!=batch["team"] || setup["workspace"]!=scope["workspace"] ||
        setup["path"]!=scope["root"] || !adaptive::validPhases(phases,setup.contains("manager")) ||
        (setup["takeover"]==1 && setup["proofRun"]!=batch["id"])) {
      *error=QStringLiteral("自主编排的工作区、阶段或团队已变化，未启动。");
      return false;
    }
    batch["phases"]=phases;
    if (setup.contains("manager")) {
      batch["managerDigest"]=digest(setup["manager"].toObject());
      // 只在新建且确认经理的批次冻结动态策略，旧运行不升级。
      batch["managerPolicy"]=1;
      batch["continuousPolicy"]=1;
      batch["stagePolicy"]=1;
    }
  }
  if (setup["takeover"]!=1 || setup["proofRun"]!=batch["id"]) return true;
  const auto web=batch["localWeb"].toObject();
  const auto before=setup["originalFiles"].toObject();
  if (setup["team"]!=batch["team"] || setup["workspace"]!=web["workspace"] ||
      setup["path"]!=web["root"] || before.isEmpty()) {
    *error=QStringLiteral("接管基线缺失或与当前授权不符，请核对原目录和启动记录。");
    return false;
  }
  batch["originalFiles"]=before;
  return true;
}

bool routes::checkOriginalFiles(const QJsonObject &batch,QString *error) {
  if (batch["localWeb"].toObject().isEmpty()) return true;
  auto record=batch;
  if (!record.contains("originalFiles") && !freezeOriginalFiles(record,error)) return false;
  if (!record.contains("originalFiles")) return true;
  const auto before=record["originalFiles"].toObject();
  // 只有预览明确提示并确认的超限目录才允许人工核对，不能从读取失败推断超限。
  if (before.size()==1 && before["oversize"]==1) return true;
  const auto web=batch["localWeb"].toObject();
  const auto after=workspaceProof(web["root"].toString(),"delivery-"+batch["id"].toString());
  if (after.isEmpty() || before!=after) {
    *error=after.isEmpty() ? QStringLiteral("无法完整读取接管目录，请核对文件权限、大小和占用后重新签收。")
                           : QStringLiteral("接管时的原文件或目录已变化，请核对并恢复原内容后重新签收。");
    return false;
  }
  return true;
}

QString routes::takeoverEvidence(const QJsonObject &batch,const QString &path) {
  if (batch["localWeb"].toObject()["root"]!=path) return {};
  auto record=batch;
  QString error;
  if (!record.contains("originalFiles") && !freezeOriginalFiles(record,&error)) return "\n"+error;
  if (!record.contains("originalFiles")) return {};
  const auto before=record["originalFiles"].toObject();
  if (before.size()==1 && before["oversize"]==1)
    return QStringLiteral("\n接管时原文件超过本批核验容量，未建立自动摘要，原文件保护须人工核对。");
  const auto after=workspaceProof(path,"delivery-"+batch["id"].toString(),batch.contains("phases"));
  if (before.isEmpty() || after.isEmpty())
    return QStringLiteral("\n宿主无法完整核对接管基线，原文件保护待验。");
  return QStringLiteral("\n宿主接管核对，批次 %1。排除 .pini 与本批交付目录，按相对路径、目录及各文件 SHA-256 汇总。"
                        "启动前 %2 文件 %3 目录，摘要 %4。当前 %5 文件 %6 目录，摘要 %7。%8。仅证明两次快照，不证明期间无写入。")
      .arg(batch["id"].toString()).arg(before["files"].toInt()).arg(before["directories"].toInt())
      .arg(before["hash"].toString()).arg(after["files"].toInt()).arg(after["directories"].toInt())
      .arg(after["hash"].toString(),before==after?QStringLiteral("一致"):QStringLiteral("不同，禁止判定原文件未变"));
}

// 入口只给出预检提示，预览和提交仍逐次核对当前授权。
QString TeamRuntime::deliveryPreflight(const QString &project,const QString &requirement) {
  const auto saved=find(m_data,"requirements",requirement);
  const auto versions=saved["versions"].toArray();
  if (!writable() || saved["project"]!=project || versions.isEmpty() ||
      versions.last().toObject()["state"]!=0) return QStringLiteral("请先保存当前需求草稿。");
  if (versions.size()>=64) return QStringLiteral("需求已达64版，请另建需求。");
  const auto criteria=versions.last().toObject()["acceptance"].toString().trimmed();
  if (criteria.isEmpty() || criteria.size()>1200) return QStringLiteral("请将验收标准整理为1至1200字。");
  for (const auto &entry:m_data["graphRuns"].toArray()) {
    const auto run=entry.toObject(), graph=run["graph"].toObject();
    if (run["project"]==project && graph["requirementId"]==requirement &&
        (run["state"]==1 || run["state"]==2 || run["state"]==7 || graph["requirementVersion"]==versions.size()))
      return QStringLiteral("请先核对原批次，不能重复启动。");
  }
  const auto *projects=m_host.chat.projects();
  const auto *p=projects->catalog.find(project);
  if (!p || p->kind()!=ProjectKind::Normal) return QStringLiteral("请使用本地普通项目。");
  int count=0;
  for (const auto &w:p->workspaces) if (projects->available(project,w.id)) ++count;
  if (count!=1) return QStringLiteral("请在项目中核对唯一可用的本地工作区。");
  const auto prior=loadSetup(project);
  if (prior["state"]==int(SetupState::Pending)) return QStringLiteral("初始化正在核对，请等待原批次恢复。");
  const auto directory=QJsonObject::fromVariantMap(m_directory.data());
  if (stoppedAfterInstall(prior,directory) && prior["recipe"].toObject()["requirement"]==requirement)
    return QStringLiteral("请回到原编排卡片核对断点，避免重复建队。");
  for (const auto &v:directory["bindings"].toArray())
    if (v.toObject()["projectId"]==project) return QStringLiteral("请核对原团队授权，不能重复建队。");
  for (const auto &v:directory["endpoints"].toArray())
    if (v.toObject()["state"]!=1) return QStringLiteral("本机执行端已停用，请先核对。");
  if (workflowGraph(project).value("revision",-1).toInt()!=0)
    return QStringLiteral("已有流程，请先核对原绑定。");
  return {};
}

// 来源必须在新项目建队时单独选择过。只匹配目标原文也出现的业务主题，不按员工同名或文件名猜测。
QJsonObject TeamRuntime::exchangeOption(const QString &project,const QString &runId,
                                         const QString &goal,QString *summary) {
  const auto runs=m_data["graphRuns"].toArray();
  const auto directory=QJsonObject::fromVariantMap(m_directory.data());
  QString issue;
  const auto catalog=skills::load(&issue);
  if (!issue.isEmpty()) return {};
  QJsonObject selected;
  int best=-1;
  for (qsizetype i=runs.size()-1;i>=0;--i) {
    const auto source=runs.at(i).toObject();
    if (!source.contains("phases") || source["project"]==project ||
        (source["state"]!=1 && source["state"]!=4)) continue;
    const auto saved=loadSetup(source["project"].toString());
    const auto old=saved["recipe"].toObject();
    if (saved["adaptiveRun"]!=source["id"] || saved["state"]!=int(SetupState::Started) ||
        old["exchange"].toObject()["mode"]!=1 || saved["team"]!=source["team"] ||
        !setupMatches(saved,directory,catalog)) continue;
    const auto requests=saved["requests"].toArray();
    if (requests.isEmpty() || requests.size()!=deliveryRoles(old).size()) continue;
    QHash<QString,QVariantMap> views;
    delivery::origins(m_data,source["project"].toString(),&views,source);
    const auto review=views.value(source["id"].toString()).value("deliveryTask").toString();
    // 同时匹配两份实际需求和复验原文，不以同属一个领域代替证据。
    QString topic;
    const auto checked=delivery::receipt(find(m_data,"tasks",review))["checked"].toArray();
    for (const auto &t:QStringList{"冲突检查","排程冲突","冲突检测","冲突拦截","时段冲突","时间冲突",
                                  "资源冲突","冲突提示","操作历史","操作记录","重复提交","重开恢复","重新打开",
                                  "断点续办","本地保存","刷新恢复","跨班排程","离线报表","资源调度"}) {
      if (!goal.contains(t) || !source["goal"].toString().contains(t)) continue;
      for (const auto &v:checked)
        if (v.toString().left(600).contains(t) && !v.toString().contains("://") &&
            !v.toString().contains("delivery-")) { topic=t; break; }
      if (!topic.isEmpty()) break;
    }
    if (topic.isEmpty()) continue;
    const auto developer=requests.first().toObject()["assignment"].toString();
    const auto target=QUuid::createUuidV5(QUuid(runId),developer.toUtf8()).toString(QUuid::WithoutBraces);
    if (developer.isEmpty() || review.isEmpty() || !find(m_data,"bindings",target).isEmpty()) continue;
    QJsonObject link{{"source",source["id"]},{"review",review},{"topic",topic},{"target",target}};
    const auto candidate=experienceCandidate(link,{},true);
    if (candidate["state"]!=1 || candidate["node"]!="delivery-5" ||
        find(m_data,"bindings",source["bindings"].toObject()["delivery-5"].toString())["assignment"]!=developer) continue;
    const int score=delivery::relevance(goal,candidate);
    if (score<=best) continue;
    QJsonArray assignments;
    for (const auto &r:requests) assignments.append(r.toObject()["assignment"]);
    link["digest"]=candidate["digest"];
    selected={{"mode",2},{"team",source["team"]},{"teamName",old["team"]},{"skillSource",old["source"]},
              {"staff",old["staff"]},{"assignments",assignments},{"link",link},{"scope",saved["scope"]}};
    *summary=QStringLiteral("来源 %1 · %2 · %3\n%4")
       .arg(saved["goal"].toString(),source["id"].toString().left(8),topic,candidate["text"].toString());
    best=score;
  }
  // 只核对最终候选的经理，避免遍历历史时重复读取档案。停用经理不妨碍普通团队复用。
  if (!selected.isEmpty()) {
    const auto ids=selected["assignments"].toArray();
    const auto held=find(directory,"assignments",ids.at(manager::planner(ids.size())).toString());
    const auto profile=managerProfile(selected["team"].toString(),held["memberId"].toString(),{});
    selected["managerRevision"]=profile.value("revision",-1).toInt();
    selected["managerMode"]=profile.value("mode").toInt();
    selected["managerState"]=profile.value("state").toInt();
  }
  return selected;
}

QJsonObject TeamRuntime::draftDeliveryPlan(const QString &session,const QString &message,
    const QString &source,const QVariantMap &identity,int revision,QJsonObject recipe,QString *error,bool exchange) {
  auto reject=[&](const QString &why){ *error=why; return QJsonObject{}; };
  m_directory.reload();
  reload();
  LocalAssignmentContext ctx;
  const bool initial=revision==0 && recipe.contains("draft");
  if ((identity["kind"]!=3 && !(initial && identity["kind"]==4)) || !configuration::planner(identity) || !writable() ||
      !m_error.isEmpty() || !m_directory.error().isEmpty() ||
      !configuration::validSetup(identity,QJsonObject::fromVariantMap(m_directory.data()),
          m_host.chat.agent()->networkSessionIdentity(session),
          m_host.chat.agent()->teamSessionSettings(session),&ctx))
    return reject(QStringLiteral("仅原项目本机只读规划会话可提出自主交付。"));
  // 首轮编号只取自原会话和消息。重复确认只能找到同一条草稿，不能指定已有需求。
  const auto project=ctx.projectId;
  const auto requirement=initial ? QUuid::createUuidV5(QUuid("{880419b3-3e08-4529-bf79-4c54761001f9}"),
      (session+":"+message).toUtf8()).toString(QUuid::WithoutBraces) : identity["owner"].toString();
  const auto saved=find(m_data,"requirements",requirement);
  const auto versions=saved["versions"].toArray();
  QJsonObject draft;
  if (initial) {
    if (identity["kind"]==3 && (identity["owner"]!=requirement || identity["originOwner"]!=project))
      return reject(QStringLiteral("会话已关联另一项需求。"));
    draft=recipe.take("draft").toObject();
    if (draft.size()!=3 || !draft.contains("name") || !draft.contains("description") || !draft.contains("acceptance"))
      return reject(QStringLiteral("请补齐需求名称、说明和验收标准。"));
    revision=1;
    draft["revision"]=revision;
    draft["state"]=int(orchestration::RequirementState::Draft);
    if (saved.isEmpty()) {
      if (identity["kind"]!=4 || m_data["requirements"].toArray().size()>=256)
        return reject(QStringLiteral("请核对需求归属或可用容量。"));
      auto candidate=draft;
      candidate["createdAt"]=now();
      const QJsonObject record{{"id",requirement},{"project",project},{"versions",QJsonArray{candidate}}};
      if (!orchestration::validRequirements({{"version",3},{"requirements",QJsonArray{record}}}))
        return reject(QStringLiteral("需求草稿内容或长度无效，请重新编排。"));
    } else {
      auto original=versions.first().toObject();
      original.remove("createdAt");
      if (saved["project"]!=project || draft!=original)
        return reject(QStringLiteral("原始需求已变化，未复用旧方案。"));
    }
  } else {
    if (saved["project"]!=project || revision<1 || revision>versions.size())
      return reject(QStringLiteral("无法核对原需求版本。"));
    draft=versions.at(revision-1).toObject();
  }
  // 推荐仅参与首轮确认预览。忽略无效建议，避免阻断其余合法编排。
  const auto advice=initial ? recipe.take("managerAdvice").toArray() : QJsonArray{};
  // 仅首轮提案可附加风险序号，不改变原阶段对象和依赖编号。
  // 已保存需求没有首轮风险字段，须区别于模型显式传入的非法 null。
  const auto risks=initial ? recipe.take("highRiskPhases") : QJsonValue(QJsonValue::Undefined);
  auto team=recipe["team"].toString().trimmed();
  const auto flow=recipe["flow"].toString().trimmed();
  const auto steps=recipe["steps"].toArray();
  const auto phases=recipe.value("phases").toArray();
  if (recipe.contains("phases") && !adaptive::validPhases(recipe["phases"],true))
    return reject(QStringLiteral("专项阶段最多四项，须指定策划或设计、验收编号、成果及已声明的前置序号。"));
  if (recipe.size()!=(recipe.contains("phases")?5:4) || steps.size()!=6 ||
      team.isEmpty() || team.size()>32 || flow.isEmpty() || flow.size()>32)
    return reject(QStringLiteral("请让 AI 补齐团队、流程、四至六个岗位和六项交接任务。"));
  // 禁止通过换行伪造协议标记或改变宿主验收段落。
  const auto safe=[](const QString &v) {
    return !v.trimmed().isEmpty() && !v.contains(QRegularExpression("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]")) &&
           !v.contains("PINI_") && !v.contains("验收标准：");
  };
  for (const auto &v:steps)
    if (!safe(v.toString()) || v.toString().size()>160)
      return reject(QStringLiteral("阶段交接任务须为不超过160字的单行说明。"));
  if (!risks.isUndefined()) {
    QSet<int> seen;
    if (!risks.isArray()) return reject(QStringLiteral("高风险专项须按原计划填写序号数组。"));
    for (const auto &v:risks.toArray()) {
      const auto number=v.toInt();
      if (number<1 || number>phases.size() || seen.contains(number))
        return reject(QStringLiteral("高风险专项编号重复或超出本次计划。"));
      seen.insert(number);
    }
    if (!seen.isEmpty()) recipe["highRiskPhases"]=risks;
  }
  if (advice.size()==2 && (advice.at(0)==2 || advice.at(0)==3) &&
      (advice.at(1)==6 || advice.at(1)==7)) recipe["managerAdvice"]=advice;
  recipe["source"]=source;
  recipe["requirement"]=requirement;
  recipe["revision"]=revision;
  if (initial) recipe["initial"]=1;
  recipe["draft"]=digest(draft);
  recipe["criteria"]=draft["acceptance"];
  const auto key=routes::runKey(project,requirement,revision+1);
  const auto prior=loadSetup(project);
  const auto previousRecipe=prior["recipe"].toObject();
  if (initial && draft["acceptance"].toString().contains("CSV",Qt::CaseInsensitive) &&
      (previousRecipe!=recipe || prior.contains("csvRun"))) recipe["csvCapture"]=1;
  auto raw=previousRecipe;
  raw.remove("exchange");
  const bool same=raw==recipe && !previousRecipe["exchange"].toObject().isEmpty();
  QString summary;
  if (same) {
    recipe=previousRecipe;
  } else if (exchange) {
    if (!initial || !prior.isEmpty() || m_host.chat.currentProjectId()!=project ||
        m_host.chat.currentSessionId()!=session) return {};
    const auto goal=draft["name"].toString()+"\n"+draft["description"].toString()+"\n"+draft["acceptance"].toString();
    const auto selected=exchangeOption(project,key,goal,&summary);
    recipe["exchange"]=selected.isEmpty()?QJsonObject{{"mode",1}}:selected;
  }
  const auto choice=recipe.value("exchange").toObject();
  const bool reuse=choice["mode"]==2;
  if (reuse) {
    // 始终校验原始 AI 岗位，避免经复用流程绕过当前项目的指令限制。
    auto original=recipe;
    original.remove("exchange");
    const auto roles=deliveryRoles(original);
    if (roles.isEmpty()) return {};
    for (const auto &role:roles)
      if (!safe(role.instructions) || !safe(role.name) || !safe(role.person)) return {};
    team=choice["teamName"].toString();
  }
  const auto roles=deliveryRoles(recipe);
  if (roles.isEmpty() || !safe(team) || !safe(flow))
    return reject(QStringLiteral("请核对团队和流程名称，确保岗位和人员独立。"));
  QJsonArray rows;
  auto row=[&](const QString &key,const QString &value){
    rows.append(QJsonObject{{"field",key},{"before","—"},{"after",value}});
  };
  if (initial) {
    row("需求名称",draft["name"].toString());
    row("需求说明",draft["description"].toString());
    row("验收标准",draft["acceptance"].toString());
  }
  row("项目团队",team+" · Astra");
  row("交付流程",flow);
  for (const auto &role:roles) {
    if (!safe(role.person) || !safe(role.name) || !safe(role.instructions))
      return reject(QStringLiteral("岗位、姓名和技能必须是单行文本。"));
    row(role.name+" · "+role.person,role.instructions);
  }
  const QList<int> owners=roles.size()==4 ? QList<int>{1,2,1,2,0,3} : QList<int>{3,2,1,roles.size()==6 ? 5 : 2,0,4};
  for (int i=0;i<6;++i) {
    const auto skill=stageSkill(recipe,i+1);
    row(deliveryPlan::name(deliveryPlan::Stage(i+1))+" · "+roles[owners[i]].person,
        steps[i].toString()+(skill.isEmpty()?QString{}:"\n"+skill));
  }
  // 展示并冻结每一项依赖。独立阶段允许并行，下游须等专项复审完成。
  QStringList codes;
  for (const auto &line:draft["acceptance"].toString().split('\n')) codes<<delivery::gapId(line);
  for (int i=0;i<phases.size();++i) {
    const auto phase=phases.at(i).toObject();
    if (codes.count(phase["code"].toString())!=1)
      return reject(QStringLiteral("专项阶段 %1 未对应唯一的验收编号。").arg(i+1));
    QStringList dependencies;
    for (const auto &v:phase["needs"].toArray()) dependencies<<QString::number(v.toInt());
    const auto job=owners[phase["role"].toInt()-1];
    row((risks.toArray().contains(i+1)?QStringLiteral("【高风险】"):QString{})+QStringLiteral("开发前专项 %1 · %2 · %3").arg(i+1).arg(roles[job].person,phase["code"].toString()),
        (dependencies.isEmpty()?QStringLiteral("设计复审后"):QStringLiteral("等待专项 %1 复审后").arg(dependencies.join("、")))+" · "+phase["expected"].toString());
  }
  QJsonObject plan{{"kind",int(dialogue::Proposal::Delivery)},{"session",session},{"message",message},
                   {"source",source},{"scope",draft["name"]},{"revision",revision},{"rows",rows},
                   {"name",flow},{"state",0}};
  if (prior["recipe"].toObject()==recipe && !find(m_data,"graphRuns",key).isEmpty()) {
    plan["state"]=1;
    plan["result"]="已启动 · "+key.left(8);
    return plan;
  }
  const bool recovering=stoppedAfterInstall(prior,QJsonObject::fromVariantMap(m_directory.data())) &&
                        prior["recipe"].toObject()==recipe;
  const bool confirmed=recovering && prior.contains("confirmed") && versions.size()==revision+1;
  if (initial) {
    plan["initial"]=1;
    plan["project"]=project;
    plan["target"]=requirement;
    plan["draft"]=draft;
    plan["session"]=session;
  }
  if (!recovering && !saved.isEmpty()) {
    const auto issue=deliveryPreflight(project,requirement);
    if (!issue.isEmpty()) return reject(issue);
  }
  if (initial && saved.isEmpty() && prior["state"]==int(SetupState::Pending))
    return reject(QStringLiteral("请先核对原初始化断点。"));
  if ((!confirmed && !saved.isEmpty() && versions.size()!=revision) || revision>=64 || draft["state"]!=0 || !m_host.chat.currentProposalTurn(session,message))
    return reject(QStringLiteral("草稿或会话已更新，请按最新需求重新编排。"));
  if (recipe["criteria"].toString().size()>1200 || recipe["criteria"].toString().isEmpty())
    return reject(QStringLiteral("验收标准需为1至1200字，请先核对原草稿。"));
  const auto goal=draft["name"].toString();
  const auto preview=prepareDelivery(project,goal,recipe);
  if (preview.contains("error")) return reject(preview["error"].toString());
  QVariantMap positions;
  const auto graph=webGraph(recipe["criteria"].toString(),{},positions,recipe);
  if (graph.isEmpty()) return reject(QStringLiteral("无法生成完整交付流程。"));
  const auto capacity=orchestration::graphCapacityIssue(m_data,graph,true);
  if (!capacity.isEmpty()) return reject(capacity);
  // 大型模块逐项形成技术方案、业务与交互规格和两份独立复审。
  const bool modular=phases.size()>4;
  if (modular) row("经理统筹", "需确认项目经理。每模块由开发规划，策划和设计分别交付并独立复审，最终统一实现与验收。");
  const int floor=modular?7+5*phases.size():8+2*phases.size();
  const auto room=orchestration::ActiveTaskLimit-orchestration::activeRecordCount(m_data,"tasks","workflow");
  if (room<floor) return reject(QStringLiteral("活动名额剩余 %1，当前方案至少需要 %2 项，未新增授权。").arg(room).arg(floor));
  if (!phases.isEmpty()) {
    row("任务预算",QStringLiteral("至少 %1 项，专项全部两轮返工时预计 %2 项，每阶段 %3 项，确认新经理策略后可自动续接第二阶段")
        .arg(floor).arg(floor+(modular?8:4)*phases.size()).arg(orchestration::GraphTaskLimit));
    // 预估仅用于揭示风险，不代表获得额外阶段或整改额度。
    if (modular && floor+8*phases.size()>2*orchestration::GraphTaskLimit)
      row("容量风险",QStringLiteral("两阶段合计最多 %1 项。全部模块反复整改将超额，达到上限前可能暂停。")
          .arg(2*orchestration::GraphTaskLimit));
    plan["rows"]=rows;
  }
  const QFileInfo target(QDir(preview["path"].toString()).filePath("delivery-"+key));
  if (target.exists() || target.isSymLink()) return reject(QStringLiteral("交付目录已存在，请核对原批次。"));
  if (!confirmed) webOption(draft,"delivery-"+key,preview["workspace"].toString(),graph,requirement,*error);
  if (!error->isEmpty()) return {};
  plan["before"]=preview["stamp"].toString();
  plan["prepared"]=QJsonObject{{"project",project},{"goal",goal},{"recipe",recipe},
                               {"stamp",plan["before"]},{"token",preview["token"].toString()}};
  plan["permissions"]=QStringLiteral("建立 %1 并绑定 %2。%3 可写工作区，含 Git 暂存、提交、合并、推送能力，本批禁止 Git 操作及发布。其他成员只读。"
      "保留原需求，另存确认版并启动。允许宿主保存交接副本和离线浏览器证据，最终由你签收。\n%4/delivery-%5")
      .arg(team,flow,roles.first().person,preview["path"].toString(),key);
  if (exchange && !same) {
    plan["exchangeMode"]=choice["mode"];
    plan["exchangeLabel"]=reuse ? "复用团队与已验证经验" : "允许本批成为经验来源";
    plan["exchangeDetail"]=reuse ? summary : QStringLiteral("只允许开发岗提供经本批独立验收的摘要。其他项目须逐次预览并确认，不开放通用知识读取。");
    if (reuse) {
      auto text=plan["permissions"].toString();
      text.replace(0,2,QStringLiteral("复用"));
      plan["permissions"]=QStringLiteral("为本项目新建独立授权和会话。仅同一开发任职在相同节点可读取所示摘要，确认后两小时内有效。不得将其作为本次验收证据。\n")+text;
    } else plan["permissions"]=plan["exchangeDetail"].toString()+"\n"+plan["permissions"].toString();
  }
  if (initial) plan["permissions"]=QStringLiteral("在原会话保存上述新需求和确认版。\n")+plan["permissions"].toString();
  if (recovering) {
    plan["recovering"]=1;
    plan["permissions"]=QStringLiteral("沿用 %1 和 %2，核对原断点后继续。%3 可写工作区，含 Git 暂存、提交、合并、推送能力，本批禁止 Git 操作及发布。其他成员只读。"
        "允许宿主保存交接副本和离线浏览器证据，最终由你签收。\n%4/delivery-%5")
        .arg(team,flow,roles.first().person,preview["path"].toString(),key);
  }
  if (recipe["csvCapture"]==1)
    plan["permissions"]=QStringLiteral("允许独立验收在隔离目录保存合成数据 CSV，每组一份、最多 256 KiB，仅核对字节和内容。\n")+plan["permissions"].toString();
  if (preview["takeover"].toInt()==1) {
    plan["takeover"]=1;
    if (preview["oversize"].toInt()!=1)
      plan["permissions"]=QStringLiteral("宿主分块核对原文件（上限 512 MiB），签收时重新读取全文。\n")+plan["permissions"].toString();
    if (preview["oversize"].toInt()==1)
      plan["permissions"]=QStringLiteral("原文件超过 512 MiB，宿主无法自动证明原文件未变。如需完整核验，请先选择更小的独立工作区。\n")+plan["permissions"].toString();
    plan["permissions"]=QStringLiteral("接管已有目录 %1。所有成员可读取整个工作区，开发可写整个工作区。仅向新目录交付，禁止改动原文件。\n").arg(preview["path"].toString())+plan["permissions"].toString();
  }
  return plan;
}

QVariantMap TeamRuntime::previewAutonomousProject(const QString &project,
                                                  const QString &input) {
  return prepareDelivery(project, input, {});
}

QVariantMap TeamRuntime::prepareDelivery(const QString &project, const QString &input,
                                         const QJsonObject &recipe) {
  const auto roles = deliveryRoles(recipe);
  if (roles.isEmpty()) return failed(QStringLiteral("请提供独立员工和有效的岗位技能。"));
  const auto goal = input.trimmed();
  if (!writable() || m_host.chat.previewMode() || goal.isEmpty() ||
      goal.size() > 1200 || goal.contains(QChar::Null))
    return failed(
        QStringLiteral("请在可写窗口提供 1 至 1200 字的本地网页需求。"));
  reload();
  if (!m_error.isEmpty())
    return failed(m_error);
  m_directory.reload();
  if (!m_directory.error().isEmpty())
    return failed(m_directory.error());
  QString error;
  const auto library = routes::load(&error);
  if (!error.isEmpty())
    return failed(error);
  const auto catalog = skills::load(&error);
  if (!error.isEmpty())
    return failed(error);
  const auto d = QJsonObject::fromVariantMap(m_directory.data());
  const auto config = routes::config(library, project);
  auto criteria = recipe.isEmpty() ? acceptance(goal) : recipe["criteria"].toString();
  QStringList access;
  auto route = matchingRoute(library, criteria, recipe);
  auto *projects = m_host.chat.projects();
  QString workspace, path;
  const bool create = project == ProjectCatalog::inboxId();
  if (!create) {
    const auto *p = projects->catalog.find(project);
    if (!p || p->kind() != ProjectKind::Normal)
      return failed(QStringLiteral("请选择本地普通项目。"));
    for (const auto &w : p->workspaces) {
      if (!projects->available(project, w.id))
        continue;
      if (!workspace.isEmpty())
        return failed(
            QStringLiteral("存在多个可用工作区，请从项目流程入口明确选择。"));
      workspace = w.id;
      path = w.path;
    }
    if (workspace.isEmpty())
      return failed(QStringLiteral("项目缺少可用的本地工作区。"));
  }
  const bool bound = !config["team"].toString().isEmpty() ||
                     !config["routes"].toArray().isEmpty();
  QJsonObject snapshot{
      {"project", project},         {"goal", goal},
      {"workspace", workspace},     {"path", path},
      {"config", config}};
  // 预览只锁定实际使用的项目、团队、候选岗位技能与本机端点。容量与授权在确认时重新计算。
  const auto scopeTeam=recipe.value("exchange").toObject()["team"].toString(config["team"].toString());
  if (recipe.isEmpty()) {
    // 手动入口沿用完整配置复核，缩小预检范围只适用于新版编排。
    snapshot["directory"]=digest(d);
    snapshot["catalog"]=digest(catalog);
    snapshot["library"]=digest(library);
  } else {
    snapshot["scope"]=setupScope(d,catalog,project,scopeTeam);
  }
  if (!bound) {
    QJsonObject refs;
    for (const auto &role:roles) refs[role.skill]=catalog["items"].toObject().value(role.skill);
    snapshot["plannedSkills"]=refs;
    snapshot["endpoint"]=d["endpoints"].toArray().isEmpty()?QJsonObject{}:d["endpoints"].toArray().first().toObject();
  }
  if (!recipe.isEmpty()) snapshot["recipe"]=recipe;
  const auto prior = loadSetup(project);
  bool existing=false;
  // 收到明确失败时要求在原项目重看方案，绝不把上次失败当作新的授权。
  const bool resume =
      prior["state"] == int(SetupState::Blocked) && prior["goal"] == goal &&
      prior["recipe"].toObject()==recipe &&
      prior["workspace"] == workspace && prior["path"] == path &&
      setupMatches(prior, d, catalog) &&
      !prior["team"].toString().isEmpty();
  if (!recipe.isEmpty() && stoppedAfterInstall(prior,d) &&
      prior["recipe"].toObject()==recipe && !resume)
    return failed(QStringLiteral("原断点的目录、授权或技能已变更，请先核对，不重复建队。"));
  if (!recipe.isEmpty() && (create || (bound && (!resume || config["team"]!=prior["team"]))))
    return failed(QStringLiteral("项目已有其他绑定，请核对当前配置。"));
  qint64 originalBytes=0;
  if (!recipe.isEmpty() && !inspectWorkspace(*projects->catalog.find(project),
          *projects->catalog.workspace(project,workspace),existing,&originalBytes))
    return failed(QStringLiteral("工作区存在链接、不可读文件或超过两万项，请选择独立目录。"));
  if (!recipe.isEmpty() && !resume && route.isEmpty() && !canPublishGraph())
    return failed(QStringLiteral("本机流程目录不可写，请核对目录权限后重新预览。"));
  if (existing) {
    snapshot["takeover"]=1;
    if (originalBytes>proofLimit) snapshot["oversize"]=1;
  }
  if (resume) {
    if (existing!=(prior["takeover"]==1)) return failed(QStringLiteral("原工作区内容范围已变化。"));
    snapshot["resume"] = digest(prior);
  } else if (bound) {
    const auto resolved =
        resolveRoute(project, config, routes::Default, &error);
    const auto graph = resolved["graph"].toObject();
    if (!error.isEmpty())
      return failed(error);
    if (routes::browserWorkspace(graph) != workspace ||
        !deliveryPlan::validate(graph).isEmpty())
      return failed(
          QStringLiteral("原绑定不适用本地网页交付，请核对流程和工作区。"));
    route = routes::selectedRoute(config, routes::Default);
    snapshot["graph"] = graph;
    // 展示实际执行会话和替补的最终权限，不能从职位或模板名推测可写性。
    bool invalid = false;
    criteria = routes::webStandards(graph, invalid);
    if (invalid)
      return failed(QStringLiteral("验收条款重复或过长，请核对原流程。"));
    if (criteria.isEmpty())
      criteria = routes::webFallback();
    const auto bindings = graph["routeBindings"].toObject();
    for (const auto &value : graph["nodes"].toArray()) {
      const auto node = value.toObject();
      if (node["kind"] != 1)
        continue;
      const auto slot = bindings[node["id"].toString()].toObject();
      auto staff = slot["standbys"].toObject();
      const auto lead = node["employee"].toString();
      staff[lead] = slot;
      for (auto it = staff.begin(); it != staff.end(); ++it) {
        const auto b =
            find(m_data, "bindings", it.value().toObject()["id"].toString());
        LocalAssignmentContext ctx;
        if (!validateBinding(b, &ctx, &error) ||
            ctx.execution.memberId != it.key() || ctx.workspaceId != workspace)
          return failed(QStringLiteral("原会话授权已变化，请刷新。") + error);
        const auto settings =
            m_host.chat.agent()->teamSessionSettings(b["session"].toString());
        const auto write = settings.value("write").toInt();
        const bool native = settings["adapter"] != "openai" &&
                            settings["adapter"] != "model_gateway";
        const auto scope =
            write ? (native
                         ? QStringLiteral("可写，含 Git 暂存、提交、合并、推送")
                         : QStringLiteral("可写文件"))
                  : QStringLiteral("只读");
        const auto line =
            QStringLiteral("%1%2 · %3 · %4")
                .arg(it.key() == lead ? QString{} : QStringLiteral("替补 "),
                     find(d, "members", it.key())["name"].toString(),
                     node["role"].toString(), scope);
        if (!access.contains(line))
          access << line;
      }
    }
    snapshot["access"] = access.join("\n");
  } else if (!resume) {
    // 不借接管入口重建已撤销或不完整的授权。已有内容必须另行确认。
    for (const auto &v : d["bindings"].toArray())
      if (v.toObject()["projectId"] == project)
        return failed(QStringLiteral(
            "已有项目授权，请在团队管理核对原绑定，未新增权限。"));
    if (!create && (workflowGraph(project).value("revision", -1).toInt() != 0 ||
                    (recipe.isEmpty() && !blank(*projects->catalog.find(project),
                           *projects->catalog.workspace(project, workspace)))))
      return failed(QStringLiteral("该目录或流程已有内容，请先核对项目绑定。"));
    for (const auto &v : d["endpoints"].toArray())
      if (v.toObject()["state"] != 1)
        return failed(QStringLiteral("本机执行端已停用，请先核对。"));
    // 按实际新增量核对技能中心容量，避免六岗方案确认后才发现无法安装。
    const auto items=catalog["items"].toObject();
    auto total=items.size();
    for (const auto &role : roles) {
      if (!items.contains(role.skill)) ++total;
      const auto item = items[role.skill].toObject();
      if (!item.isEmpty() && item["text"] != role.instructions)
        return failed(QStringLiteral("已有不同版本的技能 %1，未覆盖原配置。")
                          .arg(role.skill));
    }
    if (total>96) return failed(QStringLiteral("技能中心容量不足，本方案超出 %1 项，请核对现有技能。").arg(total-96));
  }
  snapshot["route"] = route;
  if (!route.isEmpty()) snapshot["template"]=routes::version(library,route["id"].toString(),route["version"].toInt());
  QStringList skillNames;
  for (const auto &role : roles)
    skillNames << role.skill;
  // 预览和确认必须指向同一目标绑定，防止更换项目或员工后继续使用旧摘要。
  const auto token = recipe.value("exchange").toObject()["mode"]==2 ?
      routes::runKey(project,recipe["requirement"].toString(),recipe["revision"].toInt()+1) : uuid();
  if (recipe.isEmpty()) m_autonomousPreview = {{"token", token},
                         {"stamp", digest(snapshot)},
                         {"project", project},
                         {"goal", goal}};
  return QVariantMap{
      {"token", token},
      {"stamp", digest(snapshot)},
      {"workspace", workspace},
      {"path", path},
      {"route", route.toVariantMap()},
      {"bound", bound},
      {"resume", resume},
      {"takeover", existing ? 1 : 0},{"oversize", originalBytes>proofLimit ? 1 : 0},
      {"create", create},
      {"resumeStamp", digest(prior)},
      {"skills", skillNames},
      {"criteria", criteria},
      {"access", access.join("\n")},
      {"team", find(d, "teams", config["team"].toString())["name"].toString()},
      {"flow",
       find(library, "templates", route["id"].toString())["name"].toString()}};
}

QVariantMap TeamRuntime::confirmAutonomousProject(const QString &token) {
  // 卡片只提交一次性随机令牌，目录、角色和权限从宿主重新计算，不采纳模型或 UI
  // 提供的授权字段。
  if (m_autonomousStarting || token.isEmpty() ||
      m_autonomousPreview["token"] != token)
    return failed(QStringLiteral("方案已过期，请核对项目和运行记录。"));
  const auto preview = m_autonomousPreview;
  m_autonomousPreview = {};
  return startPreparedDelivery(preview);
}

QVariantMap TeamRuntime::startPreparedDelivery(const QJsonObject &preview) {
  if (m_autonomousStarting) return failed(QStringLiteral("正在启动，请勿重复确认。"));
  const auto recipe = preview["recipe"].toObject();
  const auto roles = deliveryRoles(recipe);
  const auto token = preview["token"].toString();
  if (roles.isEmpty() || QUuid(token).isNull()) return failed(QStringLiteral("编排方案已失效。"));
  m_autonomousStarting = true;
  const auto reset = qScopeGuard([this] { m_autonomousStarting = false; });
  const auto goal = preview["goal"].toString();
  auto project = preview["project"].toString();
  const auto plan = prepareDelivery(project, goal, recipe);
  if (plan.contains("error"))
    return plan;
  if (plan["stamp"].toString() != preview["stamp"].toString())
    return failed(QStringLiteral("团队、流程或技能已变化，请重新预览。"));
  QString error;
  // 在首次写入团队与授权前核实经理选择，避免留下无法启动的半成品。
  if (!plan["resume"].toBool() && recipe["phases"].toArray().size()>4 && !preview.contains("manager"))
    return failed(QStringLiteral("分模块交付需要确认项目经理，请重新预览并勾选经理。"));
  if (plan["resume"].toBool()) {
    const auto prior = loadSetup(project);
    if (prior["state"] != int(SetupState::Blocked) || prior["goal"] != goal ||
        digest(prior) != plan["resumeStamp"].toString() ||
        !saveSetup(prior, SetupState::Pending))
      return failed(QStringLiteral("原断点变化，请重新预览。"));
    return finishAutonomousSetup(prior);
  }
  auto workspace = plan["workspace"].toString();
  auto *projects = m_host.chat.projects();
  if (plan["create"].toBool()) {
    const auto count = projects->catalog.projects.size();
    projects->createProject(goal.simplified().left(32));
    if (projects->catalog.projects.size() != count + 1)
      return failed(QStringLiteral("项目创建失败，请检查本地工作区。"));
    const auto &created = projects->catalog.projects.last();
    if (created.workspaces.size() != 1 ||
        !blank(created, created.workspaces.first()))
      return failed(QStringLiteral("未找到唯一空白工作区，未授予权限。"));
    project = created.id;
    workspace = created.workspaces.first().id;
  }
  auto route = QJsonObject::fromVariantMap(plan["route"].toMap());
  if (!plan["bound"].toBool()) {
    auto catalog = skills::load(&error);
    if (!error.isEmpty())
      return failed(error);
    auto items = catalog["items"].toObject();
    auto directory = QJsonObject::fromVariantMap(m_directory.data());
    auto append = [&](const QString &collection, QJsonObject row) {
      auto rows = directory[collection].toArray();
      rows.append(row);
      directory[collection] = rows;
    };
    const auto choice=recipe.value("exchange").toObject();
    const bool reuse=choice["mode"]==2;
    const auto team = reuse ? choice["team"].toString() : uuid(), binding = uuid();
    const auto assignments=choice["assignments"].toArray();
    auto developerAccess=writeAccess;
    if (choice["mode"]==1 || reuse) developerAccess.append("knowledge.experience");
    if (reuse) {
      const auto source=find(m_data,"graphRuns",choice["link"].toObject()["source"].toString());
      const auto saved=loadSetup(source["project"].toString());
      if (assignments.size()!=roles.size() || saved["team"]!=team || saved["scope"]!=choice["scope"] ||
          !setupMatches(saved,directory,catalog) || source["project"]==project ||
          saved["workspace"]==workspace || saved["path"]==plan.value("path").toString())
        return failed(QStringLiteral("原团队授权或项目目录已变化，未复用。"));
    }
    const QString suffix = project.left(8);
    const QJsonArray scope{workspace};
    if (!reuse) append("teams", {{"name", recipe.isEmpty() ? "网页交付组 · " + suffix : recipe["team"].toString()},
                     {"organizationId", "local"},
                     {"id", team}});
    append("bindings", {{"name", "本项目交付"},
                        {"id", binding},
                        {"projectId", project},
                        {"workspaces", scope},
                        {"teamId", team},
                        {"state", 1},
                        {"capabilities", developerAccess}});
    const auto endpoints = directory["endpoints"].toArray();
    auto endpoint = endpoints.isEmpty()
                        ? QString{}
                        : endpoints.first().toObject()["id"].toString();
    if (endpoint.isEmpty()) {
      endpoint = uuid();
      append("endpoints", {{"name", "本机"},
                           {"id", endpoint},
                           {"instanceId", "local"},
                           {"capacity", 3},
                           {"state", 1}});
    }
    QStringList members;
    QList<QVariantMap> requests;
    for (int i = 0; i < roles.size(); ++i) {
      const auto &role = roles[i];
      const auto ref = skills::reference(role.skill, role.instructions, &error);
      if (!error.isEmpty())
        return failed(error);
      if (items.contains(role.skill) &&
          items[role.skill].toObject()["text"] != role.instructions)
        return failed(QStringLiteral("岗位技能已改变。"));
      if (!items.contains(role.skill))
        items[role.skill] = QJsonObject{{"text", role.instructions},
                                        {"source", int(skills::Custom)}};
      const auto grant = uuid();
      QString grade, member, assignment;
      if (reuse) {
        // 同团队、同任职，独立项目授权和会话。绝不按姓名认领，也不覆盖历史模型或岗位技能。
        assignment=assignments.at(i).toString();
        const auto held=find(directory,"assignments",assignment);
        member=held["memberId"].toString();
        const auto employee=find(directory,"members",member);
        grade=employee["gradeId"].toString();
        if (held["state"]!=1 || employee["teamId"]!=team || employee["name"]!=role.person ||
            find(directory,"grades",grade)["state"]!=1 || members.contains(member))
          return failed(QStringLiteral("待复用团队任职已变更，请重新预览。"));
      } else {
        const auto position = uuid();
        grade=uuid();
        member=uuid();
        assignment=uuid();
        append("positions", {{"id", position},
                             {"name", role.name},
                             {"teamId", team},
                             {"skills", QJsonArray{ref}},
                             {"responsibility", role.instructions}});
        append("grades", {{"id", grade},
                          {"name", role.name + "专员"},
                          {"positionId", position},
                          {"skills", QJsonArray{}},
                          {"adapter", "codex"},
                          {"model", configuration::model()},
                          {"state", 1}});
        append("members", {{"id", member},
                           {"name", role.person},
                           {"positionId", position},
                           {"gradeId", grade},
                           {"teamId", team}});
        append("assignments", {{"id", assignment},
                               {"name", "本机" + role.name},
                               {"memberId", member},
                               {"endpointId", endpoint},
                               {"state", 1}});
      }
      members << member;
      append("grants", {{"id", grant},
                        {"name", role.name + "授权"},
                        {"bindingId", binding},
                        {"gradeId", grade},
                        {"workspaces", scope},
                        {"capabilities", i == 0 ? developerAccess : readAccess},
                        {"state", 1}});
      requests.append(QVariantMap{{"assignment", assignment},
                                  {"grant", grant},
                                  {"workspace", workspace},
                                  {"profile", "system"}});
    }
    QVariantMap positions;
    const auto graph = webGraph(plan.value("criteria").toString(), members, positions, recipe);
    const auto issues = validateWorkflowGraph(graph.toVariantMap());
    if (!issues.isEmpty())
      return failed(issues.join("\n"));
    // 在写入技能和团队前核对原文件。读取失败不落空基线，也不生成可自动续接的授权。
    QJsonObject originalFiles;
    if (plan["takeover"].toInt()==1) {
      originalFiles=plan["oversize"].toInt()==1 ? QJsonObject{{"oversize",1}}
                                                : workspaceProof(plan["path"].toString(),{});
      if (originalFiles.isEmpty()) {
        qWarning() << "接管原文件读取失败，未授权，项目" << project;
        return failed(QStringLiteral("无法完整读取原文件，未授权。请检查权限或等待文件写入完成，再重新预览。"));
      }
    }
    if (items != catalog["items"].toObject()) {
      catalog["items"] = items;
      if (!skills::save(catalog, &error))
        return failed(error);
    }
    // 在整组授权落盘前保存依赖快照，重启时重新校验权限和技能。
    const auto installed = skills::load(&error);
    if (!error.isEmpty() || installed["items"] != items)
      return failed(QStringLiteral("岗位技能已改变。"));
    QJsonArray records;
    for (const auto &request : requests)
      records.append(QJsonObject::fromVariantMap(request));
    const auto *target = projects->catalog.workspace(project, workspace);
    if (!target)
      return failed(QStringLiteral("项目工作区不可用。"));
    QJsonObject pending{{"project", project},
                              {"workspace", workspace},
                              {"path", target->path},
                              {"team", team},
                              {"token", token},
                              {"goal", goal},
                              {"route", route},
                              {"requests", records},
                              {"recipe", recipe},
                              {"takeover",plan.value("takeover").toInt()},
                              {"beforeInstall",directory["revision"]},
                              {"scopeVersion", 2},
                              {"scope", digest(setupScope(directory, installed, project, team))},
                              {"graph", digest(graph)}};
    // 只给本轮明确确认的新批冻结策略，旧断点和手动发布流程保持原契约。
    if (!recipe.isEmpty())
      pending["adaptiveRun"]=routes::runKey(project,recipe["requirement"].toString(),recipe["revision"].toInt()+1);
    if (reuse) {
      auto link=choice["link"].toObject();
      link["id"]=uuid();
      link["state"]=1;
      link["expiresAt"]=QDateTime::currentDateTimeUtc().addSecs(2*3600).toString(Qt::ISODateWithMs);
      pending["approvedLink"]=link;
    }
    if (recipe["initial"]==1 && recipe["csvCapture"]==1)
      pending["csvRun"]=routes::runKey(project,recipe["requirement"].toString(),recipe["revision"].toInt()+1);
    // 基线随首次授权固化，中断续接不能以修改后的文件覆盖它。
    if (pending["takeover"]==1) {
      pending["proofRun"]=routes::runKey(project,recipe["requirement"].toString(),recipe["revision"].toInt()+1);
      pending["originalFiles"]=originalFiles;
    }
    if (preview.contains("manager")) {
      const auto candidate=preview["manager"].toObject();
      const int index=manager::planner(roles.size());
      if (recipe["initial"]!=1 || candidate["project"]!=project ||
          candidate["person"]!=roles[index].person || candidate["job"]!=roles[index].name ||
          candidate["team"]!=(reuse?choice["teamName"]:recipe["team"]) || candidate["source"]!=recipe["source"] ||
          (!choice.isEmpty() && candidate["exchangeDigest"]!=digest(choice)))
        return failed(QStringLiteral("项目经理与确认方案不符。"));
      auto binding=records.at(index).toObject();
      binding["member"]=members.at(index);
      binding["team"]=team;
      binding["project"]=project;
      binding["mode"]=candidate["mode"];
      binding["revision"]=candidate["revision"];
      binding["confirmation"]=candidate["digest"];
      binding["rules"]=candidate["rules"];
      if (candidate.contains("highRiskPhases"))
        binding["highRiskPhases"]=candidate["highRiskPhases"];
      pending["manager"]=binding;
    }
    if (pending.contains("manager") && QJsonDocument(pending).toJson(QJsonDocument::Compact).size()>64000)
      return failed(QStringLiteral("初始化记录过大，未授权。"));
    if (!saveSetup(pending, SetupState::Pending))
      return failed(QStringLiteral("无法保存初始化断点，未授权。"));
    if (!m_directory.installProjectTeam(directory, project, workspace,
                                        &error)) {
      saveSetup(pending, SetupState::Blocked);
      return failed(error);
    }
    return finishAutonomousSetup(pending);
  }
  const auto config = routes::config(routes::load(&error), project);
  if (!error.isEmpty() ||
      routes::selectedRoute(config, routes::Default) != route)
    return failed(QStringLiteral("默认流程变化，已停止启动。") + error);
  // 宿主原生启动会固化需求、授权及流程图。即使桌面断开，后续对账只读原批次。
  const QJsonObject request{{"project", project},
                            {"workspace", workspace},
                            {"goal", goal},
                            {"request", token},
                            {"template", route["id"]},
                            {"version", route["version"]},
                            {"revision", config["revision"]},
                            {"confirm", true}};
  auto result = startLocalWeb(request, &error);
  if (!error.isEmpty() || result.isEmpty())
    return failed(error);
  result["project"] = project;
  return result.toVariantMap();
}

void TeamRuntime::resumeAutonomousSetup() {
  if (!writable() || m_autonomousStarting || m_host.chat.previewMode())
    return;
  m_autonomousStarting = true;
  const auto reset = qScopeGuard([this] { m_autonomousStarting = false; });
  // 只检查本实例当前项目，不读取工作区内的文件作为启动依据。
  const auto projects = m_host.chat.projects()->catalog.projects;
  for (const auto &project : projects) {
    const auto plan = loadSetup(project.id);
    if (plan["state"] != int(SetupState::Pending) ||
        plan["project"] != project.id)
      continue;
    qInfo() << "核对中断的自主交付初始化，项目" << project.id;
    const auto out = finishAutonomousSetup(plan);
    if (out.contains("error")) {
      qWarning() << "自主交付初始化未续接，项目" << project.id
                 << out["error"].toString();
      emit m_host.chat.projects()->failure(out["error"].toString());
    } else
      qInfo() << "自主交付初始化已续接，项目及批次" << project.id
              << out["id"].toString();
  }
}

QVariantMap TeamRuntime::finishAutonomousSetup(const QJsonObject &plan) {
  const auto project = plan["project"].toString(),
             workspace = plan["workspace"].toString(),
             token = plan["token"].toString(), goal = plan["goal"].toString(),
             team = plan["team"].toString();
  auto receipt=plan;
  bool complete = false;
  // 正常返回的失败不在下次开机静默重试。进程中断则保留
  // Pending，按原请求号核账。
  const auto seal = qScopeGuard([&] {
    if (!saveSetup(receipt, complete ? SetupState::Started : SetupState::Blocked))
      qWarning() << "保存初始化结果失败，需核对项目" << project;
  });
  reload();
  if (!m_error.isEmpty() || !writable() || QUuid(token).isNull() ||
      QUuid(team).isNull())
    return failed(QStringLiteral("初始化记录不可用。") + m_error);
  const auto recipe = plan["recipe"].toObject();
  const auto roles = deliveryRoles(recipe);
  const auto criteria = recipe.isEmpty() ? acceptance(goal) : recipe["criteria"].toString();
  if (roles.isEmpty() || (!recipe.isEmpty() && recipe["steps"].toArray().size()!=6))
    return failed(QStringLiteral("原编排信息不完整，未恢复。"));
  const auto requirement = recipe["requirement"].toString();
  const int revision = recipe["revision"].toInt();
  const auto key = recipe.isEmpty() ? routes::runKey(project, token, 1)
                                    : routes::runKey(project, requirement, revision+1);
  const auto run = find(m_data, "graphRuns", key);
  if (!run.isEmpty()) {
    if (run["project"] != project || run["team"] != team)
      return failed(QStringLiteral("原批次归属不符，已停止。"));
    complete = true;
    return {{"id", key}, {"project", project}, {"requirement", recipe.isEmpty() ? token : requirement}};
  }
  // 包括确认版已落盘的恢复路径，每次派发前都重新核对目录、授权及技能。
  auto *projects = m_host.chat.projects();
  const auto *p = projects->catalog.find(project);
  const auto *w = projects->catalog.workspace(project, workspace);
  bool existing=false;
  if (!p || !w || !projects->available(project, workspace) ||
      w->path != plan["path"] || !inspectWorkspace(*p,*w,existing) ||
      existing!=(plan["takeover"]==1))
    return failed(QStringLiteral("原项目目录变化，未继续初始化。"));
  // 中断后不得用当前内容重建旧基线，已有运行回执的分支在上方只做对账。
  if (existing) {
    const auto before=plan["originalFiles"].toObject();
    if (plan["proofRun"]!=key || before.isEmpty() ||
        (!(before.size()==1 && before["oversize"]==1) && before!=workspaceProof(w->path,{},plan.contains("adaptiveRun"))))
      return failed(QStringLiteral("接管基线缺失、原文件变化或无法读取，未派发。请核对原目录及启动记录。"));
  }
  m_directory.reload();
  const auto directory = QJsonObject::fromVariantMap(m_directory.data());
  QString error;
  const auto catalog = skills::load(&error);
  if (!m_directory.error().isEmpty() || !error.isEmpty() ||
      !setupMatches(plan, directory, catalog))
    return failed(QStringLiteral("团队授权或技能已变化，未恢复或重建授权。"));
  if (!recipe.isEmpty()) {
    const auto saved = find(m_data,"requirements",requirement);
    const auto versions = saved["versions"].toArray();
    auto original=revision>0 && revision<=versions.size() ? versions.at(revision-1).toObject() : QJsonObject{};
    if (recipe["initial"]==1) original.remove("createdAt");
    if (saved["project"]!=project || revision<1 || versions.size()<revision ||
        digest(original)!=recipe["draft"])
      return failed(QStringLiteral("原草稿已变化，请重新核对。"));
    // 确认版已写入但批次尚未登记时，只认本次保存的确认版与启动图。
    if (plan.contains("confirmed") && versions.size()==revision+1) {
      const auto resolved = QJsonObject::fromVariantMap(buildRequirementRoute(project,requirement,routes::Default,false));
      const auto graph = resolved["graph"].toObject();
      if (versions.size()!=revision+1 || resolved["team"]!=team || resolved["stamp"].toString().isEmpty() ||
          digest(graph)!=plan["confirmed"] || resolved["goal"]!=plan["confirmedGoal"] ||
          routes::browserWorkspace(graph)!=workspace ||
          launchResolvedGraph(project,resolved["version"].toInt(),resolved["goal"].toString(),graph,team,key,{},false,workspace).isEmpty())
        return failed(QStringLiteral("确认版或授权已变更，未重复启动。")+m_error);
      complete=true;
      return {{"id",key},{"project",project},{"requirement",requirement}};
    }
    if (versions.size()!=revision) return failed(QStringLiteral("已有更新版本，未覆盖需求。"));
  }
  auto library = routes::load(&error);
  if (!error.isEmpty())
    return failed(error);
  const auto config = routes::config(library, project);
  auto route = plan["route"].toObject();
  QStringList members;
  const auto requests = plan["requests"].toArray();
  if (requests.size() != roles.size())
    return failed(QStringLiteral("任职断点不完整。"));
  for (const auto &v : requests) {
    const auto req = v.toObject();
    const auto assignment =
        find(directory, "assignments", req["assignment"].toString());
    const auto member =
        find(directory, "members", assignment["memberId"].toString());
    const auto grant = find(directory, "grants", req["grant"].toString());
    const auto binding =
        find(directory, "bindings", grant["bindingId"].toString());
    if (member["teamId"] != team || binding["teamId"] != team ||
        binding["projectId"] != project || req["workspace"] != workspace ||
        req["profile"] != "system" || req.size() != 4 ||
        grant["gradeId"] != member["gradeId"] ||
        members.contains(member["id"].toString()))
      return failed(QStringLiteral("原任职与项目不匹配，未恢复。"));
    members << member["id"].toString();
  }
  if (plan.contains("manager")) {
    const auto managerBinding=plan["manager"].toObject();
    const auto index=manager::planner(roles.size());
    LocalAssignmentContext ctx;
    if (members.at(index)!=managerBinding["member"] ||
        requests.at(index).toObject()["assignment"]!=managerBinding["assignment"] ||
        !context(managerBinding["assignment"].toString(),managerBinding["grant"].toString(),workspace,"execution.run",&ctx,&error) ||
        !manager::authorized(*this,managerBinding,ctx))
      return failed(QStringLiteral("经理任职或授权变化，未恢复。")+error);
  }
  QVariantMap positions;
  const auto graph = webGraph(criteria, members, positions, recipe);
  if (digest(graph) != plan["graph"])
    return failed(QStringLiteral("流程内容已变化，请重新核对。"));
  const auto suffix = project.left(8);
  const auto title = (recipe.isEmpty() ? QStringLiteral("离线网页交付") : recipe["flow"].toString()) + " · " + suffix;
  const auto saved = QJsonObject::fromVariantMap(workflowGraph(project));
  const auto versions = saved["versions"].toArray();
  const bool published = saved["revision"] == 1 && versions.size() == 1 &&
                         saved["graph"] == graph &&
                         versions.first().toObject()["graph"] == graph &&
                         versions.first().toObject()["state"] == 1;
  if (saved["revision"] != 0 && (!published || !route.isEmpty()))
    return failed(QStringLiteral("项目流程已变更，未覆盖已有版本。"));
  // 已发布但尚未绑定时按来源、名称、版本与内容共同识别，绝不重复发布。
  if (route.isEmpty() && published) {
    for (const auto &value : library["templates"].toArray()) {
      const auto item = value.toObject();
      if (item["source"] == project && item["name"] == title) {
        route = matchingRoute(library, criteria, recipe);
        if (route["id"] != item["id"] || route["version"] != 1)
          return failed(QStringLiteral("原发布版本不匹配。"));
      }
    }
  }
  if (!route.isEmpty() && matchingRoute(library, criteria, recipe) != route)
    return failed(QStringLiteral("原模板版本已变化。"));
  if (config["revision"] != 0 &&
      (config["revision"] != 1 || route.isEmpty() || config["team"] != team ||
       config["routes"] != QJsonArray{route}))
    return failed(QStringLiteral("项目已有其他流程绑定。"));
  for (const auto &v : requests) {
    const auto req = v.toObject();
    // 一个初始化请求的每个任职只允许一个绑定，重启不新建第二个会话。
    const auto setupId = plan["scopeVersion"] == 2
        ? QUuid::createUuidV5(QUuid(token), req["assignment"].toString().toUtf8()).toString(QUuid::WithoutBraces)
        : QString{};
    bool found = false;
    for (const auto &entry : m_data["bindings"].toArray()) {
      const auto b = entry.toObject();
      if (b["assignment"] != req["assignment"])
        continue;
      // 复用只忽略其他项目且工作区不同的绑定。同项目的陈旧绑定仍须拦截。
      if (recipe.value("exchange").toObject()["mode"]==2 && b["project"]!=project && b["workspace"]!=workspace)
        continue;
      LocalAssignmentContext ctx;
      if (found || (!setupId.isEmpty() && b["id"] != setupId) || b["grant"] != req["grant"] || b["workspace"] != workspace ||
          !validateBinding(b, &ctx, &error) || ctx.projectId != project)
        return failed(
            QStringLiteral("原会话已停用、未完成或权限变化，未重新授权。") +
            error);
      found = true;
    }
    if (!found && bindAssignment(req.toVariantMap(), setupId, recipe.value("exchange").toObject()["mode"]==2).isEmpty())
      return failed(QStringLiteral("任职绑定未完成。") + m_error);
  }
  if (route.isEmpty()) {
    const QJsonObject record{
        {"graph", graph},
        {"versions", QJsonArray{QJsonObject{{"graph", graph},
                                            {"state", 1},
                                            {"revision", 1},
                                            {"createdAt", now()}}}}};
    if (!published && !saveWorkflowGraph(project, record.toVariantMap(), 0))
      return failed(canPublishGraph() ? m_error : QStringLiteral("流程目录不可写，请恢复目录权限后续接原方案。"));
    error = shareWorkflow(project, 1, title, 1, positions);
    if (!error.isEmpty())
      return failed(error);
    library = routes::load(&error);
    route = matchingRoute(library, criteria, recipe);
    if (!error.isEmpty() || route.isEmpty())
      return failed(QStringLiteral("模板发布后未通过内容核对。") + error);
  }
  if (config["revision"] == 0) {
    const QJsonObject input{{"team", team}, {"routes", QJsonArray{route}}};
    error = bindProjectRoutes(project, 0, input.toVariantMap());
    if (!error.isEmpty())
      return failed(error);
  }
  const auto live = routes::config(routes::load(&error), project);
  if (!error.isEmpty() || live["revision"] != 1 || live["team"] != team ||
      routes::selectedRoute(live, routes::Default) != route)
    return failed(QStringLiteral("已绑定流程发生变化，未启动。"));
  if (!recipe.isEmpty()) {
    const auto routePlan = QJsonObject::fromVariantMap(requirementRoute(project,requirement,routes::Default));
    const auto option = routePlan["localWeb"].toObject();
    if (option["workspace"]!=workspace || option["directory"]!="delivery-"+key ||
        routePlan["team"]!=team || routePlan["stamp"].toString().isEmpty())
      return failed(QStringLiteral("原需求启动范围不一致。")+routePlan["error"].toString());
    auto checkpoint=plan;
    checkpoint["confirmed"]=digest(routePlan["graph"].toObject());
    checkpoint["confirmedGoal"]=routePlan["goal"];
    if (!saveSetup(checkpoint,SetupState::Pending)) return failed(QStringLiteral("无法保存启动断点。"));
    receipt=checkpoint;
    error=runLocalWebRoute(project,requirement,routes::Default,routePlan["stamp"].toString());
    if (!error.isEmpty()) return failed(error);
    complete=true;
    return {{"id",key},{"project",project},{"requirement",requirement}};
  }
  auto result = startLocalWeb({{"project", project},
                               {"workspace", workspace},
                               {"goal", goal},
                               {"request", token},
                               {"template", route["id"]},
                               {"version", route["version"]},
                               {"revision", live["revision"]},
                               {"confirm", true}},
                              &error);
  if (!error.isEmpty() || result.isEmpty())
    return failed(error);
  complete = true;
  result["project"] = project;
  return result.toVariantMap();
}
} // namespace exagent::teams
