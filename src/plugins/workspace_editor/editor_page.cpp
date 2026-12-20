#include "editor_view_document.h"
#include "editor_page.h"
#include "editor_document.h"
#include <QFontDatabase>
#include <QFontMetricsF>
#include <QTextBlock>
#include <QTextCursor>
namespace exagent {
EditorPage::EditorPage(EditorDocument *d) : QObject(d), document(d) {
  auto font = QFontDatabase::systemFont(QFontDatabase::FixedFont);
  font.setPixelSize(13);
  window.setDefaultFont(font);
  window.setDocumentMargin(0);
  auto options = window.defaultTextOption();
  options.setWrapMode(QTextOption::NoWrap);
  options.setTabStopDistance(QFontMetricsF(font).horizontalAdvance(' ') * 4);
  window.setDefaultTextOption(options);
  window.setUndoRedoEnabled(false);
  connect(&window, &QTextDocument::contentsChanged, this, &EditorPage::edited);
  connect(document, &EditorDocument::contentChanged, this, [this] {
    if (!updating)
      load(qMin(page, count() - 1), start + localCursor);
  });
  load(0);
}
EditorPage::~EditorPage() {
  if (view && view->textDocument() == &window)
    attachEditorViewDocument(view, new QTextDocument(view));
}
int EditorPage::count() const {
  return qMax(1, (document->characterCount() + Chunk - 1) / Chunk);
}
int EditorPage::firstLine() const { return document->lineAt(start) + 1; }
int EditorPage::lines() const { return document->lineCount(); }
void EditorPage::attach(QQuickTextDocument *v) {
  if (!v)
    return;
  if (view && view != v && view->textDocument() == &window)
    attachEditorViewDocument(view, new QTextDocument(view));
  view = v;
  attachEditorViewDocument(view, &window);
  emit windowChanged();
}
bool EditorPage::findText(const QString &query,bool backwards){
 if(query.isEmpty() || query.size()>4096)return false;
 // 在完整原文中查找而非只查当前分页，找到后只加载目标窗口。
 const auto text=document->text();const int at=start+localCursor;
 const bool repeated=query==lastSearch && at==lastMatch;
 int found=backwards ? (at==0 && repeated ? -1 : text.lastIndexOf(query,repeated ? at-1 : at)) : text.indexOf(query,repeated ? at+1 : at);
 if(found<0)found=backwards ? text.lastIndexOf(query) : text.indexOf(query);
 if(found<0){message=QStringLiteral("没有找到匹配内容。");emit changed();return false;}
 lastSearch=query;lastMatch=found;message.clear();locate(found);
 selectionLength=qMin(int(query.size()),window.characterCount()-1-localCursor);emit windowChanged();
 return true;
}
void EditorPage::show(int number) { load(qBound(0, number - 1, count() - 1)); }
void EditorPage::goToLine(int line) {
  locate(document->lineOffset(qBound(0, line - 1, lines() - 1)));
}
void EditorPage::recordCursor(int at) {
  if (updating)
    return;
  localCursor = qBound(0, at, int(baseline.size()));
  document->recordCaret(start + localCursor, start + localCursor);
}
void EditorPage::locate(int at) {
  at = qBound(0, at, document->characterCount());
  load(qMin(at / Chunk, count() - 1), at);
}
void EditorPage::load(int index, int globalCursor) {
  selectionLength=0;
  updating = true;
  page = qBound(0, index, count() - 1);
  start = page * Chunk;
  int end = qMin(document->characterCount(), start + Chunk);
  // 分页边界不能拆开emoji等代理对，界面窗口变化也不能插入额外换行。
  if (document->lowSurrogateAt(start))
    ++start;
  if (document->lowSurrogateAt(end))
    ++end;
  baseline = document->rangeText(start, end);
  // 页首可能落在注释、字符串或行中间。先传递原文偏移，再触发本页排版。
  window.setProperty("sourcePageOffset", start);
  window.setPlainText(baseline);
  window.setModified(false);
  localCursor = globalCursor < 0
                    ? 0
                    : qBound(0, globalCursor - start, int(baseline.size()));
  message.clear();
  updating = false;
  emit changed();
  emit windowChanged();
}
void EditorPage::edited() {
  if (updating)
    return;
  const auto now =
      window.toRawText().replace(QChar::ParagraphSeparator, QLatin1Char('\n'));
  if (now == baseline)
    return;
  updating = true;
  if (!document->replaceWindow(start, baseline, now)) {
    message =
        QStringLiteral("页面与完整缓冲不同步，请保留当前内容后重新定位。");
    updating = false;
    emit changed();
    return;
  }
  baseline = now;
  message.clear();
  updating = false;
  emit changed();
  // 大段粘贴先完整进入原缓冲，再回到有界排版窗口，不能截断用户输入。
  if (now.size() > 2 * Chunk)
    QTimer::singleShot(0, this, [this] { locate(start + localCursor); });
}
} // namespace exagent
