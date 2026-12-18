#include "parallel_record.h"
#include "team_runtime.h"
#include "runtime_helpers.h"
#include "plugins/git_worktree/parallel_command.h"
#include <QFileInfo>
#include <QDir>

namespace exagent::teams {
using namespace runtime_detail;

// 仅显式启用的本地 Git 流程图采用隔离派发。未启用的批次保持原目录占用语义。
bool TeamRuntime::parallelStep(QJsonObject &task, const QVariantMap &settings, bool collect, QString &error) {
    const auto batch = task["workflow"].toString();
    const auto id = task["id"].toString();
    const auto root = settings.value("executionCwd").toString();
    const auto prior = task.value("parallel").toObject();
    if (prior.isEmpty()) {
        if (collect || !QFileInfo::exists(root + "/.git/pini-parallel-v1") ||
            find(m_data,"graphRuns",batch).isEmpty()) return true;
        QFile marker(root + "/.git/pini-parallel-v1");
        if (QFileInfo(marker).isSymLink() || !marker.open(QIODevice::ReadOnly) || marker.read(4096)!=root.toUtf8()) {
            error=QStringLiteral("独立工作树授权目录已变化，请重新确认。");
            return true;
        }
    } else if (prior["source"] != root) {
        error=QStringLiteral("独立工作树与原授权目录不匹配。");
        return true;
    }
    // 仓库写入不自动授予暂存、提交或汇总权限。
    if (settings.value("write").toInt()) {
        const auto binding=find(m_data,"bindings",task["binding"].toString());
        for (const auto cap : {"git.stage","git.commit","git.merge"}) {
            LocalAssignmentContext allowed;
            if (!context(binding["assignment"].toString(),binding["grant"].toString(),
                         task["workspace"].toString(),cap,&allowed,&error)) {
                if (error.isEmpty()) error=QStringLiteral("独立工作树需要暂存、提交和合并授权。");
                return true;
            }
        }
    }
    const auto key = task["dispatch"].toString() + (collect ? "/collect" : "/prepare");
    // 冲突等待显式解决，不重复派发或每秒创建新的 Git 进程。
    if (collect && prior["state"] == Conflict && !QFileInfo::exists(prior["conflict"].toString()+"/.git"))
        return false;
    if (collect && prior["state"] == Conflict &&
        QFileInfo(prior["manifest"].toString()).lastModified().toMSecsSinceEpoch() == prior["stamp"].toInteger())
        return false;
    if (m_treeJobs.contains(key)) return false;
    if (!m_treeResults.contains(key)) {
        if (m_treeJobs.size() >= 4) return false;
        QStringList args{collect ? "collect" : "prepare", root, batch, id};
        if (!collect) {
            args << (settings.value("write").toInt() ? "write" : "read");
            for (auto p : task["dependencies"].toArray()) {
                const auto upstream = find(m_data,"tasks",p.toString());
                if (upstream.value("parallel").toObject()["source"] == root)
                    args << p.toString();
            }
        }
        // 后台处理检出和汇总，下一轮调度重新确认任职、容量和会话权限。
        auto *process = new QProcess(this);
        m_treeJobs.insert(key);
        auto finish = [this,key,process](bool ok) {
            if (!m_treeJobs.remove(key)) return;
            auto result = QJsonDocument::fromJson(process->readAllStandardOutput()).object();
            if (!ok && !result.contains("error")) result = {{"error", QStringLiteral("独立工作树操作未完成，请检查 Git 和 Ruby。")}};
            m_treeResults.insert(key,result);
            process->deleteLater();
        };
        connect(process,&QProcess::finished,process,[finish](int code,QProcess::ExitStatus status){
            finish(code==0 && status==QProcess::NormalExit);
        });
        connect(process,&QProcess::errorOccurred,process,[finish](QProcess::ProcessError e){
            if (e==QProcess::FailedToStart) finish(false);
        });
        QTimer::singleShot(120000,process,[process]{if (process->state()!=QProcess::NotRunning) process->kill();});
        process->start("ruby",parallel::arguments(args));
        return false;
    }
    auto row = m_treeResults.take(key);
    error = row.value("error").toString();
    if (!error.isEmpty()) return true;
    const auto path = row["path"].toString();
    const auto state = row["state"].toInt();
    if (path.isEmpty() || QFileInfo(path).canonicalFilePath()!=path ||
        (!collect && state!=Prepared) || (collect && state!=Collected && state!=Conflict) ||
        (collect && prior["path"]!=path) || row["mode"]!=(settings.value("write").toInt() ? "write":"read")) {
        error=QStringLiteral("工作树状态或权限已变化，未继续派发。");
        return true;
    }
    row["source"]=root;
    auto copy=task;
    copy["parallel"]=row;
    if (!validParallelRecord(copy)) {
        error=QStringLiteral("独立工作树记录与本批次不一致。");
        return true;
    }
    task["parallel"]=row;
    if (state==Conflict) {
        task["state"]=int(TeamTaskState::Running);
        task["result"]=QStringLiteral("汇总冲突，已保留两份修改。请在独立目录解决后确认。");
        if (saveTask(task,find(m_data,"tasks",id)["state"].toInt())) {
            // 只阻塞本分支的依赖，释放已结束员工的并发名额。
            const auto it=m_leases.find(task["dispatch"].toString());
            if (it!=m_leases.end()) {
                m_arbiter.release(*it,&error);
                m_leases.erase(it);
            }
        }
        return false;
    }
    return true;
}
}
