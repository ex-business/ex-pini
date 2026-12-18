#pragma once

#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <memory>
#ifdef Q_OS_MACOS
#include <QTemporaryDir>
#include <cerrno>
#include <cstdio>
#include <fcntl.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace exagent {

// 只记住本进程成功写出或逐字节核对过的前缀，不从磁盘读入外部提供的偏移。
struct SessionSnapshot {
    struct Row { QString text; QByteArray fields; qint64 end; };
    QList<Row> rows;
#ifdef Q_OS_MACOS
    QString path;
    struct stat identity{};
    static bool matches(int fd, const struct stat &saved)
    {
        struct stat now{};
        return ::fstat(fd, &now) == 0 && now.st_dev == saved.st_dev && now.st_ino == saved.st_ino
            && now.st_size == saved.st_size && now.st_gen == saved.st_gen
            && now.st_mtimespec.tv_sec == saved.st_mtimespec.tv_sec && now.st_mtimespec.tv_nsec == saved.st_mtimespec.tv_nsec
            && now.st_ctimespec.tv_sec == saved.st_ctimespec.tv_sec && now.st_ctimespec.tv_nsec == saved.st_ctimespec.tv_nsec;
    }
#endif
};

class SessionSnapshotFile {
public:
    explicit SessionSnapshotFile(const QString &path) : m_save(path) {}

    bool open(const SessionSnapshot *source)
    {
        // QSaveFile 会解析符号链接，任何路径都必须先排除链接和特殊文件。
        if (!safeTarget()) {
            m_error = QStringLiteral("会话快照路径不可用，已保留原文件");
            return false;
        }
#ifdef Q_OS_MACOS
        if (source && clonePrevious(*source)) return true;
#else
        Q_UNUSED(source)
#endif
        m_save.setDirectWriteFallback(false);
        if (!m_save.open(QIODevice::WriteOnly)) return false;
        return m_save.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    }

    bool cloned() const { return m_file != &m_save; }
    qint64 position() const { return m_file->pos(); }
    bool seek(qint64 offset) { return cloned() && m_file->seek(offset); }
    bool append(QByteArrayView bytes) { return m_file->write(bytes.data(), bytes.size()) == bytes.size(); }

    bool commit()
    {
#ifdef Q_OS_MACOS
        if (!m_file->flush() || ::fstat(m_file->handle(), &m_written) != 0) return false;
        if (cloned()) {
            // 只在同目录的私有临时副本上修改。长度缩短也须截掉旧尾部，刷盘后原子替换。
            const auto end = position();
            if (end < 0 || (m_written.st_size != end && !m_clone.resize(end))
                || ::fsync(m_clone.handle()) != 0) return false;
            m_clone.close();
            if (m_clone.error() != QFileDevice::NoError || !safeTarget()
                || ::rename(QFile::encodeName(m_clone.fileName()).constData(),
                            QFile::encodeName(m_save.fileName()).constData()) != 0) {
                m_error = QStringLiteral("无法提交会话快照，已保留原文件");
                return false;
            }
            return true;
        }
#endif
        return m_save.commit();
    }

    bool remember(SessionSnapshot &snapshot) const
    {
#ifdef Q_OS_MACOS
        snapshot.path = m_save.fileName();
        auto &id = snapshot.identity;
        return ::lstat(QFile::encodeName(snapshot.path).constData(), &id) == 0
            && S_ISREG(id.st_mode) && id.st_uid == ::geteuid() && (id.st_mode & 0777) == 0600
            && id.st_size >= 4 * 1024 * 1024 && id.st_dev == m_written.st_dev && id.st_ino == m_written.st_ino;
#else
        Q_UNUSED(snapshot)
        return false;
#endif
    }

    QString errorString() const { return m_error.isEmpty() ? m_file->errorString() : m_error; }

private:
    bool safeTarget() const
    {
#ifdef Q_OS_MACOS
        struct stat info{};
        if (::lstat(QFile::encodeName(m_save.fileName()).constData(), &info) != 0) return errno == ENOENT;
        return S_ISREG(info.st_mode);
#else
        const QFileInfo info(m_save.fileName());
        return !info.isSymLink() && (!info.exists() || info.isFile());
#endif
    }

#ifdef Q_OS_MACOS
    bool clonePrevious(const SessionSnapshot &source)
    {
        // 只复用同一项目会话上次写出的文件。换卷、替换、外部修改或不支持克隆时完整重写。
        if (source.path == m_save.fileName() || source.rows.isEmpty()
            || QFileInfo(source.path).path() != QFileInfo(m_save.fileName()).path()) return false;
        const int fd = ::open(QFile::encodeName(source.path).constData(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) return false;
        m_dir = std::make_unique<QTemporaryDir>(m_save.fileName() + ".save-XXXXXX");
        const QString copy = m_dir->isValid() ? m_dir->filePath("snapshot") : QString{};
        const bool ok = !copy.isEmpty() && SessionSnapshot::matches(fd, source.identity)
            && ::fclonefileat(fd, AT_FDCWD, QFile::encodeName(copy).constData(), CLONE_NOOWNERCOPY) == 0
            && SessionSnapshot::matches(fd, source.identity);
        ::close(fd);
        if (!ok) return false;
        m_clone.setFileName(copy);
        if (!m_clone.open(QIODevice::ReadWrite | QIODevice::ExistingOnly)
            || m_clone.size() != source.identity.st_size
            || !m_clone.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner)) return false;
        m_file = &m_clone;
        return true;
    }

    struct stat m_written{};
    std::unique_ptr<QTemporaryDir> m_dir;
    QFile m_clone;
#endif
    QSaveFile m_save;
    QFileDevice *m_file = &m_save;
    QString m_error;
};
} // namespace exagent
