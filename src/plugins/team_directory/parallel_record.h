#pragma once
#include <QCryptographicHash>
#include <QDir>
#include <QJsonObject>
#include <QRegularExpression>
#include <QUuid>

namespace exagent::teams {
enum TreeState { Prepared = 1, Collected = 2, Conflict = 3 };

// 只接受由本机仓库和本批次唯一确定的路径，禁止信任账本中任意目录或 URL。
inline bool validParallelRecord(const QJsonObject &task) {
    const auto row = task.value("parallel").toObject();
    const auto source = row["source"].toString();
    const auto batch = task["workflow"].toString();
    const auto id = task["id"].toString();
    if (QUuid(batch).isNull() || QUuid(id).isNull() || !QDir::isAbsolutePath(source) ||
        (row["mode"]!="write" && row["mode"]!="read")) return false;
    const auto key = QCryptographicHash::hash((source+":"+batch).toUtf8(),QCryptographicHash::Sha256).toHex();
    const auto root = QDir::homePath()+"/.codex/worktrees/pini-"+QString::fromLatin1(key)+"/";
    static const QRegularExpression oid("^[a-f0-9]{40}([a-f0-9]{24})?$");
    if (row["path"]!=root+id || row["manifest"]!=root+"batch.json" || !oid.match(row["base"].toString()).hasMatch()) return false;
    if (row["state"]==Prepared) return true;
    if (row["state"]==Collected) return oid.match(row["commit"].toString()).hasMatch() &&
        (row["mode"]=="read" || row["candidate"]==root+"version-"+row["commit"].toString());
    const auto left=row["left"].toString(), right=row["right"].toString();
    return row["state"]==Conflict && oid.match(left).hasMatch() && oid.match(right).hasMatch() &&
        row["conflict"]==root+"merge-"+id+"-"+left+"-"+right;
}
}
