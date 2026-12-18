#pragma once

#include "session_snapshot_file.h"

#ifdef Q_OS_MACOS
namespace exagent {

// 预热只读打开原槽，按当前编码器生成的顺序核对，不修改文件，也不解析自定义 JSON。
class SessionSnapshotReader {
public:
    bool open(const QString &path, SessionSnapshot &snapshot)
    {
        const int fd = ::open(QFile::encodeName(path).constData(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) return false;
        if (!m_file.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
            ::close(fd);
            return false;
        }
        snapshot.path = path;
        auto &id = snapshot.identity;
        return ::fstat(fd, &id) == 0 && S_ISREG(id.st_mode) && id.st_uid == ::geteuid()
            && (id.st_mode & 0777) == 0600 && id.st_size >= 4 * 1024 * 1024;
    }

    bool consume(QByteArrayView expected)
    {
        while (!expected.isEmpty()) {
            const qsizetype n = qMin<qsizetype>(expected.size(), 64 * 1024);
            if (m_file.read(n) != expected.first(n)) return false;
            expected = expected.sliced(n);
        }
        return true;
    }

    qint64 position() const { return m_file.pos(); }
    bool unchanged(const SessionSnapshot &snapshot) const
    {
        return SessionSnapshot::matches(m_file.handle(), snapshot.identity);
    }

private:
    QFile m_file;
};
} // namespace exagent
#endif
