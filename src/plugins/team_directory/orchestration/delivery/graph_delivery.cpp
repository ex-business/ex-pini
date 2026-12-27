#include "graph_delivery.h"
#include "local_web.h"
#include <QFileInfo>
#include "evidence_items.h"
#include <QDateTime>
#include "delivery_evidence.h"
#include "runtime/workflow/graph_execution.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/execution/parallel_record.h"
#include "plugins/git_worktree/parallel_command.h"

namespace exagent::teams::delivery {
using namespace runtime_detail;
using namespace orchestration;

bool verifier(const QJsonObject &graph, const QString &id) {
    if (id.isEmpty())
        return false;
    for (auto v : graph["edges"].toArray()) {
        const auto edge = v.toObject();
        if (edge["from"] == id && finalGate(find(graph, "nodes", edge["to"].toString())))
            return true;
    }
    return false;
}

// 普通任务可以继承依赖的批次号。只有图中确实派发的任职和任务才能读取补验上下文、提交交付证据。
QString dispatchedNode(const QJsonObject &run, const QJsonObject &task) {
    if (run.isEmpty() || run["id"] != task["workflow"] || run["project"] != task["project"] ||
        run["team"] != task["team"] || task["id"].toString().isEmpty())
        return {};
    for (auto v : run["history"].toArray()) {
        const auto event = v.toObject();
        if (event["state"] != 1 || event["task"] != task["id"])
            continue;
        const auto id = event["node"].toString();
        if (find(run["graph"].toObject(), "nodes", id)["kind"] == int(GraphNodeKind::Employee) &&
            run["bindings"].toObject()[id] == task["binding"] &&
            run["snapshots"].toObject()[id] == task["executionSnapshot"])
            return id;
    }
    return {};
}

// 与消息卡共用末行标记或结构化回执协议，口头“通过”不能覆盖缺失的检查项。
QJsonObject receipt(const QJsonObject &task) {
    auto raw = task["result"].toString().trimmed();
    raw.replace("\r\n", "\n");
    const auto last = raw.section('\n', -1);
    const bool tagged = last.startsWith("PINI_EVIDENCE=");
    if (tagged)
        raw = last.mid(14);
    else if (raw.startsWith("```json\n") && raw.endsWith("\n```"))
        raw = raw.mid(8, raw.size() - 12);
    const auto body = QJsonDocument::fromJson(raw.toUtf8()).object();
    auto evidence = tagged ? body : body["evidence"].toObject();
    for (auto key : {"missing", "checked", "changes"})
        if (!itemIssue(evidence[key], key).isEmpty())
            return {};
    for (const auto &m : evidence["missing"].toArray())
        if (evidence["checked"].toArray().contains(m))
            return {};
    if (body.contains("decision") && body["decision"] != 1 && body["decision"] != 2 && body["decision"] != 3)
        return {};
    evidence["decision"] = body["decision"];
    return evidence;
}

QString version(const QJsonObject &task) {
    if (task["state"] != int(TeamTaskState::Complete))
        return {};
    const auto tree = task["parallel"].toObject();
    if (!tree.isEmpty()) {
        if (tree["state"] != Collected || !validParallelRecord(task) ||
            (tree["mode"] == "read" && tree["base"] != tree["commit"]))
            return {};
        return tree["commit"].toString();
    }
    const auto files = task["deliveryFiles"].toObject();
    return files.isEmpty() ? QString{} : digest(files);
}

// 未启用 Git 隔离时只冻结明确申报的交付文件。禁止事后从当前目录补造旧报告快照。
void captureFiles(const QJsonObject &root, QJsonObject &task, const QString &cwd) {
    const auto data = receipt(task);
    if (data.isEmpty() ||
        (data.contains("files") && (!data["files"].isArray() || data["files"].toArray().size() > graphFileLimit)))
        return;
    QStringList paths;
    for (const auto &v : data["files"].toArray())
        paths.append(v.toString());
    auto declared = [](const QJsonObject &t) {
        const auto raw = t["result"].toString();
        const auto pos = raw.lastIndexOf("PINI_OUTPUT=");
        return pos < 0 ? QString{} : raw.mid(pos + 12).section('\n', 0, 0).trimmed();
    };
    QSet<QString> webEntries;
    const auto own = declared(task);
    if (!own.isEmpty())
        paths.append(own);
    for (auto v : task["dependencies"].toArray()) {
        const auto prior = find(root, "tasks", v.toString());
        if (prior["workspace"] != task["workspace"] || prior["workflow"] != task["workflow"])
            return;
        const auto path = declared(prior);
        if (!path.isEmpty()) {
            paths.append(path);
            if (path.section('/', -1).compare("index.html",Qt::CaseInsensitive) == 0)
                webEntries.insert(path);
        }
    }
    paths.removeDuplicates();
    // JSON 节点可以只申报 files，入口识别不能依赖文本形式的 PINI_OUTPUT。
    const auto batch = find(root, "graphRuns", task["workflow"].toString());
    if (verifier(batch["graph"].toObject(), dispatchedNode(batch,task))) {
        for (const auto &path : paths)
            if (path.section('/', -1).compare("index.html", Qt::CaseInsensitive) == 0)
                webEntries.insert(path);
    }
    // 新网页批次在首次读取前核对工作区和合并后的路径，失败回执也不得冻结其他批次或证据目录的摘要。
    const auto policy=batch["localWeb"].toObject();
    if (policy.contains("supplementLimit")) {
        const auto dir=web::folder(batch)+"/";
        if (policy["workspace"]!=task["workspace"] || policy["root"]!=QFileInfo(cwd).canonicalFilePath())
            return;
        for (const auto &path : std::as_const(paths))
            if (!web::implementationPath(dir,path)) return;
    }
    const auto files = fileManifest(cwd, paths);
    // 静态站点明确申报浏览器验收后，通过结论必须与本版入口、实拍和动作日志对应。
    if (data["decision"] == int(VerificationDecision::Passed) && (!webEntries.isEmpty() || data.contains("browser"))) {
        const auto proof = data["browser"].toObject();
        // 浏览器记录来自员工回执，不得先读其他批次的证据再凭入口不符拒绝。
        if (policy.contains("supplementLimit")) {
            const auto dir=web::folder(batch);
            const auto prefix=dir+"/evidence/";
            if (!files.contains(dir+"/index.html") ||
                !proof["record"].toString().startsWith(prefix) ||
                !proof["screenshot"].toString().startsWith(prefix)) return;
        }
        if (!browserProofMatches(cwd,proof,files,webEntries)) return;
    }
    if (!files.isEmpty())
        task["deliveryFiles"] = files;
}

bool filesMatch(const QJsonObject &task, const QString &cwd) {
    const auto files = task["deliveryFiles"].toObject();
    if (files.isEmpty() || fileManifest(cwd, files.keys()) != files) return false;
    const auto report = receipt(task);
    return report["decision"] != int(VerificationDecision::Passed) || !report.contains("browser") ||
           browserProofMatches(cwd,report["browser"].toObject(),files);
}

bool verifyTree(const QJsonObject &task, const QString &cwd) {
    if (!task.contains("parallel"))
        return filesMatch(task, cwd);
    const auto tree = task["parallel"].toObject();
    if (tree["source"] != cwd || version(task).isEmpty())
        return false;
    // 只在显式启动和最终确认时读取工作树，列表投影与流式刷新不运行 Git。
    QProcess process;
    process.start("ruby", parallel::arguments({"verify", cwd, task["workflow"].toString(),
                                               task["id"].toString(), version(task)}));
    if (!process.waitForFinished(3500)) {
        process.kill();
        process.waitForFinished(500);
        return false;
    }
    return process.exitStatus() == QProcess::NormalExit && process.exitCode() == 0 &&
           QJsonDocument::fromJson(process.readAllStandardOutput()).object()["commit"] == version(task);
}

static QString reportKey(const QJsonObject &task) {
    return digest({{"id", task["id"]},
                   {"batch", task["workflow"]},
                   {"dispatch", task["dispatch"]},
                   {"workspace", task["workspace"]},
                   {"result", task["result"]}});
}

bool sameSource(const QJsonObject &pin, const QJsonObject &task) {
    return !version(task).isEmpty() && pin["version"] == version(task) && pin["report"] == reportKey(task);
}

QJsonObject focus(const QJsonObject &root, const QJsonObject &run, const QJsonObject &task) {
    const auto source = receipt(task);
    auto missing = source["missing"].toArray();
    QJsonObject pin{{"version", version(task)}, {"report", reportKey(task)}};
    // 补验是原报告的附加证据。按发生顺序逐项抵扣，不能用另一版本、同名任务或普通补证消除缺口。
    if (!missing.isEmpty() && !version(task).isEmpty()) {
        // 同批次补验必须紧接原报告、同一验证节点、同一文件版本，返工后的新版本不抵扣旧证据。
        auto previous=task;
        auto outstanding=missing;
        const auto node=dispatchedNode(run,task);
        for (auto event : run["history"].toArray()) {
            const auto row=event.toObject();
            if (row["state"]!=4 || node.isEmpty() || row["node"]!=node) continue;
            const auto follow=find(root,"tasks",row["task"].toString());
            const auto deps=follow["dependencies"].toArray();
            if (deps.isEmpty() || deps.last()!=previous["id"] || version(follow)!=version(task)
                || follow["binding"]!=task["binding"] || follow["executionSnapshot"]!=task["executionSnapshot"]) continue;
            const auto evidence=receipt(follow);
            if (evidence["decision"]!=int(VerificationDecision::Missing) &&
                evidence["decision"]!=int(VerificationDecision::Passed)) break;
            // 同版多次补验按上一次的未解决描述继续追踪，不能跨过遗漏或有歧义的报告。
            if (!reconcileGaps(outstanding, evidence, &outstanding)) break;
            if (evidence["decision"]==int(VerificationDecision::Passed) && evidence["missing"].toArray().isEmpty()) {
                missing=outstanding;
                break;
            }
            previous=follow;
        }
        const QJsonObject ref{{"run", run["id"]}, {"task", task["id"]}};
        for (const auto &v : root["graphRuns"].toArray()) {
            const auto child = v.toObject();
            const auto frozen = child["focus"].toObject();
            if (child["state"] != int(GraphRunState::Complete) || child["evidenceSource"] != ref ||
                child["project"] != run["project"] || child["team"] != run["team"] ||
                !sameSource(frozen, task) || frozen["missing"] != missing)
                continue;
            const auto events = child["history"].toArray();
            if (events.size() != 3 || events[0].toObject()["state"] != 1 ||
                events[1].toObject()["state"] != 4 ||
                events[0].toObject()["task"] != events[1].toObject()["task"])
                continue;
            const auto follow = find(root, "tasks", events[0].toObject()["task"].toString());
            if (dispatchedNode(child, follow).isEmpty() || follow["workspace"] != task["workspace"] ||
                version(follow) != version(task))
                continue;
            const auto check = receipt(follow);
            if (check.isEmpty() ||
                (check.contains("decision") && check["decision"] != int(VerificationDecision::Passed)))
                continue;
            const auto checked = check["checked"].toArray();
            bool unrelated = false;
            for (auto key : {"checked", "missing"})
                for (auto item : check[key].toArray())
                    if (!missing.contains(item))
                        unrelated = true;
            if (unrelated)
                continue;
            QJsonArray left;
            for (const auto &item : missing)
                if (!checked.contains(item))
                    left.append(item);
            missing = left;
            if (missing.isEmpty())
                break;
        }
    }
    pin["missing"] = missing;
    return pin;
}

bool validRecords(const QJsonObject &run) {
    static const QRegularExpression hash("^[a-f0-9]{40}([a-f0-9]{24})?$");
    if (run.contains("deliveryPolicy") && run["deliveryPolicy"] != 1)
        return false;
    if (run.contains("focus")) {
        const auto pin = run["focus"].toObject();
        if (run["deliveryPolicy"] != 1 || pin.size() != 3 || !run.contains("evidenceSource") ||
            !itemIssue(pin["missing"], "missing").isEmpty() || pin["missing"].toArray().isEmpty() ||
            !hash.match(pin["version"].toString()).hasMatch() ||
            !hash.match(pin["report"].toString()).hasMatch())
            return false;
    }
    if (run.contains("deliveryVerdict")) {
        const auto row = run["deliveryVerdict"].toObject();
        if (run["deliveryPolicy"] != 1 || (row["outcome"] != 1 && row["outcome"] != 2) ||
            !finalGate(find(run["graph"].toObject(), "nodes", row["gate"].toString())) ||
            !QDateTime::fromString(row["at"].toString(), Qt::ISODate).isValid())
            return false;
        if (row["outcome"] == 1 &&
            (row["decision"] != int(VerificationDecision::Passed) || row["task"].toString().isEmpty() ||
             !hash.match(row["version"].toString()).hasMatch() ||
             !hash.match(row["report"].toString()).hasMatch() || !row["missing"].toArray().isEmpty()))
            return false;
    }
    return true;
}
} // namespace exagent::teams::delivery

namespace exagent::teams::orchestration {
// 工作台恢复时必须同时校验交付证据，不能仅凭图结构恢复执行。
bool validGraphRuns(const QJsonObject &root) {
    return validGraphRunsWith(root, delivery::validRecords);
}
}
