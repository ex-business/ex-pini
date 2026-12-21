pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import ExAgent.Chat
// 只更新文本布局；用可见字符与行内偏移恢复视口，不重新挂载文档或重置选区。
QtObject {
    id: binding
    required property TextArea textEditor
    required property ScrollView viewport
    property bool active: true
    function refresh() {
        if(!active)return
        textEditor.tabStopDistance=EditorDisplayFormat.apply(textEditor.textDocument,textEditor.font)
    }
    property Connections fontUpdates: Connections {
        target:binding.textEditor
        enabled:binding.active
        function onFontChanged(){binding.refresh()}
    }
    property bool restoring:false
    property int position:0
    property real offset:0
    property real horizontal:0
    property Connections updates: Connections {
        target:EditorDisplayPreferences
        enabled:binding.active
        function onChanging() {
            binding.restoring=true
            const view=binding.viewport.contentItem
            binding.position=binding.textEditor.positionAt(binding.textEditor.padding,view.contentY+binding.textEditor.padding)
            binding.offset=view.contentY-binding.textEditor.positionToRectangle(binding.position).y
            binding.horizontal=view.contentX
        }
        function onChanged() { if(binding.restoring) binding.restoreTimer.restart() }
    }
    // 视图销毁时Timer随父对象取消，避免callLater闭包访问已卸载的编辑器。
    property Timer restoreTimer: Timer {
        interval:0
        onTriggered:{
            if(!binding.active)return
            binding.refresh()
            binding.textEditor.ensurePolished()
            const view=binding.viewport.contentItem
            const rect=binding.textEditor.positionToRectangle(binding.position)
            view.contentY=Math.max(0,Math.min(Math.max(0,view.contentHeight-view.height),rect.y+binding.offset))
            view.contentX=EditorDisplayPreferences.values.wrapMode===1 ? 0 : Math.max(0,Math.min(Math.max(0,view.contentWidth-view.width),binding.horizontal))
            binding.restoring=false
        }
    }
}
