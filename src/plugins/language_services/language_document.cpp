#include "language_document.h"
#include "language_workspace.h"
#include "plugins/workspace_editor/editor_document.h"
#include "text_edits.h"
#include "completion_edit.h"
#include "snippet_context.h"
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QSettings>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QUrl>
namespace exagent {
namespace {
QString languageFor(QString path) {
  auto ext = QFileInfo(path).suffix().toLower();
  if (ext == "go")
    return "go";
  if (ext == "c" || ext == "h")
    return "c";
  if (QStringList{"cpp", "cc", "cxx", "hpp", "hh"}.contains(ext))
    return "cpp";
  if (ext == "py")
    return "python";
  if (ext == "ts" || ext == "tsx" || ext == "mts" || ext == "cts")
    return "typescript";
  if (ext == "js" || ext == "jsx" || ext == "mjs" || ext == "cjs")
    return "javascript";
  if (ext == "rs")
    return "rust";
  return ext;
}
QString configKey(const QString &language) {
  return "language-services/" + language;
}
} // namespace
LanguageDocument::LanguageDocument(EditorDocument *d, LanguageWorkspace *w)
    : QObject(d), doc(d), workspace(w) {
  uri = QUrl::fromLocalFile(doc->path()).toString(QUrl::FullyEncoded);
  languageId = languageFor(doc->path());
  if (!doc->largeFile())
    observedText = doc->text();
  changes.setSingleShot(true);
  changes.setInterval(180);
  connect(&changes, &QTimer::timeout, this, [this] {
    // 防抖期间撤销回原文时无须发送 didChange，但此前失效的语义结果需要恢复。
    if (synchronized()) pullTokens();
    else sync();
  });
  connect(doc, &EditorDocument::contentChanged, this, [this] {
    if (doc->largeFile())
      return;
    const auto now = doc->text();
    // 语法着色/Qt视图切换也会发出contentsChanged，但LSP版本只能随实际正文递增。
    if (now == observedText)
      return;
    updateSnippet(now);
    observedText = now;
    ++revision;
    // 编辑立即作废旧位置；新请求沿用正文同步的防抖窗口。
    if (!tokens.isEmpty()) { tokens.clear(); emit semanticChanged(); }
    diagnosticRows.clear();
    completionRows.clear();
    completionItems = {};
    locationRows.clear();
    ++completionSerial;
    ++definitionSerial;
    ++renameSerial;
    discardRename();
    changes.start();
    emit changed();
  });
  connect(doc, &EditorDocument::modeChanged, this, [this] {
    if (doc->largeFile()) {
      observedText.clear();
      disconnectServer();
    }
  });
  connect(doc, &EditorDocument::saved, this, [this] {
    if (connection && isOpen) {
      sync();
      connection->notify("textDocument/didSave",
                         {{"textDocument", QJsonObject{{"uri", uri}}}});
    }
  });
}
LanguageDocument::~LanguageDocument() { disconnectServer(); }
void LanguageDocument::announce(const QString &why) {
  error = why;
  emit changed();
}
QVariantMap LanguageDocument::configuration() const {
  auto map = QSettings().value(configKey(languageId)).toMap();
  if (!map.isEmpty())
    return map;
  return detectServer();
}
// 显式检测跳过已保存配置，避免失效路径阻止发现新安装的服务。
QVariantMap LanguageDocument::detectServer() const {
  QString command, args;
  if (languageId == "go")
    command = "gopls";
  else if (languageId == "c" || languageId == "cpp")
    command = "clangd";
  else if (languageId == "python")
    command = "pylsp";
  else if (languageId == "rust")
    command = "rust-analyzer";
  else if (languageId == "typescript" || languageId == "javascript") {
    command = "typescript-language-server";
    args = "--stdio";
  }
  auto program = QStandardPaths::findExecutable(command);
  if (program.isEmpty())
    program = QStandardPaths::findExecutable(
        command,
        {"/opt/homebrew/bin", "/usr/local/bin", QDir::homePath() + "/go/bin",
         QDir::homePath() + "/.cargo/bin"});
  return {{"program", program}, {"arguments", args}};
}
void LanguageDocument::connectServer(const QString &program,
                                     const QString &arguments,const QString &host,const QString &remoteRoot) {
  if (!workspace || !doc->editable() || doc->largeFile()) {
    announce(QStringLiteral("当前文件处于只读或大文件模式，不启动语言服务。"));
    return;
  }
  if(!host.isEmpty()){
    const QRegularExpression alias("^[A-Za-z0-9][A-Za-z0-9_.@-]{0,127}$");
    if(!alias.match(host).hasMatch() || !remoteRoot.startsWith('/') || remoteRoot.contains(QChar::Null) || remoteRoot.contains('\n') || remoteRoot.size()>4096 || !program.startsWith('/') || program.contains(QChar::Null)){
      announce(QStringLiteral("远程主机、目录或服务器路径无效。"));return;
    }
  }
  const QFileInfo file(program);
  if ((host.isEmpty() && (!file.isAbsolute() || !file.isFile() || !file.isExecutable())) || arguments.size() > 8192 || arguments.contains(QChar::Null)) {
    announce(QStringLiteral("请选择有效的语言服务器绝对路径。"));
    return;
  }
  disconnectServer();
  QSettings().setValue(
      configKey(languageId),
      QVariantMap{{"program", program}, {"arguments", arguments},{"host",host},{"remoteRoot",remoteRoot}});
  auto command=program;auto args=arguments.split('\n',Qt::SkipEmptyParts);
  if(!host.isEmpty()){
    auto quote=[](QString value){value.replace("'","'\"'\"'");return "'"+value+"'";};
    QString remote="cd "+quote(remoteRoot)+" && exec "+quote(program);
    for(const auto &arg:args)remote+=" "+quote(arg);
    command=QStringLiteral("/usr/bin/ssh");args={"-T","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","--",host,remote};
  }
  connection=workspace->session(command,args,host.isEmpty()?QString():QDir::cleanPath(remoteRoot));
  error.clear();
  connect(connection.get(), &LspSession::changed, this,
          [this] {
            if (connection && connection->state() == LspSession::Failed) resetTokens();
            emit changed();
          });
  connect(connection.get(), &LspSession::semanticRefresh, this, &LanguageDocument::pullTokens);
  connect(connection.get(), &LspSession::ready, this,
          &LanguageDocument::opened);
  connect(connection.get(), &LspSession::diagnostics, this,
          &LanguageDocument::publish);
  if (connection->state() == LspSession::Ready)
    opened();
  else
    connection->start();
  emit changed();
}
void LanguageDocument::disconnectServer() {
  resetTokens();
  cancelSnippet();
  ++diagnosticSerial;
  changes.stop();
  if (connection) {
    if (isOpen)
      connection->notify("textDocument/didClose",
                         {{"textDocument", QJsonObject{{"uri", uri}}}});
    connection->disconnect(this);
  }
  isOpen = false;
  connection.reset();
  completionRows.clear();
  completionItems = {};
  diagnosticRows.clear();
  locationRows.clear();
  ++completionSerial;
  ++definitionSerial;
  ++renameSerial;
  discardRename();
  emit changed();
}
void LanguageDocument::opened() {
  if (isOpen || !connection || connection->state() != LspSession::Ready)
    return;
  lastText = doc->text();
  isOpen = true;
  connection->notify("textDocument/didOpen",
                     {{"textDocument", QJsonObject{{"uri", uri},
                                                   {"languageId", languageId},
                                                   {"version", revision},
                                                   {"text", lastText}}}});
  pullDiagnostics();
  pullTokens();
  emit changed();
}
void LanguageDocument::sync() {
  const bool pendingEdit = changes.isActive();
  changes.stop();
  if (!connection || !isOpen || connection->state() != LspSession::Ready)
    return;
  const auto now = doc->text();
  if (now == lastText) {
    if (pendingEdit) pullTokens();
    return;
  }
  const int kind = connection->syncKind();
  if (kind != 1 && kind != 2) {
    announce(QStringLiteral("语言服务未声明文档同步能力。"));
    return;
  }
  QJsonObject change{{"text", now}};
  if (kind == 2)
    change.insert(
        "range",
        QJsonObject{{"start", QJsonObject{{"line", 0}, {"character", 0}}},
                    {"end", lsp::position(lastText, lastText.size())}});
  connection->notify(
      "textDocument/didChange",
      {{"textDocument", QJsonObject{{"uri", uri}, {"version", revision}}},
       {"contentChanges", QJsonArray{change}}});
  lastText = now;
  pullDiagnostics();
  pullTokens();
}
void LanguageDocument::resetTokens() {
  ++tokenSerial;
  tokenPending = tokenQueued = false;
  if (!tokens.isEmpty()) { tokens.clear(); emit semanticChanged(); }
}

void LanguageDocument::pullTokens() {
  if (!synchronized() || doc->largeFile()) return;
  const auto provider = connection->capabilities()["semanticTokensProvider"].toObject();
  const auto legend = provider["legend"].toObject()["tokenTypes"].toArray();
  const auto supported = [](QJsonValue v) { return v.toBool() || v.isObject(); };
  const bool full = supported(provider["full"]);
  if (legend.isEmpty() || (!full && !supported(provider["range"]))) return;
  // 每份文档最多一个在途请求。连续刷新只补发最新版本，不占满补全请求队列。
  if (tokenPending) { tokenQueued = true; return; }
  tokenPending = true;
  const auto serial = ++tokenSerial;
  const int version = revision;
  QJsonObject params{{"textDocument", QJsonObject{{"uri",uri}}}};
  if (!full) params.insert("range", QJsonObject{{"start", lsp::position(lastText, 0)},
                                               {"end", lsp::position(lastText, lastText.size())}});
  connection->request(full ? "textDocument/semanticTokens/full" : "textDocument/semanticTokens/range",
      params, this, [this, serial, version, legend](QJsonValue value, QString reason) {
        if (serial != tokenSerial) return;
        tokenPending = false;
        if (version == revision && synchronized()) {
          auto next = reason.isEmpty()
              ? lsp::decodeTokens(value.toObject()["data"].toArray(), legend, lastText)
              : lsp::SemanticLines{};
          if (tokens != next) { tokens = std::move(next); emit semanticChanged(); }
        }
        if (tokenQueued) { tokenQueued = false; pullTokens(); }
      });
}

bool LanguageDocument::synchronized() const {
  return connection && connection->state() == LspSession::Ready && isOpen &&
         lastText == doc->text();
}
bool LanguageDocument::usable(const QString &capability) {
  if (!workspace || !connection || connection->state() != LspSession::Ready ||
      !isOpen) {
    announce(QStringLiteral("请先连接语言服务。"));
    return false;
  }
  const auto value = connection->capabilities().value(capability);
  if (value.isUndefined() || value == false) {
    announce(QStringLiteral("语言服务不支持此能力。"));
    return false;
  }
  sync();
  if (!synchronized()) {
    announce(QStringLiteral("正文尚未成功同步，未发送语言功能请求。"));
    return false;
  }
  error.clear();
  return true;
}
QJsonObject LanguageDocument::at(int cursor) const {
  return {{"textDocument", QJsonObject{{"uri", uri}}},
          {"position", lsp::position(doc->text(), cursor)}};
}
void LanguageDocument::complete(int cursor) {
  if (!usable("completionProvider"))
    return;
  const auto text = doc->text();
  if (cursor < 0 || cursor > text.size())
    return;
  // 切换补全位置时立即作废旧候选，避免异步响应到达前在新的位置套用旧编辑。
  completionItems = {};
  completionRows.clear();
  completionVersion = 0;
  const auto serial = ++completionSerial;
  const int v = revision;
  completionCursor = cursor;
  emit changed();
  completionStart = cursor;
  while (completionStart > 0 && (text[completionStart - 1].isLetterOrNumber() ||
                                 text[completionStart - 1] == '_'))
    --completionStart;
  connection->request(
      "textDocument/completion", at(cursor), this,
      [this, serial, v](QJsonValue result, QString why) {
        if (serial != completionSerial || v != revision)
          return;
        if (!why.isEmpty()) {
          announce(why);
          return;
        }
        completionItems = {};
        completionRows.clear();
        completionVersion = v;
        const auto items = result.isArray()
                               ? result.toArray()
                               : result.toObject().value("items").toArray();
        for (const auto &value : items) {
          const auto item = lsp::completionDefaults(value.toObject(), result.toObject().value("itemDefaults").toObject());
          if (item.value("label").toString().isEmpty())
            continue;
          completionItems.append(item);
          completionRows.append(QVariantMap{
              {"label", item.value("label").toString().left(300)},
              {"detail", item.value("detail").toString().left(400)}});
          if (completionRows.size() >= 100)
            break;
        }
        emit changed();
        emit completionsReady();
      });
}
bool LanguageDocument::acceptCompletion(int index) {
  if (index < 0 || index >= completionItems.size() ||
      completionVersion != revision)
    return false;
  auto item = completionItems[index].toObject();
  const auto text = doc->text();
  QString editError;
  auto edit = lsp::completionEdit(text, item, completionCursor, completionStart, &editError);
  if (!editError.isEmpty()) { announce(editError); return false; }
  lsp::Snippet expanded;
  if(item.value("insertTextFormat").toInt(1)==2){
    expanded=lsp::snippet(edit.value("newText").toString(),
        lsp::snippetContext(doc->path(), workspace ? workspace->root() : QString(), text, completionCursor));
    if(!expanded.error.isEmpty()){announce(expanded.error);return false;}
    edit["newText"]=expanded.text;
  }
  auto edits = item.value("additionalTextEdits").toArray();
  edits.append(edit);
  QVector<lsp::Edit> parsed;
  QString why;
  if (!lsp::edits(text, edits, &parsed, &why)) {
    announce(why);
    return false;
  }
  const auto primary = lsp::offset(
      text, edit.value("range").toObject().value("start").toObject());
  int next = primary + edit.value("newText").toString().size();
  for (const auto &e : parsed)
    if (e.start < primary)
      next += e.text.size() - (e.end - e.start);
  cancelSnippet();
  if (!doc->applyTextEdits(text, parsed)) {
    announce(doc->error());
    return false;
  }
  doc->moveCursor(next, next);
  if(!expanded.stops.isEmpty()){
    snippetStops=expanded.stops;snippetText=doc->text();snippetIndex=0;
    const int base=next-expanded.text.size();
    for(auto &stop:snippetStops){stop.start+=base;stop.end+=base;}
    const auto stop=snippetStops.first();doc->moveCursor(stop.start,stop.end);
  }
  completionRows.clear();
  completionItems = {};
  emit changed();
  if (!snippetChoices().isEmpty()) emit snippetChoicesReady();
  return true;
}
void LanguageDocument::snippetCursor(int start,int end){if(snippetIndex>=0 && doc->text()!=snippetText)updateSnippet(doc->text());if(snippetIndex>=0 && (start<snippetStops[snippetIndex].start || end>snippetStops[snippetIndex].end))cancelSnippet();}
void LanguageDocument::cancelSnippet(){const bool active=snippetIndex>=0;snippetStops.clear();snippetText.clear();snippetIndex=-1;if(active)emit changed();}
bool LanguageDocument::moveSnippet(int direction){
 if(snippetIndex<0 || snippetStops.isEmpty())return false;
 if(direction==0){cancelSnippet();return true;}
 const int next=snippetIndex+direction;
 if(next<0)return true;
 if(next>=snippetStops.size()){cancelSnippet();return true;}
 snippetIndex=next;const auto stop=snippetStops[next];doc->moveCursor(stop.start,stop.end);emit changed();if(!snippetChoices().isEmpty())emit snippetChoicesReady();return true;
}
QStringList LanguageDocument::snippetChoices() const {
  return snippetIndex >= 0 && snippetIndex < snippetStops.size()
      ? snippetStops[snippetIndex].choices : QStringList{};
}
bool LanguageDocument::chooseSnippet(int index) {
  const auto choices = snippetChoices();
  if (index < 0 || index >= choices.size() || doc->text() != snippetText) return false;
  const auto stop = snippetStops[snippetIndex];
  // 选项替换走同一文档事务和版本校验，避免另开一条绕过撤销/冲突保护的写入路径。
  QVector<lsp::Edit> edits;
  QString why;
  const QJsonArray requested{QJsonObject{
      {"range", QJsonObject{{"start", lsp::position(snippetText, stop.start)},
                            {"end", lsp::position(snippetText, stop.end)}}},
      {"newText", choices[index]}}};
  if (!lsp::edits(snippetText, requested, &edits, &why)) { announce(why); return false; }
  if (!doc->applyTextEdits(snippetText, edits)) return false;
  if (snippetIndex >= 0) {
    const auto updated = snippetStops[snippetIndex];
    doc->moveCursor(updated.start, updated.end);
  }
  return true;
}
void LanguageDocument::updateSnippet(const QString &text){
 if(snippetIndex<0 || snippetIndex>=snippetStops.size())return;
 int first=0;while(first<text.size() && first<snippetText.size() && text[first]==snippetText[first])++first;
 int oldEnd=snippetText.size(),newEnd=text.size();
 while(oldEnd>first && newEnd>first && snippetText[oldEnd-1]==text[newEnd-1]){--oldEnd;--newEnd;}
 auto &active=snippetStops[snippetIndex];
 if(first<active.start || oldEnd>active.end){cancelSnippet();return;}
 const int delta=newEnd-oldEnd;const int oldStop=active.end;active.end+=delta;
 for(int i=0;i<snippetStops.size();++i)if(i!=snippetIndex && snippetStops[i].start>=oldStop){snippetStops[i].start+=delta;snippetStops[i].end+=delta;}
 snippetText=text;
}
void LanguageDocument::pullDiagnostics() {
  if(!isOpen || !connection || connection->state()!=LspSession::Ready || !connection->capabilities().value("diagnosticProvider").isObject())return;
  const auto serial=++diagnosticSerial;
  const int version=revision;
  const auto session=connection;
  const auto provider=session->capabilities().value("diagnosticProvider").toObject();
  QJsonObject params{{"textDocument",QJsonObject{{"uri",uri}}}};
  if(provider["identifier"].isString())params["identifier"]=provider["identifier"];
  // 每次请求完整诊断，不复用跨版本的resultId；过期连接或文档的结果不得覆盖新内容。
  session->request("textDocument/diagnostic",params,this,[this,serial,version,session](QJsonValue value,QString reason){
    if(serial!=diagnosticSerial || version!=revision || session!=connection || !isOpen || !synchronized())return;
    if(!reason.isEmpty()){announce(reason);return;}
    const auto report=value.toObject();
    if(report["kind"]!="full" || !report["items"].isArray())return;
    publish({{"uri",uri},{"version",version},{"diagnostics",report["items"]}});
  });
}
void LanguageDocument::publish(QJsonObject p) {
  if (p.value("uri").toString() != uri || !isOpen)
    return;
  if (p.value("version").isDouble() && p.value("version").toInt() != revision)
    return;
  diagnosticRows.clear();
  const auto text = doc->text();
  for (const auto &v : p.value("diagnostics").toArray()) {
    const auto item = v.toObject(), range = item.value("range").toObject();
    const auto start = lsp::offset(text, range.value("start").toObject()),
               end = lsp::offset(text, range.value("end").toObject());
    if (start < 0 || end < start)
      continue;
    diagnosticRows.append(QVariantMap{
        {"start", start},
        {"end", end},
        {"line", range.value("start").toObject().value("line").toInt() + 1},
        {"severity", item.value("severity").toInt(1)},
        {"message", item.value("message").toString().left(2048)}});
    if (diagnosticRows.size() >= 500)
      break;
  }
  emit changed();
}
void LanguageDocument::selectDiagnostic(int i) {
  if (i >= 0 && i < diagnosticRows.size()) {
    const auto r = diagnosticRows[i].toMap();
    doc->moveCursor(r["start"].toInt(), r["end"].toInt());
  }
}
void LanguageDocument::definition(int cursor) {
  if (!usable("definitionProvider"))
    return;
  const auto serial = ++definitionSerial;
  const auto v = revision;
  connection->request(
      "textDocument/definition", at(cursor), this,
      [this, serial, v](QJsonValue result, QString why) {
        if (!workspace || serial != definitionSerial || v != revision)
          return;
        if (!why.isEmpty()) {
          announce(why);
          return;
        }
        locationRows.clear();
        auto values = result.isArray() ? result.toArray() : QJsonArray{result};
        for (auto value : values) {
          auto row = value.toObject();
          const auto path = workspace->safePath(
              row.value("uri").toString(row.value("targetUri").toString()));
          auto range = row.value("range").toObject();
          if (range.isEmpty())
            range = row.value("targetSelectionRange").toObject();
          const auto pos = range.value("start").toObject();
          if (path.isEmpty() || pos.isEmpty())
            continue;
          locationRows.append(QVariantMap{
              {"path", path},
              {"label", QDir(workspace->root()).relativeFilePath(path) + ":" +
                            QString::number(pos.value("line").toInt() + 1)},
              {"line", pos.value("line").toInt()},
              {"character", pos.value("character").toInt()}});
          if (locationRows.size() >= 100)
            break;
        }
        if (locationRows.isEmpty())
          error = QStringLiteral("没有找到工作区内的定义。");
        emit changed();
        if (locationRows.size() == 1)
          openDefinition(0);
        else
          emit definitionsReady();
      });
}
void LanguageDocument::openDefinition(int index) {
  if (!workspace || index < 0 || index >= locationRows.size())
    return;
  auto row = locationRows[index].toMap();
  emit workspace->openLocation(row["path"].toString(), row["line"].toInt(),
                               row["character"].toInt());
}
void LanguageDocument::rename(int cursor, const QString &name) {
  if (name.trimmed().isEmpty() || name.size() > 256 ||
      !usable("renameProvider"))
    return;
  const auto serial = ++renameSerial;
  const auto v = revision;
  auto params = at(cursor);
  params.insert("newName", name);
  const auto snapshot = workspace->snapshot(this);
  connection->request(
      "textDocument/rename", params, this,
      [this, serial, v, snapshot](QJsonValue result, QString why) {
        if (!workspace || serial != renameSerial || v != revision)
          return;
        if (!why.isEmpty()) {
          announce(why);
          return;
        }
        if (!result.isObject()) {
          announce(QStringLiteral("语言服务未返回重命名修改。"));
          return;
        }
        if (!workspace->prepareRename(this, result.toObject(), snapshot,
                                      &why)) {
          announce(why);
          return;
        }
        emit changed();
        emit renameReady();
      });
}
bool LanguageDocument::applyRename() {
  if (!workspace) {
    announce(QStringLiteral("工作区已关闭。"));
    return false;
  }
  QString why;
  if (!workspace->applyRename(this, &why)) {
    discardRename();
    announce(why);
    return false;
  }
  discardRename();
  return true;
}
void LanguageDocument::discardRename() {
  if (workspace)
    workspace->discardRename(this);
  if (!renamePreview.isEmpty()) {
    renamePreview.clear();
    emit changed();
  }
}
} // namespace exagent
