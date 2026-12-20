#pragma once
#include "plugins/language_services/language_document.h"
#include <QColor>
#include <QTextBlock>
#include <QTimer>

namespace exagent {
// 语义层共用当前词法高亮器。只替换服务器已识别区间的前景色，未覆盖的内容保持本地语法。
template<class Lexer>
class SemanticHighlighter final : public Lexer {
public:
    template<class... Args>
    SemanticHighlighter(LanguageDocument *service, bool dark, Args&&... args)
        : Lexer(std::forward<Args>(args)...), m_service(service), m_dark(dark) {
        if (!service) return;
        m_refresh.setSingleShot(true);
        QObject::connect(service, &LanguageDocument::semanticChanged, this, [this] {
            // 不在 contentsChanged 回调内嵌套排版，短时间多次编辑合并刷新。
            m_refresh.start(16);
        });
        QObject::connect(&m_refresh, &QTimer::timeout, this, [this] {
            if (this->document()) this->rehighlight();
        });
    }
    void setSemanticDark(bool dark) { m_dark = dark; }
protected:
    void highlightBlock(const QString &text) override {
        Lexer::highlightBlock(text);
        if (!m_service) return;
        const auto &lines = m_service->semanticLines();
        const auto it = lines.constFind(this->currentBlock().blockNumber());
        if (it == lines.cend()) return;
        for (const auto &span : it.value()) {
            if (span.start + span.length > text.size()) continue;
            const auto &type = span.type;
            QColor ink;
            if (type == "function" || type == "method" || type == "macro")
                ink = QColor(m_dark ? "#e9ce8b" : "#795e26");
            else if (type == "property" || type == "parameter" || type == "variable" || type == "event")
                ink = QColor(m_dark ? "#a4caff" : "#194d96");
            else if (type == "type" || type == "class" || type == "interface" || type == "enum" ||
                     type == "struct" || type == "namespace" || type == "typeParameter")
                ink = QColor(m_dark ? "#7ed4cb" : "#096d70");
            else if (type == "enumMember" || type == "number")
                ink = QColor(m_dark ? "#f2ae75" : "#a34b00");
            else if (type == "keyword" || type == "modifier" || type == "decorator" || type == "operator")
                ink = QColor(m_dark ? "#c792ea" : "#8250df");
            else if (type == "string" || type == "regexp")
                ink = QColor(m_dark ? "#a8d1a0" : "#28733e");
            else if (type == "comment")
                ink = QColor(m_dark ? "#929eab" : "#6b7280");
            else continue;
            auto format = this->format(span.start);
            format.setForeground(ink);
            this->setFormat(span.start, span.length, format);
        }
    }
private:
    QPointer<LanguageDocument> m_service;
    bool m_dark;
    QTimer m_refresh;
};
} // namespace exagent
