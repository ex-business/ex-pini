#pragma once
#include <QJsonArray>
#include <QHash>
#include <QJsonObject>
#include <QSet>
#include <QStringList>

namespace exagent::teams::deliveryPlan {
// 新项目的显式交付协议。旧流程没有阶段字段，不能从标题猜测员工职责。
enum class Mode : int { Visual = 1, Service = 2, Browser = 3 };
enum class Stage : int { None = 0, Requirements = 1, RequirementReview = 2, Design = 3,
                         DesignReview = 4, Development = 5, Acceptance = 6, Sign = 7, End = 8 };
inline Stage stage(const QJsonObject &n) { return Stage(n["deliveryStage"].toInt()); }
inline bool review(Stage s) { return s == Stage::RequirementReview || s == Stage::DesignReview; }
inline QList<Stage> order(Mode mode) {
    QList<Stage> stages{Stage::Requirements,Stage::RequirementReview};
    if (mode != Mode::Service) stages << Stage::Design << Stage::DesignReview;
    return stages << Stage::Development << Stage::Acceptance << Stage::Sign << Stage::End;
}
inline QString name(Stage s) {
    return QStringList{"","需求分析","需求评审","交互与视觉设计","独立设计评审","开发交付","独立验收","最终签收","完成"}.value(int(s));
}
inline QString role(Stage s) {
    return QStringList{"","planner","reviewer","designer","reviewer","developer","tester"}.value(int(s));
}
// 模型只提交目标、边界、验收标准和任职选择。节点、连接和审批用途由宿主生成，仍走原预览确认。
inline QJsonObject build(const QJsonObject &p, QString *error) {
    const int mode = p["mode"].toInt();
    QSet<QString> fields{"mode","name","scope","criteria","planner","reviewer","developer","tester"};
    if (mode != int(Mode::Service)) fields.insert("designer");
    if (mode<1 || mode>3 || p.size()!=fields.size()) {
        *error = QStringLiteral("交付计划字段或类型不完整，请核对岗位与交付方式。");
        return {};
    }
    for (const auto &key : fields) {
        if (key=="mode") continue;
        const auto value=p[key].toString().trimmed();
        if (value.isEmpty() || value.size()>(key=="scope" || key=="criteria" ? 1200 : 100)) {
            *error=QStringLiteral("交付计划缺少有效的 %1，请补齐后重新预览。").arg(key);
            return {};
        }
    }
    QJsonArray nodes, edges;
    QString previous;
    for (const auto s : order(Mode(mode))) {
        const auto id = QStringLiteral("delivery-%1").arg(int(s));
        const int kind = s==Stage::End ? 6 : s==Stage::Sign ? 5 : 1;
        QJsonObject n{{"id",id},{"deliveryStage",int(s)},{"deliveryMode",mode},{"kind",kind},{"name",name(s)},{"limit",1},{"x",280},{"y",40+160*int(nodes.size())},
                      {"employee",kind==1?p[role(s)].toString():QString{}}};
        if (kind==5) n["purpose"]=1;
        if (kind==1) {
            QString task;
            if (s==Stage::Requirements) task="明确范围、规则、冲突和可逐项验证的标准。";
            if (s==Stage::Design) task="依据已评审需求交付页面结构、交互状态、数值规则和素材说明。";
            if (review(s)) task="独立核对本轮上游成果与需求、验收标准和交互约束，指出冲突与整改要求。";
            if (s==Stage::Development) task=mode==int(Mode::Browser)
                ? "PINI_BROWSER_PREFLIGHT=1\n实现静态网页，交付 index.html 及资源，允许本地隔离取证与同版补证。"
                : "依据已通过的方案开发，提交文件清单、修改说明与实测记录。";
            if (s==Stage::Acceptance) task="逐项独立核对最新版本、证据、实际结果和缺陷，缺证不得通过。";
            n["prompt"]=task+"\n范围："+p["scope"].toString()+"\n验收标准："+p["criteria"].toString();
        }
        if (!previous.isEmpty()) edges.append(QJsonObject{{"from",previous},{"to",id},{"label",""}});
        nodes.append(n);
        previous=id;
    }
    return {{"version",1},{"name",p["name"]},{"nodes",nodes},{"edges",edges}};
}
// 标准交付图限定唯一阶段链，返工由引擎记录，禁止用户连线旁路审核或签收。
inline QString validate(const QJsonObject &graph) {
    QHash<int,QJsonObject> stages;
    int mode=0;
    for (const auto &v : graph["nodes"].toArray()) {
        const auto n=v.toObject();
        if (!n.contains("deliveryStage") && !n.contains("deliveryMode")) continue;
        const int m=n["deliveryMode"].toInt(), s=int(stage(n));
        if (m<1 || m>3 || (mode && mode!=m) || s<1 || s>8 || stages.contains(s))
            return QStringLiteral("交付方式或阶段无效，不能混用或重复。");
        mode=m;
        stages.insert(s,n);
    }
    if (!mode) return {};
    const auto sequence=order(Mode(mode));
    const auto edges=graph["edges"].toArray();
    if (sequence.size()!=graph["nodes"].toArray().size() || sequence.size()!=stages.size() ||
        edges.size()!=sequence.size()-1) return QStringLiteral("标准交付必须包含全部必要阶段，不能跳过评审。");
    QString previous;
    QSet<QString> creators, reviewers;
    for (auto s : sequence) {
        const auto n=stages.value(int(s));
        const int kind=s==Stage::End?6:s==Stage::Sign?5:1;
        if (n["kind"]!=kind || (s==Stage::Sign && n["purpose"]!=1))
            return name(s)+QStringLiteral("缺失或节点类型错误。");
        if (!previous.isEmpty()) {
            bool found=false;
            for (const auto &val : edges) {
                const auto e=val.toObject();
                if (e["from"]==previous && e["to"]==n["id"]) found=true;
            }
            if (!found) return name(s)+QStringLiteral("未按标准顺序连接，不能绕过上游评审。");
        }
        previous=n["id"].toString();
        const auto employee=n["employee"].toString();
        if (kind==1 && !employee.isEmpty() && s!=Stage::Acceptance)
            (review(s)?reviewers:creators).insert(employee);
        if (s==Stage::Development && (mode==int(Mode::Browser)) !=
            (n["prompt"].toString().section('\n',0,0).trimmed()=="PINI_BROWSER_PREFLIGHT=1"))
            return QStringLiteral("开发取证开关与交付方式不一致。");
    }
    const auto tester=stages.value(int(Stage::Acceptance))["employee"].toString();
    const auto developer=stages.value(int(Stage::Development))["employee"].toString();
    if (creators.intersects(reviewers) || creators.contains(tester) || reviewers.contains(tester) ||
        (!developer.isEmpty() && (stages.value(int(Stage::Design))["employee"]==developer ||
                                 stages.value(int(Stage::Requirements))["employee"]==developer)))
        return QStringLiteral("请分离需求与设计产出、独立评审、开发和最终验收人员。");
    return {};
}
} // namespace exagent::teams::deliveryPlan
