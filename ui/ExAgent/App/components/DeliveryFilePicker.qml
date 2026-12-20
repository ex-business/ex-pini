import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design

// 目录只展示当前调用方已授权的清单。选择后由来源复核版本与权限，再交给工作区插件。
ColumnLayout {
    id: browser
    required property var files
    required property var controller
    property var target: null
    property bool hasReport: false
    property bool closable: false
    signal closeRequested()
    // 关闭面板与取消文件选择分开，避免把关闭误作返回上级。
    component PanelClose: Design.IconButton {
        iconName: "close"
        tooltip: Design.UiText.get("关闭文件面板")
    }
    property alias report: body.data
    property string scope: ""
    property bool directoryOpen: true
    readonly property bool viewing: hasReport || !!target
    readonly property bool wide: width >= 760
    readonly property bool showTree: files.length > 0 && (!viewing || (wide ? directoryOpen : narrowOpen))
    property bool narrowOpen: false
    property var collapsed: ({})
    signal requested(var item)
    spacing: 6
    onScopeChanged: { collapsed = ({}); filter.clear(); narrowOpen = false }
    onWideChanged: narrowOpen = false
    function select(item) {
        requested(item)
        if (target || !item) narrowOpen = false
    }
    function imageFile(file) { return /\.(png|jpe?g|webp|svg|gif|bmp|heic|heif)$/i.test(file) }
    function label(f) {
        const title = f.caption || (!f.group && f.title) || ""
        return title && title !== f.file ? title + " · " + f.file : f.file
    }
    function current(f) {
        return !!f && !!target && target.file === f.file && (!f.task || target.threadArtifact === f.task)
    }
    readonly property var images: files.filter(f => imageFile(f.file))
    readonly property var rows: {
        const query = filter.text.trim().toLowerCase()
        const result = []
        const groups = new Map()
        for (const f of files) {
            if (query && !(label(f) + " " + (f.group || "")).toLowerCase().includes(query)) continue
            // 用任务标识分组，同名文件和相同职位不会跨任务串选。
            const key = f.group ? f.task : ""
            if (!groups.has(key)) groups.set(key, [])
            groups.get(key).push(f)
        }
        for (const [key, list] of groups) {
            if (key) {
                const open = !!query || !collapsed[key]
                result.push({key, name:list[0].group, open})
                if (!open) continue
            }
            for (const f of list) result.push({item:f, name:label(f), nested:!!key})
        }
        return result
    }

    component Filter: TextField {
        implicitHeight: 28
        placeholderText: Design.UiText.get("筛选当前目录…")
        font.pixelSize: 12
        color: Design.Theme.text
        leftPadding: 28
        background: Rectangle {
            radius: Design.Theme.controlRadius
            color: Design.Theme.background
            border.color: Design.Theme.border
            Design.Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: "search"; width: 13; height: 13 }
        }
    }
    component Entry: Button {
        id: row
        property bool folder: false
        property bool opened: false
        property bool nested: false
        property bool selected: false
        property string glyph: "file"
        property alias actions: trailing.data
        height: 32
        leftPadding: nested ? 26 : 10
        rightPadding: 6
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        ToolTip.visible: hovered && title.truncated
        ToolTip.delay: 450
        ToolTip.text: text.replace(/&/g,"&amp;").replace(/</g,"&lt;")
        background: Rectangle {
            radius: Design.Theme.controlRadius
            Design.HoverTint on color {}
            color: row.selected ? Design.Theme.selected : row.hovered ? Design.Theme.hover : Qt.alpha(Design.Theme.hover,0)
        }
        contentItem: RowLayout {
            spacing: 6
            Design.Icon { visible: row.folder; name: row.opened ? "down" : "right"; implicitWidth: 13; implicitHeight: 13 }
            Design.Icon { name: row.folder ? "folder" : row.glyph; implicitWidth: 16; implicitHeight: 16 }
            Text {
                id: title
                text: row.text; textFormat: Text.PlainText
                Layout.fillWidth: true; Layout.minimumWidth: 0
                elide: Text.ElideMiddle; font.pixelSize: 13; color: Design.Theme.text
            }
            RowLayout { id: trailing; spacing: 0; visible: children.length > 0 }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: browser.files.length > 0
        Design.DialogAction {
            text: Design.UiText.format("文件目录 · %1", [browser.files.length])
            quiet: !browser.viewing
            enabled: browser.viewing
            onClicked: {
                if (browser.wide) browser.directoryOpen = !browser.directoryOpen
                else browser.narrowOpen = !browser.narrowOpen
            }
        }
        Item { Layout.fillWidth: true }
        Design.DialogAction {
            visible: browser.images.length > 0
            text: Design.UiText.format("预览图片 · %1", [browser.images.length])
            onClicked: {
                const i = browser.images.findIndex(f => browser.current(f))
                browser.select(browser.images[(i+1) % browser.images.length])
            }
        }
        PanelClose { visible: browser.closable; onClicked: browser.closeRequested() }
    }
    RowLayout {
        visible: browser.showTree
        Layout.fillWidth: true
        Filter { id: filter; Layout.fillWidth: true; Layout.minimumWidth: 0 }
        Design.IconButton { visible: !!filter.text; iconName: "close"; tooltip: Design.UiText.get("清空筛选"); onClicked: filter.clear() }
    }
    SplitView {
        Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumWidth: 0
        orientation: browser.wide ? Qt.Horizontal : Qt.Vertical
        handle: Design.ConversationReadingArea.Divider {}
        ListView {
            id: tree
            visible: browser.showTree
            SplitView.fillWidth: !browser.viewing
            SplitView.fillHeight: !browser.viewing || browser.wide
            SplitView.preferredWidth: 220; SplitView.minimumWidth: 120
            SplitView.preferredHeight: 160; SplitView.minimumHeight: 64
            clip: true
            model: browser.rows
            ScrollBar.vertical: ScrollBar { width: 5 }
            header: Entry {
                width: tree.width; height: browser.hasReport ? 32 : 0; visible: height > 0
                text: Design.UiText.get("任务成果")
                selected: !browser.target
                onClicked: browser.select(null)
            }
            delegate: Entry {
                required property var modelData
                width: tree.width
                text: modelData.name
                folder: !!modelData.key
                opened: !!modelData.open
                nested: !!modelData.nested
                glyph: browser.imageFile(modelData.item?.file || "") ? "image" : "file"
                selected: !folder && browser.current(modelData.item)
                onClicked: {
                    if (!folder) { browser.select(modelData.item); return }
                    // 清空筛选会重建目录行，先取出当前组的状态。
                    const key = modelData.key
                    const wasOpen = opened
                    if (filter.text.trim()) filter.clear()
                    const next = Object.assign({}, browser.collapsed)
                    next[key] = wasOpen
                    browser.collapsed = next
                }
            }
            footer: Label {
                width: tree.width; visible: !tree.count; height: visible ? implicitHeight : 0
                text: Design.UiText.get("没有匹配项，可清空筛选或进入其他目录。")
                color: Design.Theme.secondary; wrapMode: Text.Wrap
            }
        }
        Item {
            visible: browser.viewing
            SplitView.fillWidth: true; SplitView.fillHeight: true
            SplitView.minimumWidth: 220; SplitView.minimumHeight: 100
            clip: true
            Item { id: body; anchors.fill: parent; visible: !browser.target }
            Loader {
                anchors.fill: parent
                active: !!browser.target
                visible: active
                sourceComponent: Design.TaskFilePreview { controller: browser.controller; target: browser.target || ({}) }
            }
        }
    }
}
