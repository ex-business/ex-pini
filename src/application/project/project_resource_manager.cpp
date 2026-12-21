#include "project_resource_manager.h"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QUuid>

namespace exagent::resources {
namespace {
const QStringList folders{"requirements",
                          "design/prototypes",
                          "design/illustrations",
                          "design/brand",
                          "src",
                          "docs",
                          "deliveries",
                          "evidence"};

bool write(const QString &path, const QJsonObject &data) {
  QFile file(path);
  const auto bytes = QJsonDocument(data).toJson();
  return file.open(QIODevice::WriteOnly | QIODevice::NewOnly) &&
         file.write(bytes) == bytes.size() && file.flush();
}

QJsonObject read(const QString &path) {
  const QFileInfo info(path);
  QFile file(path);
  if (!info.isFile() || info.isSymLink() || !file.open(QIODevice::ReadOnly) ||
      file.size() > 65536)
    return {};
  return QJsonDocument::fromJson(file.read(65537)).object();
}

bool localContent(const QDir &root, const QString &name) {
  if (name == ".")
    return true;
  if (name.isEmpty() || name.startsWith('.') || name.contains('/') ||
      name.contains('\\') || name.contains(':') || name.contains(QChar::Null))
    return false;
  const QFileInfo child(root.filePath(name));
  return child.isDir() && !child.isSymLink() &&
         child.canonicalFilePath() == child.absoluteFilePath();
}

// 只探测预定义目录，避免打开项目时递归扫描依赖、历史版本和浏览器缓存。
QJsonObject inventory(const QDir &root, const QString &content) {
  const QDir base(content == "." ? root.absolutePath()
                                 : root.filePath(content));
  QJsonObject paths;
  for (const auto &name : {"requirements", "design", "brand", "src", "site",
                           "docs", "deliveries", "evidence"})
    if (localContent(base, name))
      paths[name] = name;
  return {{"version", 1}, {"content", content}, {"directories", paths}};
}

// 只登记按项目查询的引用，避免复制会过期的实际授权或员工配置。
QJsonObject references(const QString &project, const QString &workspace) {
  return {
      {"team",
       QJsonObject{{"version", 1},
                   {"method", "projects.context"},
                   {"params", QJsonObject{{"project", project}}},
                   {"fields", QJsonArray{"authorizedTeams", "binding"}}}},
      {"workflows",
       QJsonObject{{"version", 1},
                   {"method", "projects.context"},
                   {"params", QJsonObject{{"project", project}}},
                   {"fields", QJsonArray{"workflow", "binding", "templates"}}}},
      {"skills",
       QJsonObject{{"version", 1},
                   {"method", "skills.list"},
                   {"params", QJsonObject{{"project", project},
                                          {"workspace", workspace}}}}}};
}

// 元数据只提供定位信息，权限、成员、工作流版本和技能始终由当前宿主判定。
bool publish(const QDir &root, const Project &project, const QString &workspace,
             const QString &content) {
  QTemporaryDir temp(root.filePath(".pini-init-XXXXXX"));
  if (!temp.isValid())
    return false;
  QJsonObject identity{
      {"version", 1}, {"project", project.id}, {"workspace", workspace}};
  if (!write(temp.filePath("project.json"), identity) ||
      !write(temp.filePath("resources.json"), inventory(root, content)))
    return false;
  const auto refs = references(project.id, workspace);
  for (auto it = refs.begin(); it != refs.end(); ++it)
    if (!write(temp.filePath(it.key() + ".json"), it.value().toObject()))
      return false;
  // 在同一文件系统原子发布，已有 .pini 永不覆盖。
  if (!QDir().rename(temp.path(), root.filePath(".pini")))
    return false;
  temp.setAutoRemove(false);
  return true;
}
} // namespace

bool prepare(const ProjectCatalog &catalog, Project &project, QString *error) {
  const auto parent =
      QCoreApplication::applicationName() == "EX Agent Code"
          ? QDir::home().filePath("PiniWorkspaces")
          : QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
                "/workspaces";
  auto name = project.name;
  name.replace(QRegularExpression(R"([\p{C}\\/:*?"<>|]+)"), "-");
  name.remove(QRegularExpression(R"(^[-. ]+|[. ]+$)"));
  if (name.isEmpty() || name.toUtf8().size() > 180)
    name = "Project-" + project.id.left(8);
  *error = QStringLiteral("项目目录初始化失败，请检查工作区路径和写入权限。");
  if (QFileInfo(parent).isSymLink() || !QDir().mkpath(parent))
    return false;
  const QDir base(QFileInfo(parent).canonicalFilePath());
  if (base.path() == "." || !base.exists())
    return false;
  // 先完整初始化独立空目录，再发布。重名时不复用其他项目的源码或授权。
  QTemporaryDir temp(base.filePath(".new-XXXXXX"));
  if (!temp.isValid())
    return false;
  const QDir root(temp.path());
  for (const auto &folder : folders)
    if (!root.mkpath(folder))
      return false;
  const auto id = QUuid::createUuid().toString(QUuid::WithoutBraces);
  if (!publish(root, project, id, "."))
    return false;
  // 即使原目录已移走，旧绑定仍保留该路径。所有候选名都要避让已有登记，
  // 包括归档和已清理的工作区，以及大小写或 Unicode 规范化等价的路径。
  const auto occupied = [&catalog](const QString &path) {
    if (QFileInfo::exists(path) || QFileInfo(path).isSymLink())
      return true;
    const auto key =
        path.normalized(QString::NormalizationForm_C).toCaseFolded();
    for (const auto &entry : catalog.projects)
      for (const auto &binding : entry.workspaces)
        if (QDir::cleanPath(binding.path)
                .normalized(QString::NormalizationForm_C)
                .toCaseFolded() == key)
          return true;
    return false;
  };
  auto path = base.filePath(name);
  if (occupied(path)) {
    path += "-" + project.id.left(8);
    if (occupied(path))
      return false;
  }
  if (!QDir().rename(temp.path(), path))
    return false;
  temp.setAutoRemove(false);
  project.workspaces.append(
      WorkspaceBinding{id, QFileInfo(path).canonicalFilePath()});
  rememberLocation(project.workspaces.last());
  error->clear();
  return true;
}

QJsonObject describe(const Project &project, const WorkspaceBinding &workspace,
                     bool initialize, const QString &content, QString *error) {
  const QDir root(workspace.path);
  const QFileInfo meta(root.filePath(".pini"));
  if (workspace.state != WorkspaceState::Active || workspace.path.isEmpty() ||
      !root.exists() || root.canonicalPath() != workspace.path ||
      meta.isSymLink()) {
    *error = QStringLiteral("工作区或元数据目录已失效。");
    return {};
  }
  // 存量项目仅在显式请求时创建索引，不修改仓库目录或自动授予访问权。
  if (initialize && !meta.exists()) {
    if (!localContent(root, content)) {
      *error = QStringLiteral("资源目录须为工作区内的直接子目录。");
      return {};
    }
    if (!publish(root, project, workspace.id, content)) {
      *error = QStringLiteral("无法创建项目元数据，未覆盖原文件。");
      return {};
    }
  }
  const auto refs = references(project.id, workspace.id);
  // 本地文件可被编辑，不接受替换后的命令、参数或跨项目引用。
  for (auto it = refs.begin(); it != refs.end(); ++it) {
    if (read(root.filePath(".pini/" + it.key() + ".json")) !=
        it.value().toObject()) {
      *error = QStringLiteral("项目资源引用缺失或不匹配，请检查 .pini。");
      return {};
    }
  }
  const auto data = read(root.filePath(".pini/project.json"));
  const auto index = read(root.filePath(".pini/resources.json"));
  if (data["version"] != 1 || data["project"] != project.id ||
      data["workspace"] != workspace.id || index["version"] != 1 ||
      !localContent(root, index["content"].toString()) ||
      (initialize && index["content"] != content)) {
    *error = QStringLiteral("未初始化、索引损坏或项目归属冲突，请核对 .pini。");
    return {};
  }
  return {{"project", project.id},
          {"workspace", workspace.id},
          {"path", workspace.path},
          {"references", refs},
          {"resources", inventory(root, index["content"].toString())}};
}
} // namespace exagent::resources
