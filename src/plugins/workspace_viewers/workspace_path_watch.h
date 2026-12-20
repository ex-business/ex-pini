#pragma once
#include <QSet>
#include <QFile>
#include <QFileSystemWatcher>
#include <QDateTime>
#include <QFileInfo>
#include <QTimer>
#include <QHash>
#include <QSocketNotifier>
#include <functional>
#include <tuple>
#ifdef Q_OS_MACOS
#include <fcntl.h>
#include <sys/event.h>
#include <unistd.h>
#endif

namespace exagent {
// macOS 每次增删目录监听都可能同步等待 FSEvents 服务。只监听当前文档和
// 直接父目录，使用本地 vnode 事件，读取、权限校验与冲突处理仍由原宿主负责。
class WorkspacePathWatch final : public QObject {
public:
    std::function<void()> changed;
    WorkspacePathWatch() {
#ifdef Q_OS_MACOS
        // 描述符不足时按元数据变化通知，不退回可能阻塞主线程的 FSEvents。
        connect(&poll, &QTimer::timeout, this, [this] {
            bool dirty = false;
            for (auto it = snapshots.begin(); it != snapshots.end(); ++it) {
                const auto next = stamp(it.key());
                if (next != it.value()) { it.value() = next; dirty = true; }
            }
            if (dirty && changed) changed();
        });
#else
        const auto notify = [this] { if (changed) changed(); };
        connect(&fallback, &QFileSystemWatcher::fileChanged, this, notify);
        connect(&fallback, &QFileSystemWatcher::directoryChanged, this, notify);
#endif
    }
    ~WorkspacePathWatch() override {
#ifdef Q_OS_MACOS
        delete notifier;
        for (int fd : descriptors) ::close(fd);
        if (queue >= 0) ::close(queue);
#endif
    }
    void sync(const QSet<QString> &paths) {
        auto pending = paths;
#ifdef Q_OS_MACOS
        for (auto it = descriptors.begin(); it != descriptors.end();) {
            if (pending.remove(it.key())) {
                ++it;
            } else {
                ::close(it.value());
                it = descriptors.erase(it);
            }
        }
        snapshots.clear();
        for (const auto &path : pending)
            if (!subscribe(path)) snapshots.insert(path, stamp(path));
        if (snapshots.isEmpty()) poll.stop();
        else if (!poll.isActive()) poll.start(1000);
#else
        QStringList retired;
        for (const auto &path : fallback.files() + fallback.directories())
            if (!pending.remove(path)) retired.append(path);
        if (!retired.isEmpty()) fallback.removePaths(retired);
        if (!pending.isEmpty()) fallback.addPaths(pending.values());
#endif
    }
private:
#ifndef Q_OS_MACOS
    QFileSystemWatcher fallback;
#else
    using Stamp = std::tuple<bool, qint64, QDateTime, QDateTime>;
    static Stamp stamp(const QString &path) {
        QFileInfo file(path);
        return {file.exists(), file.size(), file.lastModified(), file.metadataChangeTime()};
    }
    QHash<QString, Stamp> snapshots;
    QTimer poll;
    int queue = -1;
    QSocketNotifier *notifier = nullptr;
    QHash<QString,int> descriptors;
    bool subscribe(const QString &path) {
        if (queue < 0) {
            queue = ::kqueue();
            if (queue < 0) return false;
            ::fcntl(queue, F_SETFD, FD_CLOEXEC);
            notifier = new QSocketNotifier(queue, QSocketNotifier::Read, this);
            connect(notifier, &QSocketNotifier::activated, this, [this] { drain(); });
        }
        const int fd = ::open(QFile::encodeName(path).constData(), O_EVTONLY | O_CLOEXEC | O_NOFOLLOW);
        if (fd < 0) return false;
        struct kevent event;
        EV_SET(&event, fd, EVFILT_VNODE, EV_ADD | EV_CLEAR,
               NOTE_WRITE | NOTE_EXTEND | NOTE_ATTRIB | NOTE_DELETE | NOTE_RENAME | NOTE_REVOKE, 0, nullptr);
        if (::kevent(queue, &event, 1, nullptr, 0, nullptr) < 0) {
            ::close(fd);
            return false;
        }
        descriptors.insert(path, fd);
        return true;
    }
    void drain() {
        struct kevent events[32];
        const timespec now{};
        const int count = ::kevent(queue, nullptr, 0, events, 32, &now);
        for (int i = 0; i < count; ++i) {
            // 原子保存会替换 inode。移除失效句柄，父目录通知后按原路径重新登记。
            if (!(events[i].fflags & (NOTE_DELETE | NOTE_RENAME | NOTE_REVOKE))) continue;
            const auto path = descriptors.key(int(events[i].ident));
            if (!path.isEmpty()) ::close(descriptors.take(path));
        }
        if (count > 0 && changed) changed();
    }
#endif
};
}
