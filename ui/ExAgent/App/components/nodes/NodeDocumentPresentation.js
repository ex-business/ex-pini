.pragma library
.import "EvidenceReceipt.js" as Receipt
.import "VerdictPresentation.js" as Verdict
// 未知 JSON 只调整字符串外的空白，不把数值转换为 JS Number，保留大整数及指数原文。
function literalJson(source, limit = 65536) {
    if(source.length>limit)return source;
    let quoted=false,escaped=false,depth=0,output=[],size=0,previous="";
    function add(text){output.push(text);size+=text.length;}
    for(let i=0;i<source.length;i++){
        const c=source[i];
        if(quoted){add(c);if(escaped)escaped=false;else if(c==="\\")escaped=true;else if(c==='"')quoted=false;continue;}
        if(/\s/.test(c))continue;
        if(c==='"'){quoted=true;add(c);}
        else if(c==='{'||c==='['){add(c);depth++;if(depth>64)return source;let next=i+1;while(next<source.length && /\s/.test(source[next]))next++;if(next<source.length && source[next]!=='}' && source[next]!==']')add("\n"+"  ".repeat(depth));}
        else if(c==='}'||c===']'){depth--;if(previous!=='{'&&previous!=='[')add("\n"+"  ".repeat(Math.max(0,depth)));add(c);}
        else if(c===',')add(",\n"+"  ".repeat(depth));
        else if(c===':')add(": ");
        else add(c);
        previous=c;
        if(size>262144)return source;
    }
    return output.join("");
}
// 默认正文 14px，消息与文档分别使用 24px、27px 行高。只改 Qt 已生成的标签样式，不改变文本、目录和表格偏移。
function readingHtml(html, size, message, secondary) {
    const line = Math.round(size * (message ? 24 : 27) / 14)
    // 右对齐数字列带有 align 属性，必须与同排普通单元格采用相同行高。
    // 文档开头的版本、节点等说明采用次级排版。只处理 Qt 生成的短字段行，正文及原文偏移不变。
    if (!message && secondary) {
        const stop = html.search(/<h[2-6] |<table /)
        const head = stop < 0 ? html : html.slice(0, stop)
        const rest = stop < 0 ? "" : html.slice(stop)
        html = head.replace(/<p style="line-height:150%;[^"]*"><span style=" font-weight:700;">(需求版本|关联需求|节点|交付状态|设计版本|关联任务|交付版本)<\/span>( [^<\n]{1,150})<\/p>/g,
            (_, label, value) => '<p style="margin:0 0 2px;line-height:' + (size + 8) +
                'px"><span style="font-size:' + (size - 1) + 'px;color:' + secondary +
                '"><span style="font-weight:600">' + label + '</span>' + value + '</span></p>') + rest
    }
    return html.replace(/(<(?:p|li)\b[^>]*style=")line-height:150%;/g, '$1line-height:' + line + 'px;')
        .replace(/<h([1-6]) style="[^"]*">([\s\S]*?)<\/h\1>/g, (_, level, content) => {
            const n = Number(level)
            const extra = message ? [0, 2, 1, 0] : [0, 7, 2, 1]
            const px = size + (extra[n] || 0)
            // 保留标题内的链接与强调，去掉 Qt 相对字号，避免重新载入时再次放大。
            const body = content.replace(/(<span style="[^"]*?)font-size:[^;"]+;/g, "$1")
            return '<p style="margin:' + (n === 1 ? 0 : message ? 10 : 18) + 'px 0 8px;line-height:' +
                Math.ceil(px * 1.52) + 'px"><span style="font-size:' + px + 'px;font-weight:600">' +
                body + '</span></p>'
        })
}

// M04 原始回执的专用深色代码面板。行号不进入正文，复制和引用不受装饰影响。
const receiptInk = {background:"#19243a", text:"#dbe6fd", line:"#839abb", number:"#fed18e", string:"#9ce4d2"}
// JSON 页只给键名和独立字面量着色。先转义所有来源文字，不将字段值解释为 HTML 或链接。
function jsonPreview(source, size) {
    const raw = source.trim().replace(/^\x60{3}json\r?\n/,"").replace(/\r?\n\x60{3}$/,"")
    if (!raw || raw.length > 131072) return null
    try { JSON.parse(raw) } catch (_) { return null }
    const formatted = literalJson(raw, 131072)
    const lines = formatted.split("\n")
    // 防止超长数组生成过多富文本段落。保留纯文本缩进和原文入口。
    if (lines.length > 2048 || formatted.length > 196608)
        return {rich:false, text:formatted}
    const height = Math.round(size * 21 / 13)
    const paint = (s, color) => '<span style="color:' + color + '">' + s + '</span>'
    const text = lines.map(line => {
        const safe = line.replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;")
        const parts = /^( *)(?:("(?:[^"\\]|\\.)*"): )?(.*)$/.exec(safe)
        if (!parts) return '<p style="white-space:pre-wrap">' + safe + '</p>'
        const key = parts[2] ? paint(parts[2],receiptInk.text) + ": " : ""
        const value = /^(?:true|false|null|-?[0-9][0-9eE.+-]*),?$/.test(parts[3]) ?
            paint(parts[3],receiptInk.number) : parts[3].startsWith('"') ? paint(parts[3],receiptInk.string) : parts[3]
        const indent = Math.round(Math.min(parts[1].length + 2, 10) * size * 0.6)
        const bottom = !key && parts[3].startsWith('"') ? 6 : 0
        return '<p style="white-space:pre-wrap;margin:0 0 ' + bottom + 'px ' + indent + 'px;text-indent:-' +
            indent + 'px;line-height:' + height + 'px">' + parts[1] + key + value + '</p>'
    }).join("")
    return {rich:true,text}
}

// 已知成果按协议排版；未知 JSON 仅美化展示，复制和执行判定仍使用原始 source。
function format(source, tr) {
    // 仅对明确标记的末行排版。字段按字面值显示，不能把自报内容变成可点击链接。
    const receipt = Receipt.read(source)
    if (receipt?.tagged) {
        const sections = [receipt.summary.replace(/\s+$/, "")]
        for (const [key,label] of [["checked","已验"],["missing","未验"],["changes","变更说明"]]) {
            if (!receipt[key].length) continue
            sections.push("## " + tr(label),receipt[key].map(s =>
                "- " + s.replace(/[\\`*_{}[\]()#+.!<>|~-]/g,"\\$&")).join("\n"))
        }
        return sections.join("\n\n")
    }
    let value;
    try { value = JSON.parse(source); } catch (error) { return source; }
    if (!value || typeof value !== "object" || Array.isArray(value)) return source;
    const keys = Object.keys(value);
    if (value.version === 1 && value.decision === 3 && typeof value.summary === "string"
            && [1,2,3].includes(value.need) && keys.length === 4)
        return ["## " + tr("待补证"), value.summary, "## " + tr("复核要求"), Verdict.need(value.need,tr)].join("\n\n");
    if (value.version === 1 && typeof value.summary === "string"
            && [1,2].includes(value.decision)
            && keys.every(k => ["version","decision","score","summary","evidence","replan"].includes(k))
            && (!keys.includes("score") || Number.isInteger(value.score) && value.score >= 0 && value.score <= 100)) {
        const sections = ["## " + tr("结论"), tr(value.decision === 1 ? "通过" : "需返工")];
        if (typeof value.score === "number") sections.push("**" + tr("评分") + "：" + value.score + " / 100**");
        sections.push("## " + tr("正文"), value.summary);
        const details = Verdict.sections(value, tr);
        if (details === null) return "```json\n" + literalJson(source) + "\n```";
        return sections.concat(details).join("\n\n");
    }
    if (value.version === 1 && Array.isArray(value.tasks)
            && value.tasks.length >= 1 && value.tasks.length <= 12
            && keys.every(k => ["version","tasks"].includes(k))
            && value.tasks.every(t => t && typeof t.title === "string" && typeof t.prompt === "string"
                && typeof t.key === "string" && /^[A-Za-z][A-Za-z0-9_-]{0,31}$/.test(t.key) && Array.isArray(t.dependencies)
                && t.dependencies.every(d => typeof d === "string" && /^[A-Za-z][A-Za-z0-9_-]{0,31}$/.test(d))
                && Object.keys(t).every(k => ["key","title","prompt","dependencies"].includes(k)))) {
        return value.tasks.map((task,index) => "## " + (index+1) + ". " + task.title.replace(/[\r\n]/g," ")
            + "\n\n" + tr("任务标识") + "：`" + task.key + "`"
            + "\n\n" + tr("前置任务") + "：" + (task.dependencies.length ? task.dependencies.join(", ") : tr("无"))
            + "\n\n" + task.prompt).join("\n\n---\n\n");
    }
    return "```json\n" + literalJson(source) + "\n```";
}

// 排版生成的标题、编号和状态不是原文。跨段选区也要提示，原文合法性仍由存储层核对。
function generatedLabel(source, selection, tr) {
    if (Receipt.read(source)?.tagged)
        return !source.includes(selection.trim()) && ["已验","未验","变更说明"].some(s => selection.includes(tr(s)))
    let value
    try { value = JSON.parse(source) } catch (e) { return false }
    const text = selection.trim()
    if (!text || value?.version !== 1 || source.includes(text)) return false
    const labels = []
    if (Array.isArray(value.tasks) && value.tasks.length <= 12) {
        if (format(source, tr).startsWith("```json")) return false
        value.tasks.forEach((task, index) => {
            labels.push((index + 1) + ". " + task.title.replace(/[\r\n]/g, " "),
                        tr("任务标识") + "：" + task.key,
                        tr("前置任务") + "：" + (task.dependencies.length ? task.dependencies.join(", ") : tr("无")))
        })
        labels.push(tr("任务标识"), tr("前置任务"))
    } else if (value.decision === 3 && [1,2,3].includes(value.need)) {
        labels.push(tr("待补证"),tr("复核要求"),Verdict.need(value.need,tr))
    } else if (typeof value.summary === "string" && [1,2].includes(value.decision)) {
        if (value.summary.includes(text)) return false
        labels.push(tr("验收证据"),tr("核对项"),tr("实际结果"),tr("返工原因"),tr("修正方案"),tr("复核要求"),tr("关联任务"),"SHA-256")
        labels.push(tr("正文"), tr("结论"), tr(value.decision === 1 ? "通过" : "需返工"))
        if (Number.isInteger(value.score)) labels.push(tr("评分") + "：" + value.score + " / 100")
    }
    return labels.some(label => label.includes(text) || text.includes(label))
}
