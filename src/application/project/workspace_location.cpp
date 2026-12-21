#include "project_resource_manager.h"
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#ifdef Q_OS_MACOS
#include <CoreFoundation/CoreFoundation.h>
#include <sys/stat.h>
#endif

namespace exagent::resources {
#ifdef Q_OS_MACOS
// 目录身份只存到本机索引。工作区里的 .pini 可以复制，不能单独用来恢复授权。
QString directoryKey(const QString &path) {
  struct stat data {};
  if (lstat(QFile::encodeName(path).constData(), &data) ||
      !S_ISDIR(data.st_mode))
    return {};
  return QStringLiteral("%1-%2-%3")
      .arg(data.st_ino)
      .arg(data.st_birthtimespec.tv_sec)
      .arg(data.st_birthtimespec.tv_nsec);
}
#else
QString directoryKey(const QString &path) {
  const QFileInfo info(path);
  return info.isDir() && !info.isSymLink() && info.birthTime().isValid()
             ? path + ":" +
                   QString::number(info.birthTime().toMSecsSinceEpoch())
             : QString();
}
#endif
#ifdef Q_OS_MACOS
static QByteArray bookmark(const QString &path) {
  const auto bytes = QFile::encodeName(path);
  auto url = CFURLCreateFromFileSystemRepresentation(
      nullptr, reinterpret_cast<const UInt8 *>(bytes.constData()), bytes.size(),
      true);
  if (!url)
    return {};
  auto data = CFURLCreateBookmarkData(nullptr, url,
                                      0,
                                      nullptr, nullptr, nullptr);
  CFRelease(url);
  if (!data)
    return {};
  const QByteArray result(
      reinterpret_cast<const char *>(CFDataGetBytePtr(data)),
      CFDataGetLength(data));
  CFRelease(data);
  return result;
}
static QString resolve(const QByteArray &bytes) {
  if (bytes.isEmpty() || bytes.size() > 65536)
    return {};
  auto data =
      CFDataCreate(nullptr, reinterpret_cast<const UInt8 *>(bytes.constData()),
                   bytes.size());
  if (!data)
    return {};
  Boolean stale = false;
  auto url = CFURLCreateByResolvingBookmarkData(
      nullptr, data,
      kCFURLBookmarkResolutionWithoutUIMask |
          kCFURLBookmarkResolutionWithoutMountingMask,
      nullptr, nullptr, &stale, nullptr);
  CFRelease(data);
  if (!url)
    return {};
  UInt8 buffer[PATH_MAX];
  const bool ok =
      CFURLGetFileSystemRepresentation(url, true, buffer, sizeof buffer);
  CFRelease(url);
  return ok ? QFile::decodeName(reinterpret_cast<const char *>(buffer))
            : QString();
}
#endif

// 新建与显式初始化成功时立即登记书签，即使随后退出并移动也可恢复。
bool rememberLocation(WorkspaceBinding &w) {
#ifdef Q_OS_MACOS
  if (!w.location.isEmpty() || w.state != WorkspaceState::Active ||
      !w.launch.isEmpty() || !w.branch.isEmpty())
    return false;
  const auto key = directoryKey(w.path);
  const auto data = bookmark(w.path);
  if (key.isEmpty() || data.isEmpty())
    return false;
  w.location = {{"identity", key},
                {"bookmark", QString::fromLatin1(data.toBase64())}};
  return true;
#else
  Q_UNUSED(w);
  return false;
#endif
}
bool restoreLocations(ProjectCatalog &catalog) {
#ifdef Q_OS_MACOS
  bool changed = false;
  for (auto &project : catalog.projects) {
    if (project.id == ProjectCatalog::inboxId() ||
        project.kind() != ProjectKind::Normal || !project.groupId().isEmpty())
      continue;
    for (auto &w : project.workspaces) {
      if (w.state != WorkspaceState::Active || !w.launch.isEmpty() ||
          !w.branch.isEmpty())
        continue;
      const QFileInfo old(w.path);
      QString error;
      if (old.exists() || old.isSymLink()) {
        if (!w.location.isEmpty() ||
            !QFileInfo::exists(w.path + "/.pini/project.json") ||
            describe(project, w, false, {}, &error).isEmpty())
          continue;
        if (rememberLocation(w))
          changed = true;
        continue;
      }
      const auto path = resolve(
          QByteArray::fromBase64(w.location.value("bookmark").toByteArray()));
      if (path.isEmpty() || directoryKey(path).isEmpty() ||
          directoryKey(path) != w.location.value("identity").toString())
        continue;
      // 仅恢复同一目录的移动。路径冲突、元数据错配及归档目录都不接管。
      bool occupied = false;
      for (const auto &other : catalog.projects)
        for (const auto &binding : other.workspaces)
          if (binding.path.normalized(QString::NormalizationForm_C)
                  .compare(path.normalized(QString::NormalizationForm_C),
                           Qt::CaseInsensitive) == 0)
            occupied = true;
      if (occupied)
        continue;
      auto candidate = w;
      candidate.path = path;
      if (describe(project, candidate, false, {}, &error).isEmpty())
        continue;
      w.path = path;
      const auto data = bookmark(path);
      if (!data.isEmpty())
        w.location["bookmark"] = QString::fromLatin1(data.toBase64());
      changed = true;
    }
  }
  return changed;
#else
  Q_UNUSED(catalog);
  return false;
#endif
}
} // namespace exagent::resources
