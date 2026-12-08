.pragma library

// 消息中的标准评审结果用简短结论开头；文档页仍沿用原有报告排版。
function message(source, tr) {
    let value;
    try { value = JSON.parse(source); } catch (error) { return source; }
    if (!value || Array.isArray(value) || value.version !== 1
            || typeof value.summary !== "string" || ![1, 2].includes(value.decision)
            || !Object.keys(value).every(k => ["version", "summary", "decision", "score"].includes(k))
            || (value.score !== undefined && (!Number.isInteger(value.score) || value.score < 0 || value.score > 100))) return source;
    const score = value.score === undefined ? "" : " · " + value.score + " / 100";
    return "**" + tr(value.decision === 1 ? "通过" : "需返工") + score + "**\n\n" + value.summary;
}

// 只识别原文已有的独立标题和代码围栏；展示分段不能推断权限、验收结论或改写执行指令。
function sections(source) {
    if (!source || source.length > 262144) return [{title: "", body: source || ""}];
    const lines = source.split("\n"), result = [];
    let title = "", body = [], fence = "", fenceLength = 0;
    function flush() {
        const text = body.join("\n");
        if (text.trim() || title) result.push({title: title, body: text});
        body = [];
    }
    for (const line of lines) {
        const marker = /^ {0,3}(`{3,}|~{3,})/.exec(line);
        if (marker) {
            if (!fence) { fence = marker[1][0]; fenceLength = marker[1].length; }
            else if (marker[1][0] === fence && marker[1].length >= fenceLength
                     && /^ {0,3}(`+|~+)\s*$/.test(line)) fence = "";
            body.push(line);
            continue;
        }
        const heading = !fence && /^ {0,3}#{1,4}\s+(.+?)\s*#*\s*$/.exec(line);
        if (heading && result.length < 31) {
            flush(); title = heading[1];
        } else body.push(line);
    }
    flush();
    return result.length ? result : [{title: "", body: source}];
}

// 长段落仅在中文句末增加阅读换行；围栏、列表、缩进代码和 Markdown 表格保持原样。
function readable(source) {
    // 协议成果交给既有 JSON 排版器；不能在字符串值内插入换行破坏解析。
    if (/^\s*[\[{]/.test(source)) return source;
    const lines = source.split("\n");
    let fence = "", fenceLength = 0;
    return lines.map(line => {
        const marker = /^ {0,3}(`{3,}|~{3,})/.exec(line);
        if (marker) {
            if (!fence) { fence = marker[1][0]; fenceLength = marker[1].length; }
            else if (marker[1][0] === fence && marker[1].length >= fenceLength
                     && /^ {0,3}(`+|~+)\s*$/.test(line)) fence = "";
            return line;
        }
        // 含行内代码或链接的段落不拆，避免把代码、URL 或强调语法拆坏。
        if (fence || line.length < 360 || /^\s|^[#>|*+-]|^\d+[.)、]/.test(line)
                || /[`\[\]_*<>]/.test(line)) return line;
        return line.replace(/([。！？])(?=\S)/g, "$1\n\n");
    }).join("\n");
}
