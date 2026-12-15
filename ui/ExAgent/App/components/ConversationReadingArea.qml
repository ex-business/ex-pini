pragma ComponentBehavior: Bound
import QtQuick

// 阅读与对话各保留一个实例。窄窗覆盖时冻结对话宽度，避免回收列表、丢失选区和草稿。
Item {
    id: area
    default property alias conversation: body.data
    property alias reader: dock.data
    property int readerWidth: 424
    property bool reading: false
    property bool expanded: false
    readonly property bool canResize: width >= 1000
    readonly property bool documentOnly: reading && (expanded || !canResize)
    onReadingChanged: if (!reading) expanded = false
    data: [
        Item {
            id: body
            width: Math.max(0, area.width - (area.reading && !area.documentOnly ? area.readerWidth : 0))
            height: area.height
            enabled: !area.documentOnly
            opacity: area.documentOnly ? 0 : 1
            clip: area.reading
        },
        Item {
            id: dock
            visible: area.reading
            x: area.documentOnly ? 0 : area.width - width
            width: area.documentOnly ? area.width : area.readerWidth
            height: area.height
            clip: true
        }
    ]
}
