.pragma library

var codeLineHeight = 22
var codeHeaderHeight = 38
var inlineCodeLimit = 330

function codeLineHeightFor(fontSize) { return codeLineHeight+Math.round(((fontSize || 13)-13)*1.7) }

function codeViewport(lines, limit, fontSize) {
    return Math.min(limit, Math.max(1, lines) * codeLineHeightFor(fontSize) + 24)
}

function codeHeight(lines, limit, fontSize) {
    return codeHeaderHeight + codeViewport(lines, limit, fontSize)
}

// 同一正文在加载器创建前后沿用同一估算；限制换行扫描量，避免占用滚动帧。
function estimatedProse(text, width) {
    const newlines = (text.slice(0, 8192).match(/\n/g) || []).length
    return Math.max(24, Math.min(2400, 22 * Math.max(newlines + 1, Math.ceil(text.length / Math.max(20, width / 7)))))
}
