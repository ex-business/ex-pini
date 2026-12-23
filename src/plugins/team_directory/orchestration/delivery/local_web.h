#pragma once
#include "delivery_evidence.h"
#include "graph_delivery.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "runtime/workflow/delivery_plan.h"
#include <QJsonDocument>

namespace exagent::teams::delivery::web {
using namespace runtime_detail;
inline const QString planTitle=QStringLiteral("独立验收 · 浏览器操作计划");
inline QString folder(const QJsonObject &run) { return "delivery-"+run["id"].toString(); }
inline QString compact(const QJsonObject &obj) {
  return QString::fromUtf8(QJsonDocument(obj).toJson(QJsonDocument::Compact));
}
inline QJsonObject proof(const QJsonObject &run,const QString &id) {
  return run["localWeb"].toObject()["proofs"].toObject()[id].toObject();
}
inline QJsonObject source(const QJsonObject &root,const QJsonObject &run,const QJsonArray &deps) {
  for (auto i=deps.size(); i>0; --i) {
    const auto task=find(root,"tasks",deps.at(i-1).toString());
    if (deliveryPlan::stage(find(run["graph"].toObject(),"nodes",dispatchedNode(run,task)))==deliveryPlan::Stage::Development)
      return task;
  }
  return {};
}
// 只接纳同一依赖链、同一验收节点刚完成的操作计划；返工或补验后必须新开浏览器。
inline QJsonObject independent(const QJsonObject &root,const QJsonObject &run,const QJsonObject &token) {
  const auto history=run["history"].toArray();
  for (auto i=history.size();i>0;--i) {
    const auto event=history.at(i-1).toObject();
    if (event["node"]!=token["node"]) break;
    if (event["state"]!=4) continue;
    const auto task=find(root,"tasks",event["task"].toString());
    if (task["title"]==planTitle && task["dependencies"]==token["context"] &&
        dispatchedNode(run,task)==token["node"]) return proof(run,task["id"].toString());
    break;
  }
  return {};
}
inline QString instructions(const QJsonObject &root,const QJsonObject &run,const QJsonObject &task,
                            const QJsonObject &node) {
  const auto dir=folder(run);
  const auto stage=deliveryPlan::stage(node);
  QString rule=QStringLiteral("\n本批执行边界优先于模板旧路径和历史消息。交付根目录为 %1/，入口 %1/index.html，"
      "禁止读取旧项目成果或覆盖旧文件，路径从工作区起算。仅开发可写本批目录的交付源码。"
      "禁止员工运行或编写取证脚本、启动浏览器、故障注入、造存档、执行测试、安装、联网、提交或发布。"
      "只通过宿主在新隔离浏览器真实操作。异常模拟留给 FAT，不能列为本次已测。不要代签。"
      "交接紧凑，建议正文不超过3500字；评审严格遵守指定 JSON，不附代码围栏。").arg(dir);
  if (stage!=deliveryPlan::Stage::Acceptance && stage!=deliveryPlan::Stage::Development) return rule;
  const auto deps=task["dependencies"].toArray();
  const auto dev=source(root,run,deps);
  if (stage==deliveryPlan::Stage::Acceptance && task["title"]!=planTitle) {
    const auto report=independent(root,run,QJsonObject{{"context",deps},{"node",node["id"]}});
    return rule+QStringLiteral("\n本轮由你独立指定的真实操作已执行。逐项只读核对记录、traceFile、shots 图片和源码；"
        "核查 issues、异常和未覆盖项。禁止凭操作名或预测当作通过。独立记录完整对象原样写入 evidence.browser：%1。"
        "开发清单 %2。缺证 decision=3、reason=1，不填 collect/watch，自动提供一次同版独立补验。"
        "有实现缺陷按协议 decision=2 返工，target=%3。")
        .arg(compact(report),compact(dev["deliveryFiles"].toObject()),dev["id"].toString());
  }
  rule+=QStringLiteral("\n宿主操作 actions 是最多40条数组，支持 [\"click\",\"CSS选择器\"]、[\"move\",选择器]、"
      "[\"drag\",起点选择器,终点选择器]、[\"key\",\"Enter\"]（方向键ArrowRight等、Space、Tab、Escape、单个字母数字）、"
      "[\"size\",1280,720]、[\"snap\",\"名称\"]、[\"wait\",毫秒0至2000]、[\"reload\"]。"
      "宿主自动拍1440×900首屏，另可拍21张。覆盖主要交互和各视口。禁止脚本、伪造结果。"
      "若为矩阵拼块游戏，保持界面可访问，格子按行从0编号 data-cell，data-filled 和 data-echo 为0或1，"
      "可选块按钮 data-piece 为数字、data-shape 为左上角起相对坐标如 0,0 1,0，点击候选再点击锚点即放置。"
      "共振按钮 data-pulse 不可用时 disabled，结束界面 data-over 不显示时 hidden，"
      "在主容器 data-status 放实时简短分数、消除、连锁、回响、能量和状态，可供只读观察。"
      "支持 [\"play\",40,\"lines\"] 优先消行共振或 [\"play\",45,\"crowd\"] 让棋盘变挤，自然点击，不改状态，"
      "自动留图和每手实际观察，单次最多80手、累计150，动作间隔约340ms。");
  if (stage==deliveryPlan::Stage::Development)
    return rule+QStringLiteral("\n只实现真实功能，禁止测试入口。交付后宿主自动执行你列出的操作。"
        "回执末两行严格如下，files 列全实现路径，不含证据。按实填写，actions 为你设计的真实操作，至少一次点击、拖动或按键。"
        "\nPINI_OUTPUT=%1/index.html\nPINI_EVIDENCE={\"files\":[\"%1/index.html\"],\"checked\":[],\"missing\":[],\"changes\":[],\"actions\":[]}").arg(dir);
  return rule+QStringLiteral("\n现在仅制定独立验收操作计划，稍后另行出具判定。请只读核对源码 %1 的实际选择器，"
      "自行设计不同于开发的操作序列，包含真实点击或按键及关键状态截图。补验证据时针对缺项。"
      "只回单个 JSON {\"actions\":[...]}，不要给出判定。").arg(compact(dev["deliveryFiles"].toObject()));
}
}
