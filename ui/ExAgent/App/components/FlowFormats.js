.pragma library
.import "NodeDocumentPresentation.js" as Documents

// 类型来自宿主的静态描述，消息不能指定 QML 或本机文件路径。
function formatOf(text, language) {
    const lang = (language || "").toLowerCase()
    if (lang === "json") return "JSON"
    if (lang === "md" || lang === "markdown") return "Markdown"
    if (lang.startsWith("pini-") && !["pini-config", "pini-trigger"].includes(lang)) return "unsupported"
    if (lang || !text) return ""
    if (text.length <= 262144 && /^\s*[\[{]/.test(text)) {
        try { JSON.parse(text); return "JSON" } catch (_) { /* 普通正文仍按原样显示 */ }
    }
    return /(^|\n) {0,3}(?:#{1,6}\s|[-*+]\s|\d+\.\s|>\s|\|.+\|)|\*\*[^*\n]+\*\*|!?\[[^\]\n]*\]\(/.test(text) ? "Markdown" : ""
}

function displayBlock(block, format) {
    if (format !== "JSON") return block
    let text = block.text || ""
    if (text.length <= 65536) {
        try { JSON.parse(text); text = Documents.literalJson(text) } catch (_) { /* 保留未完成的 JSON */ }
    }
    return Object.assign({}, block, { text, language:"json", codeLineCount:text.split("\n").length })
}

// 成对围栏按块分发，普通代码中的示例不会被误当作独立消息。超长正文走原来的分页路径。
function parts(source) {
    // 超长、未闭合或超出分块上限时也不能把未识别的私有载荷当作正文。
    function remainder(body) {
        if (/^ {0,3}(?:`{3,}|~{3,})\s*pini-(?!(?:config|trigger)\s*$)/im.test(body))
            return {body:"…",format:"unsupported"}
        return {body,format:body.length > 262144 ? "" : formatOf(body,"")}
    }
    if (source.length > 262144) return [remainder(source)]
    const result = [], lines = source.split("\n")
    let first=0, start=-1, fence="", format=""
    function append(body, kind) {
        if (kind === "unsupported") result.push({body:"…",format:kind})
        else if (body.trim()) result.push({body:body, format:kind})
    }
    for (let i=0;i<lines.length && result.length<62;i++) {
        const match = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(lines[i])
        if (!match) continue
        if (start<0) {
            start=i; fence=match[1]; format=formatOf("",match[2].trim())
        } else if (match[1][0]===fence[0] && match[1].length>=fence.length && !match[2].trim()) {
            if (format) {
                const before=lines.slice(first,start).join("\n")
                append(before,formatOf(before,""))
                append(lines.slice(start+1,i).join("\n"),format)
                first=i+1
            }
            start=-1
        }
    }
    const tail=lines.slice(first).join("\n")
    if (tail.trim()) result.push(remainder(tail))
    return result
}
