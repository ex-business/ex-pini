#include "remote_workspace.h"
#include "remote_peer.h"
#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUuid>
namespace exagent::ssh {
namespace {
QString digest(const QByteArray &b) {
  return QString::fromLatin1(
      QCryptographicHash::hash(b, QCryptographicHash::Sha256).toHex());
}
QString quote(QString s) {
  s.replace('\'', "'\\''");
  return "'" + s + "'";
}
bool write(const QString &path, const QByteArray &b) {
  const auto root =
      QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
  if (!path.startsWith(root + "/ssh/") || QFileInfo(path).isSymLink())
    return false;
  auto directory = root;
  const auto parts =
      QDir(root).relativeFilePath(QFileInfo(path).absolutePath()).split('/');
  // 缓存和配对资料均留在私有目录，拒绝中间目录符号链接。
  for (const auto &part : parts) {
    if (part.isEmpty() || part == "." || part == "..")
      return false;
    directory += '/' + part;
    if (QFileInfo(directory).isSymLink() || !QDir().mkpath(directory) ||
        !QFile::setPermissions(directory, QFile::ReadOwner | QFile::WriteOwner |
                                              QFile::ExeOwner))
      return false;
  }
  QSaveFile f(path);
  f.setDirectWriteFallback(false);
  return f.open(QIODevice::WriteOnly) &&
         f.setPermissions(QFile::ReadOwner | QFile::WriteOwner) &&
         f.write(b) == b.size() && f.commit();
}
bool read(const QString &path, QByteArray *bytes) {
  QFile f(path);
  if (QFileInfo(path).isSymLink() || !QFileInfo(path).isFile() ||
      !f.open(QIODevice::ReadOnly) || f.size() > 131072)
    return false;
  *bytes = f.read(131073);
  return f.error() == QFile::NoError && bytes->size() <= 131072;
}
} // namespace
RemoteWorkspace::RemoteWorkspace(control::Host &host, Service &ssh)
    : QObject(&ssh), m_host(host), m_ssh(ssh) {
  m_path = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) +
           "/ssh/remote.json";
  m_data = {{"version", 1}, {"pairs", QJsonArray{}}, {"files", QJsonObject{}}};
  QFile f(m_path);
  if (f.exists() || QFileInfo(f).isSymLink()) {
    if (QFileInfo(f).isSymLink() || !f.open(QIODevice::ReadOnly) ||
        f.size() > 4 * 1024 * 1024)
      m_valid = false;
    else {
      m_data = QJsonDocument::fromJson(f.readAll()).object();
      m_valid = m_data["version"] == 1 && m_data["pairs"].isArray() &&
                m_data["files"].isObject();
    }
  }
  const QRegularExpression hex("^[0-9a-f]{64}$");
  QSet<QString> pairIds;
  if (m_data["pairs"].toArray().size() > 128)
    m_valid = false;
  for (auto value : m_data["pairs"].toArray()) {
    const auto row = value.toObject();
    const auto id = row["id"].toString();
    if (QUuid(id).isNull() || pairIds.contains(id) ||
        QUuid(row["grant"].toString()).isNull() ||
        QUuid(row["session"].toString()).isNull() ||
        !hex.match(row["secret"].toString()).hasMatch() ||
        m_ssh.profile(row["host"].toString()).isEmpty() ||
        !row["program"].toString().startsWith('/') ||
        !row["endpoint"].toString().startsWith('/'))
      m_valid = false;
    pairIds.insert(id);
    if (row.contains("pending")) {
      auto pending = row["pending"].toObject();
      if (QUuid(pending["request"].toString()).isNull() ||
          pending["prompt"].toString().trimmed().isEmpty() ||
          pending["prompt"].toString().size() > 32768)
        m_valid = false;
    }
  }
  const auto files = m_data["files"].toObject();
  for (auto it = files.begin(); it != files.end(); ++it) {
    auto row = it.value().toObject();
    auto name = row["file"].toString();
    auto workspace = row["workspace"].toString();
    auto expected = QFileInfo(m_path).absolutePath() + "/files/" + it.key() +
                    '/' + QFileInfo(name).fileName();
    if (!hex.match(it.key()).hasMatch() ||
        !hex.match(row["version"].toString()).hasMatch() ||
        it.key() != digest((workspace + '\n' + name).toUtf8()) ||
        row["mirror"] != expected ||
        m_ssh.workspaceProfile(workspace).isEmpty())
      m_valid = false;
  }
  new RemotePeer(host);
  const QList<QPair<QString, QSet<QString>>> methods{
      {"terminal", {"workspace"}},
      {"file-open", {"workspace", "file"}},
      {"file-sync", {"workspace", "file"}},
      {"file-compare", {"workspace", "file"}},
      {"file-rebase", {"workspace", "file", "version"}},
      {"pairs", {}},
      {"pair-probe", {"host", "program", "endpoint"}},
      {"pair-create",
       {"host", "program", "endpoint", "expected", "session", "name"}},
      {"pair-call",
       {"pair", "action", "request", "prompt", "run", "token", "allow",
        "before", "message", "revision", "offset"}}};
  for (auto m : methods)
    host.add("ssh." + m.first, m.second,
             [this, a = m.first](const QJsonObject &p, QString *e) {
               return execute(a, p, e);
             });
}
// 编辑缓冲及草稿只有桌面持有。迟到的保存通知不能同步到另一份远程文件。
void RemoteWorkspace::editorState(const QString &path,int state,bool saved) {
  if (path.isEmpty() || path!=m_mirror || state<EditorDocument::Clean || state>EditorDocument::Conflict) return;
  m_editorState=state;
  if (!saved || state!=EditorDocument::Clean) return;
  QString error;
  execute("file-sync", {{"workspace", documentWorkspace()}, {"file", documentFile()}}, &error);
  if (!error.isEmpty()) {
    m_detail=error;
    emit changed();
  }
}
QVariantMap RemoteWorkspace::operate(const QString &a, const QVariantMap &p) {
  QString e;
  auto r = m_host.invoke("ssh." + a, QJsonObject::fromVariantMap(p), &e);
  return e.isEmpty() ? QVariantMap{{"ok", true}, {"result", r.toVariantMap()}}
                     : QVariantMap{{"ok", false}, {"error", e}};
}
bool RemoteWorkspace::save(const QJsonObject &v, QString *e) {
  auto b = QJsonDocument(v).toJson(QJsonDocument::Compact);
  if (!m_valid || b.size() > 4 * 1024 * 1024 || !write(m_path, b)) {
    *e = QStringLiteral("远程工作区记录保存失败，原资料保留。");
    return false;
  }
  m_data = v;
  return true;
}
QJsonObject RemoteWorkspace::pair(const QString &id) const {
  for (auto v : m_data["pairs"].toArray())
    if (v.toObject()["id"] == id)
      return v.toObject();
  return {};
}
QJsonObject RemoteWorkspace::execute(const QString &a, const QJsonObject &p,
                                     QString *e) {
  if (!m_valid) {
    *e = QStringLiteral("远程工作区记录无效，已停止操作。");
    return {};
  }
  if (a == "file-sync" || a == "file-compare" || a == "file-rebase") {
    if (m_mirror.isEmpty() || p["workspace"] != documentWorkspace() ||
        p["file"] != documentFile()) {
      *e = QStringLiteral("远程文档目标已变化，请重新打开目标文件。");
      return {};
    }
  }
  if (a == "pairs") {
    QJsonArray out;
    for (auto v : m_data["pairs"].toArray()) {
      auto x = v.toObject();
      x.remove("secret");
      out.append(x);
    }
    return {{"items", out}};
  }
  if (a == "pair-probe" || a == "pair-create" || a == "pair-call") {
    auto binding = a == "pair-call" ? pair(p["pair"].toString()) : p;
    auto h = m_ssh.profile(binding["host"].toString());
    if (h.isEmpty() || !binding["program"].toString().startsWith('/') ||
        !binding["endpoint"].toString().startsWith('/')) {
      *e = QStringLiteral("远程主机、EX程序或控制端点无效。");
      return {};
    }
    QJsonObject params;
    if (a == "pair-call") {
      if (!QStringList{"snapshot", "text", "send", "approve", "stop", "revoke"}
               .contains(p["action"].toString())) {
        *e = QStringLiteral("远程聊天操作无效。");
        return {};
      }
      params = p;
      params.remove("pair");
      params["grant"] = binding["grant"];
      params["secret"] = binding["secret"];
      params["expected"] = binding["server"];
      if (params["action"] == "send") {
        auto pending = binding["pending"].toObject();
        const auto prompt = params["prompt"].toString();
        if (prompt.trimmed().isEmpty() || prompt.size() > 32768 ||
            prompt.contains(QChar::Null)) {
          *e = QStringLiteral("远程消息无效。");
          return {};
        }
        if (!pending.isEmpty()) {
          if (pending["prompt"] != params["prompt"] ||
              (params.contains("request") &&
               pending["request"] != params["request"])) {
            *e = QStringLiteral("上一条发送结果尚未核对，请先恢复原请求。");
            return {};
          }
          params["request"] = pending["request"];
        } else {
          if (!params.contains("request"))
            params["request"] =
                QUuid::createUuid().toString(QUuid::WithoutBraces);
          if (QUuid(params["request"].toString()).isNull()) {
            *e = QStringLiteral("消息标识无效。");
            return {};
          }
          // 客户端先落盘再传输；切换配对或重启后仍复用同一幂等请求。
          binding["pending"] = QJsonObject{{"request", params["request"]},
                                           {"prompt", params["prompt"]}};
          auto next = m_data;
          auto pairs = next["pairs"].toArray();
          for (int i = 0; i < pairs.size(); ++i)
            if (pairs[i].toObject()["id"] == binding["id"])
              pairs[i] = binding;
          next["pairs"] = pairs;
          if (!save(next, e))
            return {};
        }
      }
    } else {
      params = {{"action", a == "pair-probe" ? "probe" : "pair"},
                {"expected", p["expected"]},
                {"session", p["session"]}};
    }
    if (a == "pair-create" && (m_data["pairs"].toArray().size() >= 128 ||
                               p["name"].toString().trimmed().isEmpty() ||
                               p["name"].toString().size() > 80)) {
      *e = QStringLiteral("配对名称无效或容量已满。");
      return {};
    }
    auto key = m_ssh.callRemote(
        h,
        {{"action", "peer"},
         {"program", binding["program"]},
         {"endpoint", binding["endpoint"]},
         {"params", params}},
        [this, a, binding, params](const QJsonObject &r, QString &error) {
          if (!error.isEmpty())
            return;
          if (a == "pair-call" && params["action"] == "send" &&
              (r["state"] == 1 || r["state"] == 2)) {
            auto next = m_data;
            auto pairs = next["pairs"].toArray();
            for (int i = 0; i < pairs.size(); ++i) {
              auto row = pairs[i].toObject();
              if (row["id"] == binding["id"] &&
                  row["pending"].toObject()["request"] == params["request"]) {
                row.remove("pending");
                pairs[i] = row;
              }
            }
            next["pairs"] = pairs;
            if (!save(next, &error))
              return;
          }
          if (a == "pair-create") {
            if (r["server"] != binding["expected"] ||
                r["session"] != binding["session"] ||
                QUuid(r["id"].toString()).isNull() ||
                r["secret"].toString().size() != 64) {
              error = QStringLiteral("配对响应身份不匹配。");
              return;
            }
            auto item = binding;
            item.remove("expected");
            item["id"] = QUuid::createUuid().toString(QUuid::WithoutBraces);
            item["grant"] = r["id"];
            item["secret"] = r["secret"];
            item["server"] = r["server"];
            auto next = m_data;
            auto rows = next["pairs"].toArray();
            rows.append(item);
            next["pairs"] = rows;
            save(next, &error);
          }
        },
        e);
    return key.isEmpty() ? QJsonObject{}
                         : QJsonObject{{"request", key},
                                       {"messageRequest", params["request"]}};
  }
  if (a == "terminal") {
    const auto w = m_ssh.workspaceProfile(p["workspace"].toString()),
               h = m_ssh.profile(w["host"].toString());
    if (w["state"] != 1 || h.isEmpty()) {
      *e = QStringLiteral("远程工作区未就绪。");
      return {};
    }
    if (w["path"].toString().contains('\n') ||
        h["config"].toString().contains('\n') ||
        h["alias"].toString().contains('\n')) {
      *e = QStringLiteral("终端路径不支持换行符。");
      return {};
    }
    QStringList args;
    if (!h["config"].toString().isEmpty())
      args << "-F" << h["config"].toString();
    args << "-tt"
         << "-o"
         << "BatchMode=yes"
         << "-o"
         << "StrictHostKeyChecking=yes"
         << "-o"
         << "ForwardAgent=no"
         << "-o"
         << "ClearAllForwardings=yes"
         << "-o"
         << "ControlMaster=no"
         << "-o"
         << "ControlPath=none" << h["alias"].toString();
    // 双层PTY：本机既有终端接管SSH，窗口尺寸由OpenSSH传播给远端PTY。
    args << ("cd -- " + quote(w["path"].toString()) + " && exec /bin/sh -l");
    return {{"program", QStandardPaths::findExecutable("ssh")},
            {"arguments", args.join('\n')},
            {"name", QStringLiteral("SSH · ") + h["name"].toString()}};
  }
  if (a == "file-open") {
    if (m_fileBusy ||
        (!m_mirror.isEmpty() && m_editorState != EditorDocument::Clean)) {
      *e = QStringLiteral("请先保存当前草稿并等待同步结束。");
      return {};
    }
    const auto w = m_ssh.workspaceProfile(p["workspace"].toString());
    const auto name = p["file"].toString();
    if (w["state"] != 1 || name.isEmpty() || name.startsWith('/') ||
        name.size() > 4096) {
      *e = QStringLiteral("请选择已就绪工作区和相对文件路径。");
      return {};
    }
    m_fileBusy = true;
    auto key = m_ssh.callRemote(
        m_ssh.profile(w["host"].toString()),
        {{"action", "file.read"}, {"path", w["path"]}, {"file", name}},
        [this, w, name](const QJsonObject &r, QString &error) {
          m_fileBusy = false;
          if(error.isEmpty()&&!m_mirror.isEmpty()&&m_editorState!=EditorDocument::Clean)error=QStringLiteral("等待远端期间本地内容已修改，保留当前草稿，请保存后重新读取。");
          if (error.isEmpty()) {
            const auto content =
                QByteArray::fromBase64(r["content"].toString().toLatin1());
            const auto version = r["version"].toString();
            if (content.size() > 131072 || digest(content) != version) {
              error = QStringLiteral("远程文件内容摘要不一致。");
              return;
            }
            const auto id = digest((w["id"].toString() + '\n' + name).toUtf8());
            auto files = m_data["files"].toObject();
            auto item = files[id].toObject();
            const auto mirror = QFileInfo(m_path).absolutePath() + "/files/" +
                                id + '/' + QFileInfo(name).fileName();
            QByteArray local;
            if (QFileInfo::exists(mirror) && !read(mirror, &local)) {
              error = QStringLiteral("本地缓存不可读取，已停止覆盖。");
              return;
            }
            if (item.isEmpty() || !QFileInfo::exists(mirror) ||
                digest(local) == item["version"]) {
              if (!write(mirror, content)) {
                error = QStringLiteral("本地远程文件缓存无法保存。");
                return;
              }
              item = {{"workspace", w["id"]},
                      {"file", name},
                      {"version", version},
                      {"mirror", mirror}};
              files[id] = item;
              auto next = m_data;
              next["files"] = files;
              if (!save(next, &error))
                return;
            }
            if (!read(mirror, &local)) {
              error = QStringLiteral("本地文件缓存读取失败。");
              return;
            }
            m_mirror = mirror;
            m_editorState = EditorDocument::hasDraft(mirror) ? EditorDocument::Modified : EditorDocument::Clean;
            m_fileKey = id;
            m_remoteVersion.clear();
            m_remoteText.clear();
            m_detail =
                item["version"] == version
                    ? QStringLiteral("已读取远程文件；保存将按版本同步。")
                    : QStringLiteral(
                          "远端已变化，本地内容保留；同步会检查冲突。");
          } else
            m_detail = error;
          emit changed();
        },
        e);
    if (key.isEmpty())
      m_fileBusy = false;
    return key.isEmpty() ? QJsonObject{} : QJsonObject{{"request", key}};
  }
  if (a == "file-compare") {
    if (m_fileBusy || m_mirror.isEmpty()) {
      *e = QStringLiteral("请先打开文件并等待当前请求结束。");
      return {};
    }
    const auto item = m_data["files"].toObject()[m_fileKey].toObject(),
               w = m_ssh.workspaceProfile(item["workspace"].toString());
    m_remoteVersion.clear();
    m_remoteText.clear();
    m_fileBusy = true;
    auto key = m_ssh.callRemote(
        m_ssh.profile(w["host"].toString()),
        {{"action", "file.read"}, {"path", w["path"]}, {"file", item["file"]}},
        [this](const QJsonObject &r, QString &error) {
          m_fileBusy = false;
          if (error.isEmpty()) {
            auto bytes =
                QByteArray::fromBase64(r["content"].toString().toLatin1());
            if (bytes.size() > 131072 || digest(bytes) != r["version"]) {
              error = QStringLiteral("远端对照内容校验失败。");
            } else {
              m_remoteText = QString::fromUtf8(bytes);
              m_remoteVersion = r["version"].toString();
              m_detail = QStringLiteral("远端内容仅供对照。请在编辑器合并并保存"
                                        "，再确认按此版本同步。");
            }
          }
          if (!error.isEmpty())
            m_detail = error;
          emit changed();
        },
        e);
    if (key.isEmpty())
      m_fileBusy = false;
    return key.isEmpty() ? QJsonObject{} : QJsonObject{{"request", key}};
  }
  if (a == "file-rebase") {
    if (m_fileBusy || m_mirror.isEmpty() ||
        m_editorState != EditorDocument::Clean ||
        m_remoteVersion.isEmpty() || p["version"] != m_remoteVersion) {
      *e = QStringLiteral("请先读取远端对照内容，合并并保存本地文件。");
      return {};
    }
    // 只有用户看过这一版并明确确认合并，才更新比较基线；远端再次变化仍会拒绝覆盖。
    auto next = m_data;
    auto files = next["files"].toObject();
    auto item = files[m_fileKey].toObject();
    item["version"] = m_remoteVersion;
    files[m_fileKey] = item;
    next["files"] = files;
    if (!save(next, e))
      return {};
    m_remoteVersion.clear();
    m_remoteText.clear();
    emit changed();
    return execute(
        "file-sync",
        {{"workspace", documentWorkspace()}, {"file", documentFile()}}, e);
  }
  if (a == "file-sync") {
    if (m_fileBusy || m_mirror.isEmpty() ||
        m_editorState != EditorDocument::Clean) {
      *e = QStringLiteral("请先保存本地草稿并等待当前请求结束。");
      return {};
    }
    const auto id = m_fileKey;
    const auto item = m_data["files"].toObject()[id].toObject(),
               w = m_ssh.workspaceProfile(item["workspace"].toString());
    QByteArray bytes;
    if (w.isEmpty() || !read(item["mirror"].toString(), &bytes)) {
      *e = QStringLiteral("远程同步记录不可用。");
      return {};
    }
    m_fileBusy = true;
    const auto key = m_ssh.callRemote(
        m_ssh.profile(w["host"].toString()),
        {{"action", "file.write"},
         {"path", w["path"]},
         {"file", item["file"]},
         {"version", item["version"]},
         {"content", QString::fromLatin1(bytes.toBase64())}},
        [this, id, bytes](const QJsonObject &r, QString &error) {
          m_fileBusy = false;
          if (error.isEmpty() && r["state"] == 0 &&
              r["version"] == digest(bytes)) {
            auto next = m_data;
            auto files = next["files"].toObject();
            auto item = files[id].toObject();
            item["version"] = r["version"];
            files[id] = item;
            next["files"] = files;
            if (save(next, &error))
              m_detail = QStringLiteral("已同步到远端。");
          } else if (error.isEmpty())
            m_detail = QStringLiteral(
                "远端冲突，未覆盖；本地修改已保留，请合并后重试。");
          if (!error.isEmpty())
            m_detail = error;
          emit changed();
        },
        e);
    if (key.isEmpty())
      m_fileBusy = false;
    return key.isEmpty() ? QJsonObject{} : QJsonObject{{"request", key}};
  }
  *e = QStringLiteral("未知远程工作区操作。");
  return {};
}
} // namespace exagent::ssh
