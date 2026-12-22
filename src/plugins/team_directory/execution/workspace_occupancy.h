#pragma once
#include <QDir>
#include <QFileInfo>
#include <QVariantMap>
#include <QJsonObject>
#include <QSet>
#ifdef Q_OS_UNIX
#include <sys/stat.h>
#endif

namespace exagent::teams {
// 每轮调度只索引在途目录。任务数增长时不为每个候选重新遍历历史任务和读取执行器配置。
class WorkspaceOccupancy {
    struct Scope {
        QString project, workspace, path, task, workflow;
        QSet<QString> ancestors;
        bool write = true;
    };
    QList<Scope> active;
    static QString directoryId(const QString &path) {
#ifdef Q_OS_UNIX
        struct stat info{};
        if (::stat(QFile::encodeName(path).constData(), &info) != 0 || !S_ISDIR(info.st_mode)) return {};
        return QString::number(info.st_dev) + ":" + QString::number(info.st_ino);
#else
        return QFileInfo(path).canonicalFilePath().toCaseFolded();
#endif
    }
  public:
    static Scope scope(const QJsonObject &task, const QVariantMap &settings) {
        Scope entry;
        entry.task = task["id"].toString();
        entry.workflow = task["workflow"].toString();
        entry.project = task["project"].toString();
        entry.workspace = task["workspace"].toString();
        entry.write = settings.value("write", 1).toInt() != 0;
        auto path = settings.value("executionCwd").toString();
        // 只对已分配的独立任务目录解除逻辑工作区互斥，物理目录重叠仍互斥。
        const auto tree = task.value("parallel").toObject();
        if (!tree.isEmpty()) {
            if (tree["source"] != path) return entry;
            path = tree["path"].toString();
            entry.workspace = path;
        }
        if (path.isEmpty() || !QDir::isAbsolutePath(path)) return entry;
        // 路径别名及大小写可能不同。比较实际目录身份和逐级父目录，无法识别时保守等待。
        while (true) {
            const auto id = directoryId(path);
            if (id.isEmpty()) { entry.path.clear(); break; }
            if (entry.path.isEmpty()) entry.path = id;
            entry.ancestors.insert(id);
            const auto parent = QFileInfo(path).absolutePath();
            if (path == parent) break;
            path = parent;
        }
        return entry;
    }
    void reserve(const Scope &entry) { active.append(entry); }
    bool conflicts(const Scope &candidate, QString *blocker) const {
        // 仅允许在当前批次显示阻塞来源，不能外泄其他项目的任务或目录。
        if (candidate.path.isEmpty()) return true;
        for (const auto &owner : active) {
            if (owner.path.isEmpty()) return true;
            if (!owner.write && !candidate.write) continue;
            if ((owner.workspace == candidate.workspace && owner.project == candidate.project) ||
                owner.ancestors.contains(candidate.path) || candidate.ancestors.contains(owner.path)) {
                if (candidate.project == owner.project && candidate.workflow == owner.workflow)
                    *blocker = owner.task;
                return true;
            }
        }
        return false;
    }
};
}
