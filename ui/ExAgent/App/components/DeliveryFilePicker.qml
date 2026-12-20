pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ExAgent.App as Design

// 只列出当前文档冻结的文件，不扫描工作区。图片入口也走相同的文件复核路径。
RowLayout {
    id: picker
    required property var files
    required property string selected
    signal requested(var item)
    readonly property var images: files.filter(f => /\.(png|jpe?g|webp|svg|gif|bmp|heic|heif)$/i.test(f.file))
    readonly property int selectedIndex: files.findIndex(f => f.file === selected) + 1
    function label(file) {
        return file.title && file.title !== file.file ? file.title + " · " + file.file : file.file
    }
    spacing: 8
    Design.DialogSelect {
        id: selector
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        model: [Design.UiText.get("任务成果")].concat(picker.files.map(f => picker.label(f)))
        currentIndex: picker.selectedIndex
        displayText: picker.selectedIndex ? picker.label(picker.files[picker.selectedIndex - 1]) : Design.UiText.format("文件目录 · %1", [picker.files.length])
        popupWidth: picker.width
        onActivated: index => {
            if (index >= 0 && index <= picker.files.length)
                picker.requested(index ? picker.files[index - 1] : null)
            currentIndex = Qt.binding(() => picker.selectedIndex)
        }
    }
    Design.DialogAction {
        visible: picker.images.length > 0
        text: Design.UiText.format("预览图片 · %1", [picker.images.length])
        onClicked: {
            const i = picker.images.findIndex(f => f.file === picker.selected)
            if (picker.images.length) picker.requested(picker.images[(i + 1) % picker.images.length])
        }
    }
}
