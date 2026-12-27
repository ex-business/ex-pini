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
    property bool preferReport: false
    // 只在首次进入该报告时临时收起目录。不写入公共布局偏好，之后尊重手动展开和定位文件。
    function openReport() {
        if (preferReport && hasReport && !target && shell.width > 0 && shell.width < 980)
            shell.expanded = false
    }
    Component.onCompleted: Qt.callLater(openReport)
    property bool closable: false
    signal closeRequested()
    property string title: Design.UiText.format("文件目录 · %1", [files.length])
    property bool canReturn: hasReport
    property alias report: body.data
    property string scope: ""
    readonly property var filter: shell.filter
    property var collapsed: ({})
    signal requested(var item)
    onScopeChanged: { collapsed = ({}); if (filter) filter.clear(); if (shell) shell.showContent(); Qt.callLater(openReport) }
    function select(item) {
        requested(item)
        if (target || !item) shell.showContent()
    }
    // 清空过滤并展开所属任务，等目录重排后再定位，避免跨任务同名文件误选。
    function locate() {
        filter.clear()
        collapsed = ({})
        Qt.callLater(function() {
            const index = browser.rows.findIndex(r => browser.current(r.item))
            if (index >= 0) shell.list.positionViewAtIndex(index, ListView.Contain)
        })
    }
    function imageFile(file) { return /\.(png|jpe?g|webp|svg|gif|bmp|heic|heif)$/i.test(file) }
    function label(f) {
        const title = f.caption || (!f.group && f.title) || ""
        return title && title !== f.file ? title + " · " + f.file : f.file
    }
    function current(f) {
        return !!f && !!target && (target.selectedPath || target.file) === f.file && (!f.task || target.threadArtifact === f.task)
    }
    readonly property var images: files.filter(f => imageFile(f.file))
    readonly property var rows: {
        const query = (filter?.text || "").trim().toLowerCase()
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

    Design.FileBrowser {
        id: shell
        Layout.fillWidth: true; Layout.fillHeight: true
        Layout.minimumWidth: 0; Layout.minimumHeight: 0
        title: browser.target?.selectedPath || browser.target?.file || browser.title
        hasDirectory: browser.files.length > 0
        heading: Design.DialogAction {
            visible: browser.preferReport && shell.hasDirectory && !shell.showTree && shell.width >= 440
            text: Design.UiText.format("文件 · %1", [browser.files.length])
            palette.windowText: Design.Theme.accent
            quiet: true
            onClicked: shell.showDirectory()
        }
        viewing: browser.hasReport || !!browser.target
        closable: browser.closable
        canLocate: !!browser.target
        modeSelector: loader.item?.modeSelector || null
        sourceToggle: loader.item?.sourceToggle === true
        onToggleSourceRequested: loader.item?.togglePreview()
        onLocateRequested: browser.locate()
        onCloseRequested: browser.closeRequested()
        navigation: RowLayout {
            spacing: 2
            Design.IconButton {
                visible: browser.canReturn && !!browser.target
                iconName: "back"
                tooltip: Design.UiText.get(browser.hasReport ? "返回文档" : "返回文件索引")
                onClicked: browser.select(null)
            }
            Design.IconButton {
                visible: browser.images.length > 0
                iconName: "image"
                tooltip: Design.UiText.format("预览图片 · %1", [browser.images.length])
                onClicked: {
                    const i = browser.images.findIndex(f => browser.current(f))
                    browser.select(browser.images[(i+1) % browser.images.length])
                }
            }
        }
        model: browser.rows
        listHeader: Design.FileBrowser.Entry {
            width: shell.list.width; height: browser.hasReport ? 32 : 0; visible: height > 0
            text: Design.UiText.get("任务成果")
            selected: !browser.target
            onClicked: browser.select(null)
        }
        delegate: Design.FileBrowser.Entry {
            required property var modelData
            width: shell.list.width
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
                if (browser.filter.text.trim()) browser.filter.clear()
                const next = Object.assign({}, browser.collapsed)
                next[key] = wasOpen
                browser.collapsed = next
            }
        }
        listFooter: Item {
            width: shell.list.width
            // 空态高度由内层文本测量，列表切换时不再从自身可见性推算高度。
            implicitHeight: shell.list.count ? 0 : emptyHint.implicitHeight
            Label {
                id: emptyHint
                width: parent.width
                visible: !shell.list.count
                text: Design.UiText.get("没有匹配项，可清空筛选或进入其他目录。")
                color: Design.Theme.secondary; wrapMode: Text.Wrap
            }
        }
        preview: Item {
            anchors.fill: parent
            Item { id: body; anchors.fill: parent; visible: !browser.target }
            Loader {
                id: loader
                anchors.fill: parent
                active: !!browser.target
                visible: active
                sourceComponent: Design.TaskFilePreview { controller: browser.controller; target: browser.target || ({}) }
            }
        }
    }
}
