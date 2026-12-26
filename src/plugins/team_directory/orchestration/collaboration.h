#pragma once
#include "design_support.h"
#include <QCryptographicHash>

namespace exagent::teams::collaboration {
using runtime_detail::find;
enum Kind : int { Question=1, Help=2, Delegate=3, Progress=4, Broadcast=5, Change=6 };
enum Status : int { Waiting=1, Assigned=2, Started=3, Submitted=4, Accepted=5, Escalated=6, Closed=7 };

// 仅由已发布的开发节点声明，历史流程不解释新的消息协议。
inline bool enabled(const QJsonObject &n) {
    const auto mode=deliveryPlan::Mode(n["deliveryMode"].toInt());
    const int line=mode==deliveryPlan::Mode::Browser ? 1 : 0;
    return deliveryPlan::stage(n)==deliveryPlan::Stage::Development &&
        (mode==deliveryPlan::Mode::Browser || mode==deliveryPlan::Mode::Visual) &&
        n["prompt"].toString().section('\n',line,line).trimmed()=="PINI_COLLAB=1";
}
inline QString guide() {
    return QStringLiteral("\n本轮是实施前只读协调，禁止写入、取证和实现。根据已评审成果独立判断专业歧义与协助需求。"
      "仅回复 PINI_WORK_PLAN= 紧接 JSON 数组。无问题用 []。每项严格七个字段：id 为1至8的唯一整数，"
      "kind 整数1主动提问、2请求协助、3委派交付，role 整数1策划或3设计，code 为原验收编号，"
      "reason 直接写给对方的具体问题或工作要求，expected 为所需答复或成果，均为非空单行各不超过240字，"
      "needs 为其他项的整数 id 数组。独立事项并行，不要重复提问。每项交原岗位处理并独立复审。"
      "可选通知用严格三个字段 id、kind（4进度或5团队广播）、text（非空单行240字以内），不参与依赖。"
      "总计至多8项4096字。禁止自行变更权限、决定用户审批或使用其他协议。");
}
inline QString hash(const QString &text) {
    return QString::fromLatin1(QCryptographicHash::hash(text.toUtf8(),QCryptographicHash::Sha256).toHex());
}
// 密钥无关的内容标识用于关联和去重，权限仍以原绑定及派发时检查为准。
inline bool bind(const QJsonObject &root,const QJsonObject &run,const QJsonObject &parent,QJsonObject &row) {
    const auto graph=run["graph"].toObject();
    const auto role=deliveryPlan::Stage(row["role"].toInt());
    const auto node=designSupport::stageId(graph,role);
    const auto deps=parent["dependencies"].toArray();
    for (auto i=deps.size();i>0;--i) {
        const auto task=find(root,"tasks",deps.at(i-1).toString());
        if (delivery::dispatchedNode(run,task)!=node) continue;
        if (task["state"]!=4 || task["workspace"]!=parent["workspace"] ||
            task["assignment"]==parent["assignment"] || parent["dispatch"].toString().isEmpty()) return false;
        row["basis"]=task["id"];
        row["recipient"]=task["executionSnapshot"].toObject()["member"];
        const QJsonArray key{run["project"],run["id"],graph["requirementId"],graph["requirementVersion"],
                             parent["id"],parent["dispatch"],parent["result"],row["id"],
                             task["id"],task["dispatch"],task["result"]};
        row["question"]=hash(QString::fromUtf8(QJsonDocument(key).toJson(QJsonDocument::Compact))).left(32);
        return true;
    }
    return false;
}
inline QString header(const QJsonObject &unit) {
    return QStringLiteral("PINI_REPLY=")+unit["question"].toString();
}
inline QString instruction(const QJsonObject &unit,bool review) {
    if (!unit.contains("question")) return {};
    if (review) return QStringLiteral("\n核对原问题、依据和答复是否一致，未解决的专业冲突用 decision=3 请求裁决。");
    return QStringLiteral("\n本次直接答复请求人。首行必须原样写 %1 ，不要代码围栏。第二行起用中文“依据”说明依据任务 %2 的具体规则，"
                          "必须原样引用依据任务完整编号。给出可执行的答复或完整协助成果，不再提问。若确实必须由用户裁决，改用首行 PINI_CONFLICT=%3，正文列出原因和选项。")
        .arg(header(unit),unit["basis"].toString(),unit["question"].toString());
}
}
