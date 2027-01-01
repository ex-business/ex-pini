// 仅在 Chromium 的 ApplicationWorld 中运行。页面内容不能成为代码或决定动作种类。
(function (id, action, ref) {
    'use strict';
    const blocked = '[contenteditable]:not([contenteditable=false]),form,[aria-hidden=true],[inert],[hidden],[aria-disabled=true]';
    function inspect(node) {
        if (!node.isConnected || node.matches(':disabled') || node.closest(blocked) ||
            node.form || node.querySelector('input,select,textarea,[contenteditable]')) return null;
        const link = node instanceof HTMLAnchorElement;
        if (link) {
            const url = new URL(node.href, location.href);
            if (url.origin !== location.origin || !/^https?:$/.test(url.protocol) ||
                url.username || url.password || node.hasAttribute('download') ||
                (node.target && node.target !== '_self')) return null;
        } else if (!(node instanceof HTMLButtonElement)) return null;
        if (!node.checkVisibility({opacityProperty: true, visibilityProperty: true})) return null;
        const rect = node.getBoundingClientRect();
        const x = rect.left + rect.width / 2, y = rect.top + rect.height / 2;
        if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight || rect.width < 6 || rect.height < 6) return null;
        const hit = document.elementFromPoint(x, y);
        if (!hit || !node.contains(hit) || hit.closest('a,button') !== node) return null;
        // 仅收集可见标签。绝不读取输入值、隐藏字段、脚本或跨域框架。
        // innerText 仍可包含透明、偏移或被裁切的子标签。存在歧义时整个控件不参与分享。
        const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
        let parts = 0;
        while (walker.nextNode()) {
            const part = walker.currentNode;
            if (++parts > 64) return null;
            if (!part.data.trim()) continue;
            const parent = part.parentElement;
            if (parent.closest(blocked) || !parent.checkVisibility({opacityProperty:true,visibilityProperty:true})) return null;
            // 元素可见不等于字形可见。过滤透明的文字及 WebKit 独立填充色。
            const style = getComputedStyle(parent);
            const fill = style.webkitTextFillColor || style.color;
            if (fill === 'transparent' || /^rgba\(.+,\s*0(?:\.0+)?\)$/u.test(fill) ||
                /\/\s*0(?:\.0+)?%?\)$/u.test(fill)) return null;
            const range = document.createRange();
            range.selectNodeContents(part);
            const boxes = range.getClientRects();
            if (!boxes.length) return null;
            for (const box of boxes) {
                if (box.width < 1 || box.height < 4 || box.left < Math.max(0,rect.left)-1 ||
                    box.right > Math.min(innerWidth,rect.right)+1 || box.top < Math.max(0,rect.top)-1 ||
                    box.bottom > Math.min(innerHeight,rect.bottom)+1 ||
                    !node.contains(document.elementFromPoint(box.x+box.width/2,box.y+box.height/2))) return null;
            }
        }
        const text = node.innerText.replace(/\s+/gu,' ').trim();
        if (!text || text.length > 96 || /[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069]/u.test(text)) return null;
        return {text, kind: link ? 1 : 2, url: link ? node.href : '',
            bounds: [rect.x,rect.y,rect.width,rect.height].map(n => Math.round(n))};
    }
    // 只在文档本身不能滚动时选择覆盖视口中心的主滚动容器，不跨入子框架和输入区。
    function scroller() {
        const root = document.scrollingElement;
        if (root && root.scrollHeight > root.clientHeight + 1) return root;
        for (let node = document.elementFromPoint(innerWidth/2,innerHeight/2);
             node && node !== root; node = node.parentElement) {
            if (node.clientHeight < innerHeight / 3 || node.clientWidth < innerWidth / 3 ||
                node.scrollHeight <= node.clientHeight + 1 || node.closest(blocked) ||
                !/^(auto|scroll)$/.test(getComputedStyle(node).overflowY)) continue;
            return node;
        }
        return root;
    }
    const previous = globalThis.__piniCapture;
    if (previous && (!action || (action !== -1 && previous.id === id))) {
        for (const entry of previous.nodes) entry.watch.disconnect();
        delete globalThis.__piniCapture;
    }
    if (action === -2) return true;
    if (!action) {
        const nodes = [], items = [];
        const candidates = document.querySelectorAll('a[href],button');
        for (let i=0; i<Math.min(1200,candidates.length) && items.length<36; ++i) {
            let info = null;
            try { info = inspect(candidates[i]); } catch (_) { continue; }
            if (!info) continue;
            // 同一行可能被虚拟列表复用。只监听本地变动，不采集或传输行数据。
            const node = candidates[i];
            const row = node.closest('tr,li,[role="row"],[data-id],article') || node;
            const entry = {node, row, info, parent:node.parentNode, changed:false};
            entry.watch = new MutationObserver(() => { entry.changed = true; entry.watch.disconnect(); });
            entry.watch.observe(row,{attributes:true,childList:true,subtree:true,characterData:true});
            nodes.push(entry);
            items.push({kind:info.kind, text:info.text});
        }
        // 真实引用只留在隔离世界，既不在页面加属性，也不向模型公开选择器或链接参数。
        const area = scroller();
        globalThis.__piniCapture = {id, nodes, href:location.href, x:scrollX, y:scrollY, w:innerWidth, h:innerHeight,
            area, top:area?.scrollTop, left:area?.scrollLeft};
        return {id,items};
    }
    const shot = previous;
    if (!shot || shot.id !== id || location.href !== shot.href || scrollX !== shot.x ||
        scrollY !== shot.y || innerWidth !== shot.w || innerHeight !== shot.h ||
        shot.area !== scroller() || shot.area?.scrollTop !== shot.top || shot.area?.scrollLeft !== shot.left) return false;
    if (ref === 0 && action === -1) return true;
    if (action === 2 || action === 3) {
        if (!shot.area) return false;
        shot.area.scrollBy({top:Math.round(shot.area.clientHeight * (action === 2 ? .75 : -.75)),behavior:'instant'});
        return shot.top !== shot.area.scrollTop;
    }
    const entry = shot.nodes[ref-1];
    if (!entry || entry.changed || !entry.row.contains(entry.node) || entry.node.parentNode !== entry.parent ||
        JSON.stringify(inspect(entry.node)) !== JSON.stringify(entry.info)) return false;
    // -1 仅在本地预览，禁止由动作协议申请。执行前再校验一次节点和命中区域。
    if (action === 1) entry.node.click();
    else if (action === 4 || action === -1) entry.node.animate([
        {outline:'3px solid #3866ff',outlineOffset:'3px'},
        {outline:'3px solid #3866ff',outlineOffset:'3px',offset:.7},
        {outline:'3px solid transparent',outlineOffset:'3px'}],
        {duration:action===-1?2400:1800});
    else return false;
    return true;
})
