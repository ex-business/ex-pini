#include "text_selection_rules.h"
#include <QTextBoundaryFinder>
#include <QGuiApplication>
#include <QStyleHints>
#include <QAbstractTextDocumentLayout>
#include <QTextDocument>
#include <QTextBlock>
#include <QTextTable>
#ifdef Q_OS_MACOS
#include "platform/macos/word_boundaries.h"
#endif

namespace exagent {
bool TextSelectionRules::containsText(QQuickTextDocument *document, qreal x, qreal y) const
{
    if (!document || !document->textDocument()) return false;
    // 使用当前富文本排版精确命中，行尾留白和段落间距不能沿用最近字符的选择光标。
    return document->textDocument()->documentLayout()->hitTest(QPointF(x, y), Qt::ExactHit) >= 0;
}
// Qt 的表格选区是矩形，但 Quick 默认按连续字符绘制。使用同一排版文档恢复矩形，
// 不用行号、字符数或等宽假设推断列宽。单格内保留原生逐字选择。
QVariantMap TextSelectionRules::tableSelection(QQuickTextDocument *document, int start, int end) const
{
    auto *doc = document ? document->textDocument() : nullptr;
    if (!doc || start < 0 || start >= end || end >= doc->characterCount()) return {};
    QTextCursor cursor(doc);
    cursor.setPosition(start);
    cursor.setPosition(end, QTextCursor::KeepAnchor);
    auto *table = cursor.currentTable();
    if (!table || !cursor.hasComplexSelection()) return {};
    int top, height, left, width;
    cursor.selectedTableCells(&top, &height, &left, &width);
    if (top < 0 || left < 0 || height <= 0 || width <= 0 ||
        top + height > table->rows() || left + width > table->columns()) return {};

    QList<QPoint> rows;
    for (int i = top; i < top + height; ++i)
        rows.append(QPoint(table->cellAt(i, left).firstPosition(), table->cellAt(i, left + width - 1).lastPosition()));
    const auto rect = [&](int column) {
        return doc->documentLayout()->blockBoundingRect(table->cellAt(top, column).firstCursorPosition().block());
    };
    // 列边界取单元格的实际文本框。行边界交给显示层按同一份表格分隔线坐标计算。
    const int after = top + height;
    const auto padding = table->format().cellPadding();
    QVariantList ends;
    if (after == table->rows()) {
        for (int column = 0; column < table->columns(); ++column)
            ends.append(table->cellAt(after - 1, column).lastPosition());
    }
    return {{"rows", QVariant::fromValue(rows)}, {"left", rect(left).left() - padding},
            {"right", rect(left + width - 1).right() + padding}, {"padding", padding},
            {"first", table->cellAt(top, 0).firstPosition()},
            {"next", after < table->rows() ? table->cellAt(after, 0).firstPosition() : -1},
            {"ends", ends}};
}
int TextSelectionRules::doubleClickInterval() const { return QGuiApplication::styleHints()->mouseDoubleClickInterval(); }
int TextSelectionRules::dragDistance() const { return QGuiApplication::styleHints()->startDragDistance(); }
QVariantMap TextSelectionRules::range(const QString &text, int position, int unit, bool code) const
{
    if (text.isEmpty()) return {{"start", 0}, {"end", 0}};
    position = qBound(0, position, int(text.size()) - 1);
    if (text[position].isLowSurrogate() && position > 0) --position;
    int start = position;
    int end = position + 1;
    if (unit == 2) {
        // 三击以实际段落/代码行为单位，包含行尾换行，复制后保留原文结构。
        start = int(text.lastIndexOf('\n', position - 1)) + 1;
        if (position == 0) start = 0;
        const auto newline = text.indexOf('\n', position);
        end = newline < 0 ? int(text.size()) : int(newline + 1);
    } else {
#ifdef Q_OS_MACOS
        if (text[position].script() == QChar::Script_Han) {
            const auto native = macWordRange(text, position);
            if (native.first >= 0) return {{"start", native.first}, {"end", native.second}};
        }
#endif
        const auto identifier = [](QChar c) {
            return c.unicode() < 128 && (c.isLetterOrNumber() || c == '_');
        };
        if (code && identifier(text[position])) {
            // 代码标识符保留下划线；中文不使用“连续字母”扫描，避免整句被选中。
            while (start > 0 && identifier(text[start - 1])) --start;
            while (end < text.size() && identifier(text[end])) ++end;
        } else {
            QTextBoundaryFinder finder(QTextBoundaryFinder::Word, text);
            finder.setPosition(position);
            if (!finder.isAtBoundary()) start = finder.toPreviousBoundary();
            finder.setPosition(position);
            end = finder.toNextBoundary();
            if (start < 0) start = 0;
            if (end < 0) end = int(text.size());
            // 空格、标点和 emoji 同样有明确选区，不能错误地选中左侧单词。
            if (!text[position].isLetterOrNumber() && !text[position].isSpace()) {
                QTextBoundaryFinder grapheme(QTextBoundaryFinder::Grapheme, text);
                grapheme.setPosition(position);
                start = grapheme.isAtBoundary() ? position : grapheme.toPreviousBoundary();
                grapheme.setPosition(position);
                end = grapheme.toNextBoundary();
            }
        }
    }
    return {{"start", qMax(0, start)}, {"end", qMax(start, end)}};
}
}
