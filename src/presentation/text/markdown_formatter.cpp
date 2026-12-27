#include "markdown_formatter.h"
#include "presentation/code/script_preview.h"
#include "presentation/code/syntax_highlighter.h"
#include <QTextDocument>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextTable>
#include <QRegularExpression>
#include <algorithm>

namespace exagent {
QString MarkdownFormatter::pythonPreview(const QString &command) const { return pythonCommandPreview(command); }

QString MarkdownFormatter::shellPreview(const QString &command, bool dark) const
{
    // 输入仅展示。编码由词法渲染器处理，命令里的 HTML 字符不能成为富文本标签。
    QString html;
    int state = 0;
    bool first = true;
    for (const auto line : QStringView(command).split(u'\n')) {
        if (!first) html += QStringLiteral("<br>");
        first = false;
        const auto result = SyntaxHighlighter::scan(line, QStringLiteral("shell"), state, dark, true);
        html += result.html;
        state = result.endState;
    }
    return html;
}

// 消息气泡和助手回复按同一实际字体计算行距，避免字号调整后预排高度与选区错位。
static int messageLineHeight(const QFont &font, int percent)
{
    const int size = font.pixelSize() > 0 ? font.pixelSize() : 13;
    return qRound(qRound(size * 1.7) * qBound(120, percent, 200) / 150.0);
}

QVariantMap MarkdownFormatter::userPresentation(const QString &content, const QFont &font, int linePercent) const
{
    QTextDocument document;
    document.setDefaultFont(font);
    document.setDocumentMargin(0);
    // 用户输入作为字面文本生成 HTML，让显示与复制保留标记和换行。
    document.setPlainText(content);
    document.setTextWidth(-1);
    auto html = document.toHtml();
    html.replace(QRegularExpression("<body[^>]*>"), "<body>");
    html.replace(QRegularExpression("margin-(?:top|bottom):[^;]+;"), "margin-top:0px; margin-bottom:0px;");
    // 设计稿的行高是像素值。按用户偏好比例缩放，避免给 Noto 字体自身的行间留白重复加高。
    const int height = messageLineHeight(font, linePercent);
    html.replace(QStringLiteral("<p style=\""), QStringLiteral("<p style=\"line-height:%1px; ").arg(height));
    return {{"html", html}, {"width", document.idealWidth()}};
}
namespace {
QVariantMap proseHtml(const QString &text, bool dark, int linePercent = 150, bool message = false, QFont font = {})
{
    QTextDocument document;
    if (font.pixelSize() <= 0) font.setPixelSize(message ? 13 : 14);
    document.setDefaultFont(font);
    document.setMarkdown(text);
    struct Span { int start; int length; QTextCharFormat format; };
    QList<Span> styledSpans;
    for (auto block = document.begin(); block.isValid(); block = block.next()) {
        const int level = message ? block.blockFormat().headingLevel() : 0;
        if (level > 0) {
            // Qt 重新载入 h1 等标签会再套一层默认字号。仅在展示副本上改成带标题字形的段落。
            QTextCursor heading(block);
            auto format = block.blockFormat();
            format.setHeadingLevel(0);
            heading.setBlockFormat(format);
        }
        for (auto it = block.begin(); !it.atEnd(); ++it) {
            const auto fragment = it.fragment();
            auto format = fragment.charFormat();
            // 会话中的标题层级服从阅读列宽，工作区文档仍使用原生 Markdown 比例。
            if (level > 0) {
                format.clearProperty(QTextFormat::FontSizeAdjustment);
                format.clearProperty(QTextFormat::FontPointSize);
                format.setProperty(QTextFormat::FontPixelSize, font.pixelSize() + (level == 1 ? 2 : level == 2 ? 1 : 0));
            }
            if (format.fontFixedPitch() || format.font().styleHint() == QFont::TypeWriter
                || format.font().families().join(' ').contains("mono", Qt::CaseInsensitive)) {
                format.setBackground(QColor(dark ? "#343434" : "#ededed"));
                format.setForeground(QColor(dark ? "#ececec" : "#303030"));
            } else if (!level) {
                continue;
            }
            styledSpans.append({fragment.position(), fragment.length(), format});
        }
    }
    // 在文档语义层处理标题和行内代码，避免正则误改正文或依赖某种 HTML 字体拼写。
    for (const auto &span : styledSpans) {
        QTextCursor cursor(&document);
        cursor.setPosition(span.start);
        cursor.setPosition(span.start + span.length, QTextCursor::KeepAnchor);
        cursor.setCharFormat(span.format);
    }
    constexpr int cellPadding = 8;
    bool hasTables = false;
    const auto styleTables = [&](auto &&self, QTextFrame *frame) -> void {
        for (auto *child : frame->childFrames()) {
            if (auto *table = qobject_cast<QTextTable *>(child)) {
                hasTables = true;
                auto format = table->format();
                format.setBorder(0); format.setCellSpacing(0); format.setCellPadding(cellPadding);
                format.setWidth(QTextLength(QTextLength::PercentageLength, 100));
                table->setFormat(format);
                for (int row = 0; row < table->rows(); ++row) for (int column = 0; column < table->columns(); ++column) {
                    auto cell = table->cellAt(row, column);
                    // Qt 的 Markdown 导入只把列对齐写到数据行。表头沿用同列对齐，
                    // 不按数值内容猜测，也不覆盖富文本中显式设置的表头方向。
                    if (row == 0 && table->rows() > 1) {
                        auto header = cell.firstCursorPosition();
                        const auto alignment = table->cellAt(1, column).firstCursorPosition().blockFormat().alignment();
                        if ((alignment & (Qt::AlignRight | Qt::AlignHCenter)) &&
                            !header.blockFormat().hasProperty(QTextFormat::BlockAlignment) &&
                            header.charFormat().fontWeight() >= QFont::Bold) {
                            auto block = header.blockFormat();
                            block.setAlignment(alignment);
                            header.setBlockFormat(block);
                        }
                    }
                    auto cellFormat = cell.format().toTableCellFormat();
                    cellFormat.setBorder(0);
                    cellFormat.setBottomBorder(1);
                    cellFormat.setBottomBorderStyle(QTextFrameFormat::BorderStyle_Solid);
                    cellFormat.setBottomBorderBrush(QColor(dark ? "#3c3c3c" : "#e7e7e7"));
                    cell.setFormat(cellFormat);
                }
            }
            self(self, child);
        }
    };
    styleTables(styleTables, document.rootFrame());
    auto html = document.toHtml();
    html.replace(QRegularExpression("<body[^>]*>"), "<body>");
    html.replace(QRegularExpression("margin-top:[^;]+;"), "margin-top:0px;");
    html.replace(QRegularExpression("margin-bottom:[^;]+;"), message ? "margin-bottom:4px;" : "margin-bottom:8px;");
    // 会话沿用实际字号。文档阅读器沿用原来的百分比，避免改变文件预览。
    const int spacing = qBound(120, linePercent, 200);
    const auto lineHeight = message ? QString::number(messageLineHeight(font, spacing)) + "px"
                                    : QString::number(spacing) + "%";
    html.replace(QRegularExpression("(<(?:p|li)[^>]*style=\")"), QStringLiteral("\\1line-height:%1; ").arg(lineHeight));
    // HTML 重载可能调整表格前后的段落位置；装饰线必须按实际展示文档重新取坐标。
    QVariantList rules;
    if (hasTables) {
        QTextDocument rendered;
        rendered.setHtml(html);
        const auto collect = [&](auto &&self, QTextFrame *frame) -> void {
            for (auto *child : frame->childFrames()) {
                if (auto *table = qobject_cast<QTextTable *>(child); table && table->rows() && table->columns()) {
                    // 换行最深的列随视口变化。中间行直接取下一行起点，每行只需一次坐标查询。
                    for (int row = 1; row < table->rows(); ++row) {
                        const auto top = table->cellAt(row, 0).firstCursorPosition().position();
                        // 表头底色与首条横线共用实际排版坐标，不在文字里插入装饰字符。
                        QVariantMap rule{{"next", top}, {"padding", cellPadding}};
                        if (row == 1) rule.insert("header", table->cellAt(0, 0).firstPosition());
                        rules.append(rule);
                    }
                    // 末行没有下一行可定位，显示层在当前宽度下取各列内容底部的最大值。
                    QVariantList ends;
                    for (int col = 0; col < table->columns(); ++col)
                        ends.append(table->cellAt(table->rows() - 1, col).lastCursorPosition().position());
                    rules.append(QVariantMap{{"ends", ends}, {"padding", cellPadding}});
                }
                self(self, child);
            }
        };
        collect(collect, rendered.rootFrame());
    }
    return {{"html", html}, {"tableRules", rules}};
}
}
QVariantList MarkdownFormatter::split(const QString &content) const
{
    QVariantList result;
    qsizetype start = 0;
    qsizetype offset = 0;
    QString language;
    QString fence;
    bool inCode = false;
    int codeLines = 0;
    const auto append = [&](qsizetype end) {
        auto text = content.mid(start, end - start);
        if (text.endsWith('\n')) text.chop(1);
        if (!inCode) text = text.trimmed();
        if (text.isEmpty() && !inCode) return;
        QVariantMap block;
        block.insert("kind", inCode ? 1 : 0);
        block.insert("text", text);
        block.insert("language", language);
        // 分割围栏时已经逐行经过代码；复用行数预留视口，无须等待高亮索引或再次扫描原文。
        if (inCode) block.insert("codeLineCount", text.isEmpty() ? 0 : codeLines);
        result.append(block);
    };
    static const QRegularExpression opening("^ {0,3}(`{3,}|~{3,})([^`]*)$");
    while (offset < content.size()) {
        auto end = content.indexOf('\n', offset);
        if (end < 0) end = content.size();
        const QStringView line = QStringView(content).sliced(offset, end - offset);
        // 围栏内只需检查结束符，不为每行源码复制字符串、运行起始正则或构造等长分隔符。
        // 沿用首尾去空白、同字符且长度不短于开头的规则。
        bool boundary = false;
        QRegularExpressionMatch match;
        if (inCode) {
            const auto candidate = line.trimmed();
            boundary = candidate.size() >= fence.size() && candidate.front() == fence.front()
                && std::all_of(candidate.cbegin(), candidate.cend(), [&](QChar ch) { return ch == fence.front(); });
        } else {
            match = opening.matchView(line);
            boundary = match.hasMatch();
        }
        if (boundary) {
            append(offset);
            if (!inCode) { fence = match.captured(1); language = match.captured(2).trimmed(); }
            inCode = !inCode;
            start = end + 1;
            codeLines = 0;
        } else if (inCode) {
            ++codeLines;
        }
        offset = end + 1;
    }
    append(content.size());
    return result;
}
QVariantMap MarkdownFormatter::prosePresentation(const QString &content, bool dark, int linePercent, const QFont &font) const
{
    return proseHtml(content, dark, linePercent, true, font);
}
QVariantList MarkdownFormatter::format(const QString &content, bool dark) const
{
    auto blocks = split(content);
    for (auto &entry : blocks) {
        auto block = entry.toMap();
        if (block.value("kind").toInt() == 0) {
            const auto prepared = proseHtml(block.value("text").toString(), dark);
            for (auto it = prepared.cbegin(); it != prepared.cend(); ++it) block.insert(it.key(), it.value());
        }
        entry = block;
    }
    return blocks;
}

}
