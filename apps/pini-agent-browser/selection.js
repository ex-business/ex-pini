(function () {
    'use strict';
    // 只在用户点“引用选文”后读取选区。拒绝表单、可编辑区、不可见内容和越界选区。
    const selection = getSelection();
    if (!selection || selection.rangeCount !== 1 || selection.isCollapsed) return '';
    const excluded = 'input,textarea,select,form,[contenteditable],[inert],[hidden],[aria-hidden=true],script,style';
    if (document.activeElement?.closest(excluded)) return '';
    const range = selection.getRangeAt(0);
    const root = range.commonAncestorContainer;
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    let count = 0, size = 0;
    for (let part = root; part; part = walker.nextNode()) {
        if (++count > 2000) return '';
        if (part.nodeType !== Node.TEXT_NODE || !range.intersectsNode(part)) continue;
        const from = part === range.startContainer ? range.startOffset : 0;
        const to = part === range.endContainer ? range.endOffset : part.length;
        if (from >= to) continue;
        size += to - from;
        if (size > 2000) return '';
        const owner = part.parentElement;
        if (!owner || owner.closest(excluded)) return '';
        if (!part.substringData(from,to-from).trim()) continue;
        if (!owner.checkVisibility({opacityProperty:true,visibilityProperty:true})) return '';
        // 元素可见不等于字形可见。过滤透明的文字及 WebKit 独立填充色。
        const style = getComputedStyle(owner);
        const fill = style.webkitTextFillColor || style.color;
        if (fill === 'transparent' || /^rgba\(.+,\s*0(?:\.0+)?\)$/u.test(fill) ||
            /\/\s*0(?:\.0+)?%?\)$/u.test(fill)) return '';
        const check = document.createRange();
        check.setStart(part,from);
        check.setEnd(part,to);
        const rects = check.getClientRects();
        if (!rects.length) return '';
        for (const r of rects) {
            if (r.width < 1 || r.height < 4 || r.left < -1 || r.top < -1 ||
                r.bottom > innerHeight+1 || r.right > innerWidth+1 ||
                !owner.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2))) return '';
        }
    }
    return size ? selection.toString().replace(/\s+/gu,' ').trim() : '';
})()
