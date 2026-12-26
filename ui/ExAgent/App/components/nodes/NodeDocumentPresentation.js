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
// JSON 页只给键名和独立字面量着色。先转义所有来源文字，不将字段值解释为 HTML 或链接。
function jsonPreview(source, size, theme) {
    const raw = source.trim().replace(/^\x60{3}json\r?\n/,"").replace(/\r?\n\x60{3}$/,"")
    if (!raw || raw.length > 131072) return null
    try { JSON.parse(raw) } catch (_) { return null }
    const formatted = literalJson(raw, 131072)
    const lines = formatted.split("\n")
    // 防止超长数组生成过多富文本段落。保留纯文本缩进和原文入口。
    if (lines.length > 2048 || formatted.length > 196608)
        return {rich:false, text:formatted}
    const height = Math.round(size * 1.75)
    const paint = (s, color) => '<span style="color:' + color + '">' + s + '</span>'
    const text = lines.map(line => {
        const safe = line.replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;")
        const parts = /^( *)(?:("(?:[^"\\]|\\.)*"): )?(.*)$/.exec(safe)
        if (!parts) return '<p style="white-space:pre-wrap">' + safe + '</p>'
        const key = parts[2] ? paint(parts[2],theme.accent) + ": " : ""
        const value = /^(?:true|false|null|-?[0-9][0-9eE.+-]*),?$/.test(parts[3]) ?
            paint(parts[3],theme.success) : parts[3]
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
