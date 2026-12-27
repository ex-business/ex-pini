pragma ComponentBehavior: Bound
import QtQuick
import QtCore as Core
import ExAgent.App as Design
import "PanelTree.js" as Tree

Item {
    id: layoutHost
    readonly property int splitGap: Tree.splitGap
    required property var titles
    property var minimumSizes: ({})
    required property var makeDefault
    required property var initialHidden
    property var optionalTabs: ({})
    property var tree: null
    property var hidden: []
    property var suppressed: []
    property bool arranging: false
    property bool inherited: false
    property bool customized: false
    property bool railAdjusted: false
    property int defaultRail: 0
    property int railPixels: 0
    // 未记录像素值的旧布局继续按比例恢复，直到用户主动调整导航。
    readonly property int preferredRail: customized || arranging ? 0 : railAdjusted ? railPixels : defaultRail
    function restoreRail(saved) {
        railAdjusted = !!saved && saved.railAdjusted !== false
        railPixels = railAdjusted && Number.isSafeInteger(saved.railPixels)
                     && saved.railPixels > 0 && saved.railPixels <= 32768 ? saved.railPixels : 0
    }
    property string scopeKey: ""
    property string recoveryNotice: ""
    property string dragging: ""
    property var destination: null
    property int fileVisibilityIntent: 0 // 旧版布局缺少此字段时保持自动策略。
    readonly property var positions: Tree.geometry(tree, hidden.concat(arranging ? [] : suppressed),width,height,arranging,minimumSizes, preferredRail)
    PanelMoveDialog {
        id: moveDialog
        titles: layoutHost.titles
        onMoveRequested: (sourceId,targetId,side) => layoutHost.movePanel(sourceId,targetId,side)
    }
    LayoutPreferences { id: preferences; host: layoutHost }
    function configure() { preferences.open() }
    function chooseMove() { moveDialog.begin() }
    Core.Settings { id: prefs; category: "WorkspacePanels" }

    function store() {
        if (!tree || !scopeKey || inherited) return
        prefs.setValue(scopeKey,JSON.stringify({version:1,tree,hidden,customized,railAdjusted,railPixels,fileVisibilityIntent}))
        prefs.sync()
    }
    function restore(key: string) {
        const next = "layout-" + Qt.md5(key)
        if (next === scopeKey) return
        store()
        scopeKey = next
        const ids = Object.keys(titles)
        let saved = null
        recoveryNotice = ""
        const raw = prefs.value(next,"null")
        try { saved = JSON.parse(raw) } catch (e) {}
        if (raw !== "null" && !validSaved(saved)) {
            // 损坏数据先保留原始副本，再回退；不把异常布局带入几何计算。
            prefs.setValue(next + "-recovery-" + Date.now(), raw)
            recoveryNotice = Design.UiText.get("当前布局无效，已保留原始配置并恢复默认布局。")
            saved = null
        }
        inherited = !saved
        if (!saved) {
            saved = readGlobalDefault()
        }
        // 新插件作为隐藏页签加入旧布局，保留用户拆分的比例、顺序和选中页。
        if (saved && saved.version === 1 && Array.isArray(saved.hidden)) {
            const additions = Object.keys(optionalTabs)
            if (additions.length && Tree.validate(saved.tree,ids.filter(id=>!additions.includes(id)))) {
                for (const id of additions) {
                    if (Tree.appendTab(saved.tree,optionalTabs[id],id)) saved.hidden.push(id)
                }
            }
        }
        const valid = saved && saved.version === 1 && Tree.validate(saved.tree,ids)
                && Array.isArray(saved.hidden) && saved.hidden.every(id => ids.includes(id)) && saved.hidden.length < ids.length
        dragging = ""; destination = null; arranging = false
        fileVisibilityIntent = valid && [0,1,2].includes(saved.fileVisibilityIntent) ? saved.fileVisibilityIntent : 0
        customized = valid && saved.customized === true
        // 老布局未记录拖动标记，保留原比例，重置后再使用标准导航宽度。
        restoreRail(valid ? saved : null)
        hidden = valid ? saved.hidden : initialHidden.slice()
        tree = valid ? saved.tree : makeDefault(false)
    }
    function readGlobalDefault() {
        const raw = prefs.value("global-default","null")
        let saved = null
        try { saved = JSON.parse(raw) } catch(e) {}
        if (raw !== "null" && !validSaved(saved)) {
            prefs.setValue("global-default-recovery-" + Date.now(),raw); prefs.sync()
            recoveryNotice = Design.UiText.get("全局默认布局无效，已保留原始配置并使用内置布局。")
        }
        return validSaved(saved) ? saved : null
    }
    function validSaved(saved) {
        const ids = Object.keys(titles)
        return saved && saved.version === 1 && (Tree.validate(saved.tree,ids) || Tree.validate(saved.tree,ids.filter(id => !Object.keys(optionalTabs).includes(id))))
            && Array.isArray(saved.hidden) && new Set(saved.hidden).size === saved.hidden.length
            && saved.hidden.every(id => ids.includes(id)) && !saved.hidden.includes("chat")
            && (saved.fileVisibilityIntent === undefined || [0,1,2].includes(saved.fileVisibilityIntent))
    }
    function applyPreset(id) {
        if (![0,1,2].includes(id)) return
        inherited = false
        dragging = ""; destination = null; arranging = false
        tree = makeDefault(true); customized = true
        hidden = Object.keys(optionalTabs).concat(id === 1 ? ["navigation","files"] : id === 2 ? ["navigation"] : [])
        fileVisibilityIntent = id === 1 ? 2 : 1
        store()
    }
    function saveGlobalDefault() {
        if (!validSaved({version:1,tree,hidden})) return
        prefs.setValue("global-default",JSON.stringify({version:1,tree,hidden,customized,railAdjusted,railPixels,fileVisibilityIntent})); prefs.sync()
        recoveryNotice = Design.UiText.get("已保存全局默认；已有工作区覆盖保持优先。")
    }
    function inheritDefault() {
        inherited = true
        prefs.setValue(scopeKey,"null"); prefs.sync()
        dragging = ""; destination = null; arranging = false
        let saved = readGlobalDefault()
        if (validSaved(saved)) {
            const ids = Object.keys(titles), additions = Object.keys(optionalTabs)
            if (!Tree.validate(saved.tree,ids)) {
                for (const id of additions) {
                    if (Tree.appendTab(saved.tree,optionalTabs[id],id) && !saved.hidden.includes(id)) saved.hidden.push(id)
                }
            }
        }
        const valid = validSaved(saved) && Tree.validate(saved.tree,Object.keys(titles))
        fileVisibilityIntent = valid && [0,1,2].includes(saved.fileVisibilityIntent) ? saved.fileVisibilityIntent : 0
        customized = valid && saved.customized === true
        // 老布局未记录拖动标记，保留原比例，重置后再使用标准导航宽度。
        restoreRail(valid ? saved : null)
        hidden = valid ? saved.hidden : initialHidden.slice()
        tree = valid ? saved.tree : makeDefault(true)
    }
    function resetLayout() {
        inherited = false
        dragging = ""; destination = null
        fileVisibilityIntent = 0
        restoreRail(null); customized = false; hidden = Object.keys(optionalTabs); tree = makeDefault(true)
        store()
    }
    function showPanel(id: string) {
        if (!tree) return
        const reveal = hidden.includes(id)
        const activate = !Tree.isActive(tree, id)
        // 已显示的页签不重建布局树或同步写盘。首次固化继承布局和显式文件意图仍要保存。
        if (!inherited && !reveal && !activate && (id !== "files" || fileVisibilityIntent === 1)) return
        inherited = false
        if (id === "files") fileVisibilityIntent = 1
        if (reveal) hidden = hidden.filter(key => key !== id)
        if (activate) {
            const next = JSON.parse(JSON.stringify(tree))
            Tree.activate(next,id)
            tree = next
        }
        store()
    }
    function hidePanel(id: string) {
        if (!tree) return
        inherited = false
        if (id === "files") fileVisibilityIntent = 2
        if (!hidden.includes(id)) hidden = hidden.concat([id])
        store()
    }
    function togglePanel(id: string) {
        if (!positions.panels[id]) showPanel(id)
        else hidePanel(id)
    }
    function movePanel(source: string,target: string,side: int) {
        inherited = false
        if (!tree || source === target) return
        tree = Tree.place(tree,source,target,side)
        customized = true
        hidden = hidden.filter(id => id !== source && id !== target)
        store()
    }
    function hit(px: real,py: real,source: string): var {
        for (const group of positions.groups) {
            const x = px-group.x, y = py-group.y
            if (x<0 || y<0 || x>=group.w || y>=group.h) continue
            if (y < group.bar) {
                const tabWidth = group.w/group.tabs.length
                const index = Math.min(group.tabs.length-1,Math.floor(x/tabWidth))
                const target = group.tabs[index]
                return target === source ? null : {target,side:x%tabWidth < tabWidth/2 ? 5 : 0,
                    x:group.x+index*tabWidth,y:group.y,w:tabWidth,h:group.bar}
            }
            const rx = x/group.w, ry = (y-group.bar)/Math.max(1,group.h-group.bar)
            const edge = Math.min(rx,1-rx,ry,1-ry)
            const side = edge > 0.24 ? 0 : edge === rx ? 1 : edge === 1-rx ? 2 : edge === ry ? 3 : 4
            const target = group.active !== source ? group.active : group.tabs.find(id => id !== source)
            if (!target) return null
            return {target,side,x:group.x+(side===2 ? group.w/2 : 0),y:group.y+(side===4 ? group.h/2 : 0),
                w:side===1 || side===2 ? group.w/2 : group.w,h:side===3 || side===4 ? group.h/2 : group.h}
        }
        return null
    }
    Repeater {
        model: layoutHost.positions.groups.length
        delegate: Row {
            id: header
            required property int index
            readonly property var group: layoutHost.positions.groups[index]
            x: group.x; y: group.y; width: group.w; height: group.bar
            visible: height > 0; z: 2
            Repeater {
                model: header.group.tabs.length
                delegate: Rectangle {
                    id: tab
                    required property int index
                    readonly property string key: header.group.tabs[index] || ""
                    width: header.width / header.group.tabs.length
                    height: header.height
                    color: header.group.active === key ? Design.Theme.selected : Design.Theme.sidebar
                    Text {
                        anchors.centerIn: parent; width: parent.width-8; horizontalAlignment: Text.AlignHCenter
                        text: Design.UiText.get(layoutHost.titles[tab.key] || ""); elide: Text.ElideRight
                        color: Design.Theme.text; font.pixelSize: Design.Theme.captionSize
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width; height: 2
                        visible: header.group.tabs.length > 1 && header.group.active === tab.key
                        color: Design.Theme.accent
                    }
                    MouseArea {
                        id: mouse
                        anchors.fill: parent; hoverEnabled: true; preventStealing: true
                        activeFocusOnTab: true
                        Accessible.role: Accessible.PageTab
                        Accessible.selected: header.group.active === tab.key
                        Accessible.name: Design.UiText.get(layoutHost.titles[tab.key] || "")
                        Accessible.onPressAction: layoutHost.showPanel(tab.key)
                        Keys.onSpacePressed: layoutHost.showPanel(tab.key)
                        Keys.onReturnPressed: layoutHost.showPanel(tab.key)
                        cursorShape: layoutHost.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        property point start
                        property string source: ""
                        onPressed: event => {
                            source = tab.key
                            start = mapToItem(layoutHost,event.x,event.y)
                            forceActiveFocus(Qt.MouseFocusReason)
                        }
                        onPositionChanged: event => {
                            if (!pressed) return
                            const p = mapToItem(layoutHost,event.x,event.y)
                            if (!layoutHost.dragging && Math.hypot(p.x-start.x,p.y-start.y)<mouse.drag.threshold) return
                            layoutHost.dragging = source
                            layoutHost.destination = layoutHost.hit(p.x,p.y,source)
                        }
                        onReleased: event => {
                            const sourceId = source, moved = !!layoutHost.dragging
                            const p = mapToItem(layoutHost,event.x,event.y)
                            const dst = moved ? layoutHost.hit(p.x,p.y,sourceId) : null
                            layoutHost.dragging = ""; layoutHost.destination = null
                            if (dst) layoutHost.movePanel(sourceId,dst.target,dst.side)
                            else if (!moved) layoutHost.showPanel(sourceId)
                        }
                        onCanceled: { layoutHost.dragging = ""; layoutHost.destination = null }
                    }
                }
            }
        }
    }
    Repeater {
        model: layoutHost.positions.handles.length
        delegate: Rectangle {
            id: divider
            required property int index
            readonly property var info: layoutHost.positions.handles[index]
            x: info.x; y: info.y; width: info.w; height: info.h; z: 3
            color: "transparent"
            Design.ConversationReadingArea.Divider {
                anchors.fill: parent
                horizontal: divider.info.hor
                highlighted: grip.pressed || grip.containsMouse
                dragging: grip.pressed
            }
            MouseArea {
                id: grip
                anchors.fill: parent; hoverEnabled: true; preventStealing: true
                cursorShape: divider.info.hor ? Qt.SplitHCursor : Qt.SplitVCursor
                Accessible.role: Accessible.Separator
                Accessible.name: Design.UiText.get("调整面板大小")
                property real offset
                onPressed: event => { offset = divider.info.hor ? event.x : event.y }
                onPositionChanged: event => {
                    if (!pressed) return
                    const info = divider.info, p = mapToItem(layoutHost,event.x,event.y)
                    const size = Math.max(info.low,Math.min(info.high,(info.hor?p.x:p.y)-info.origin-offset))
                    if (info.total <= 0) return
                    layoutHost.inherited = false
                    if (info.rail && !layoutHost.customized) {
                        layoutHost.railPixels = Math.round(size)
                        layoutHost.railAdjusted = true
                    }
                    layoutHost.tree = Tree.resize(layoutHost.tree,info.path,size/info.total)
                }
                onDoubleClicked: {
                    // 只重置导航，不改变文件区、会话或其他停靠面板。
                    if (!divider.info.rail || layoutHost.customized || layoutHost.arranging) return
                    layoutHost.inherited = false
                    layoutHost.restoreRail(null)
                    layoutHost.store()
                }
                onReleased: layoutHost.store()
            }
        }
    }
    Rectangle {
        z: 4; visible: !!layoutHost.destination
        x: layoutHost.destination?.x || 0; y: layoutHost.destination?.y || 0
        width: layoutHost.destination?.w || 0; height: layoutHost.destination?.h || 0
        color: Qt.alpha(Design.Theme.accent,0.13); border.color: Design.Theme.accent
    }
}
