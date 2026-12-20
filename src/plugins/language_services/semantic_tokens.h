#pragma once
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QStringView>
#include <QVector>

namespace exagent::lsp {
struct SemanticSpan {
    int start, length;
    QString type;
    bool operator==(const SemanticSpan &) const = default;
};
using SemanticLines = QHash<int, QVector<SemanticSpan>>;

inline QJsonObject semanticCapabilities() {
    // 服务端决定图例顺序，客户端仅声明可叠加的颜色类别。
    return {{"dynamicRegistration", false}, {"requests", QJsonObject{{"full", true}, {"range", true}}},
            {"formats", QJsonArray{"relative"}}, {"multilineTokenSupport", false},
            {"overlappingTokenSupport", false}, {"augmentsSyntaxTokens", true},
            {"tokenModifiers", QJsonArray{}},
            {"tokenTypes", QJsonArray{"namespace","type","class","enum","interface","struct",
                                     "typeParameter","parameter","variable","property","enumMember",
                                     "event","function","method","macro","keyword","modifier","comment",
                                     "string","number","regexp","operator","decorator"}}};
}

inline SemanticLines decodeTokens(const QJsonArray &data, const QJsonArray &legend, QStringView text) {
    // 行和列均为相对增量；跨行后列从零开始。以 UTF-16 码元核对正文，拒绝不完整或越界的批次。
    if (data.isEmpty() || data.size()%5 || data.size()/5 > text.size()) return {};
    int line = 0, column = 0, end = 0;
    qsizetype base = 0, limit = text.indexOf(u'\n');
    if (limit < 0) limit = text.size();
    SemanticLines result;
    for (qsizetype i = 0; i < data.size(); i += 5) {
        const int rows = data[i].toInt(-1), offset = data[i+1].toInt(-1);
        const int length = data[i+2].toInt(-1), kind = data[i+3].toInt(-1);
        if (rows < 0 || offset < 0 || length <= 0 || kind < 0 || kind >= legend.size()
            || data[i+4].toInt(-1) < 0 || !legend[kind].isString()) return {};
        for (int j = 0; j < rows; ++j) {
            if (limit >= text.size()) return {};
            base = limit + 1;
            limit = text.indexOf(u'\n', base);
            if (limit < 0) limit = text.size();
            ++line;
            column = end = 0;
        }
        if (offset > limit - base - column) return {};
        column += offset;
        if (column < end || length > limit - base - column) return {};
        end = column + length;
        if (text[base + column].isLowSurrogate() || text[base + end - 1].isHighSurrogate()) return {};
        result[line].append(SemanticSpan{column, length, legend[kind].toString()});
    }
    return result;
}
} // namespace exagent::lsp
