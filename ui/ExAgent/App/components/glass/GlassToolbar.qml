pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import ExAgent.App as Design

Item {
    id: bar
    required property int mode
    required property string projectTitle
    required property string phase
    required property bool editing
    property bool needsAttention: false
    signal modePicked(int next)
    signal layoutRequested()
    signal widgetsRequested()
    signal settingsRequested()
    signal projectRequested()
    readonly property bool narrow: width < Math.max(730,Design.Theme.bodySize*42)
    readonly property bool tiny: width < 470
    readonly property bool animate: Design.Theme.motionEnabled && Design.InteractionMotion.allowed
    implicitHeight: narrow ? 91 : 110
    Row {
        visible: !bar.narrow && (!bar.Window.window || bar.Window.window.width - bar.width < 180)
        height: 46
        spacing: 9
        Design.BrandMark { width: 31; height: 46; navigationMark: true }
        Label { text: "Pini Agent"; color: Design.Theme.text; font.pixelSize: Design.Theme.displaySize; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter }
        Label { text: "08"; padding: 4; color: Design.Theme.secondary; font.pixelSize: Design.Theme.compactSize; anchors.verticalCenter: parent.verticalCenter; background: Rectangle { radius: 6; color: "transparent"; border.color: Qt.alpha(Design.Theme.secondary,.20) } }
    }
    Rectangle {
        id: segment
        x: bar.narrow ? 0 : Math.round((bar.width-width)/2)
        height: bar.narrow ? 41 : 46
        width: Math.max(0,Math.min(bar.width - 46,bar.tiny ? 228 : bar.narrow ? 296 : 342))
        color: Qt.alpha(Design.Theme.surface,Design.WorkbenchPreferences.solidPanels ? 1 : .54)
        border.color: Qt.alpha(Design.Theme.text,.07)
        radius: height/2
        Rectangle {
            width: (segment.width - 10)/3; height: segment.height - 10; y: 5
            x: 5 + bar.mode * width
            radius: height/2
            color: Design.Theme.dark ? Design.Theme.railSelected : "#fcfdff"
            Design.GlassMotion on x { enabled: bar.animate }
        }
        Row {
            anchors.fill: parent; anchors.margins: 5
            Repeater {
                model: [ "工作台", "协作", "专注" ]
                delegate: AbstractButton {
                    id: choice
                    required property int index
                    required property string modelData
                    text: Design.UiText.get(modelData)
                    width: (segment.width - 10)/3; height: segment.height - 10
                    Accessible.name: text
                    Accessible.checked: bar.mode === index
                    onClicked: if (index !== bar.mode) bar.modePicked(index)
                    property color tone: bar.mode === index ? Design.Theme.railFocus : Design.Theme.secondary
                    contentItem: RowLayout {
                        spacing: bar.tiny ? 0 : 6
                        Item {Layout.fillWidth: true}
                        Design.Icon {visible:!bar.tiny;name:["grid","team","zoom"][choice.index]; color:choice.tone}
                        Label {
                            text: choice.text; color: choice.tone; font.pixelSize: Math.min(Design.Theme.bodySize,bar.tiny?14:17)
                            font.weight: Font.DemiBold
                        }
                        Item {Layout.fillWidth: true}
                    }
                    background: Rectangle {
                        radius: height/2
                        color: choice.hovered && choice.index !== bar.mode ? Qt.alpha(Design.Theme.accent,.07) : "transparent"
                        border.color: choice.visualFocus ? Design.Theme.accent : "transparent"
                    }
                }
            }
        }
    }
    component LayoutAction: AbstractButton {
        id: command
        required property string glyph
        property bool primary: false
        readonly property color ink: primary ? Design.Theme.readableForeground(Design.Theme.accent, Qt.rgba(1,1,1,1), Design.Theme.surface) : Design.Theme.text
        implicitWidth: contentItem.implicitWidth + (bar.narrow ? 18 : 26)
        implicitHeight: Math.max(34, Design.Theme.bodySize + 18)
        hoverEnabled: true
        Accessible.name: text
        transform: Design.PressFeedback { button: command }
        contentItem: RowLayout {
            spacing: 6
            Item {Layout.fillWidth:true}
            Design.Icon { visible: !bar.tiny; name: command.glyph; color: command.ink }
            Label { text: command.text; font.pixelSize: Design.Theme.bodySize; font.weight: Font.Medium; color: command.ink }
            Item {Layout.fillWidth:true}
        }
        background: Rectangle {
            radius: 12
            color: command.primary ? (command.hovered ? Qt.darker(Design.Theme.accent,1.07) : Design.Theme.accent)
                : Qt.alpha(Design.Theme.surface, command.hovered || Design.WorkbenchPreferences.solidPanels ? 1 : .72)
            border.color: command.visualFocus ? Design.Theme.text : Qt.alpha("white",Design.Theme.dark ? .14 : .62)
            Behavior on color { enabled: bar.animate; ColorAnimation { duration: 110 } }
        }
    }
    Design.IconButton {
        id: customize
        implicitWidth: 38; implicitHeight: 38
        iconColor: Design.Theme.railFocus
        background: Rectangle {
            radius: height/2
            color: Qt.alpha(Design.Theme.surface, customize.hovered || Design.WorkbenchPreferences.solidPanels ? 1 : .66)
            border.color: customize.visualFocus ? Design.Theme.railFocus : Qt.alpha("white",Design.Theme.dark ? .14 : .62)
            Behavior on color { enabled: bar.animate; ColorAnimation { duration: 110 } }
        }
        x: bar.width-width; anchors.verticalCenter: segment.verticalCenter
        iconName: "settings"; tooltip: Design.UiText.get("工作台外观")
        onClicked: options.open()
    }
    RowLayout {
        anchors.left: parent.left; anchors.right: parent.right
        anchors.bottom: parent.bottom; anchors.bottomMargin: bar.narrow?6:12
        spacing: 8
        AbstractButton {
            id: labelButton
            // 长项目名先省略，给阶段、编辑和添加保留完整点击区。
            Layout.maximumWidth: Math.max(0,bar.width - 8 - (badge.visible ? badge.width + 8 : 0)
                - (bar.mode === 0 ? edit.implicitWidth + add.implicitWidth + 16 : 0))
            Layout.minimumWidth: 0
            Accessible.name: bar.projectTitle
            onClicked: bar.projectRequested()
            contentItem: RowLayout {
                spacing: 5
                Label { Layout.fillWidth:true; Layout.minimumWidth:0; textFormat:Text.PlainText; elide: Text.ElideRight; text:bar.projectTitle; font.pixelSize:Math.min(26,Design.Theme.displaySize + (bar.narrow?0:3));font.weight:Font.DemiBold;color:Design.Theme.text }
                Design.Icon {name:"down";color:Design.Theme.secondary}
            }
            background: Rectangle { radius:8; color:labelButton.hovered?Qt.alpha(Design.Theme.surface,.45):"transparent";border.color: labelButton.visualFocus ? Design.Theme.accent:"transparent" }
        }
        Label {
            id: badge
            visible: !bar.narrow && !!bar.phase
            Layout.maximumWidth: Math.min(210,bar.width*.25)
            elide: Text.ElideRight; maximumLineCount: 1
            padding: 6; leftPadding:23; rightPadding:11; text:bar.phase
            textFormat: Text.PlainText; color: Design.Theme.text; font.pixelSize: Design.Theme.captionSize
            background: Rectangle {
                radius:height/2
                color: Qt.alpha(Design.Theme.surface,Design.WorkbenchPreferences.solidPanels ? 1 : .65)
                Rectangle {
                    x: 10; anchors.verticalCenter: parent.verticalCenter
                    width: 7; height: 7; radius: 4
                    color: bar.needsAttention ? Design.Theme.warning : Design.Theme.accent
                }
            }
        }
        Item {Layout.fillWidth:true;Layout.minimumWidth:0}
        LayoutAction {
            id: edit
            visible: bar.mode === 0
            text: Design.UiText.get(bar.editing ? "完成" : bar.tiny ? "编辑" : "编辑布局")
            glyph: bar.editing ? "check" : "edit"
            onClicked: bar.layoutRequested()
        }
        LayoutAction {
            id: add
            visible: bar.mode === 0
            primary: true; glyph:"plus"
            text: Design.UiText.get(bar.tiny ? "组件" : "管理组件")
            onClicked: bar.widgetsRequested()
        }
    }
    Popup {
        id: options
        x: Math.max(0,bar.width-width); y: 46
        width: Math.min(300,bar.width)
        padding: 18; focus:true
        background: Rectangle { radius: 17; color: Design.Theme.surface; border.color:Design.Theme.border }
        contentItem: ColumnLayout {
            spacing: 9
            Label { text: Design.UiText.get("工作台外观"); font.pixelSize:Design.Theme.sectionSize; font.weight: Font.DemiBold; color:Design.Theme.text }
            Label { text: Design.UiText.get("面板不透明度") + "   " + Design.WorkbenchPreferences.glassFill + "%";color:Design.Theme.secondary }
            Slider { Layout.fillWidth:true; from:52; to:96; stepSize:1; value:Design.WorkbenchPreferences.glassFill; Accessible.name: Design.UiText.get("面板不透明度");enabled:!solid.checked;onMoved: Design.WorkbenchPreferences.glassFill=Math.round(value) }
            Label { text: Design.UiText.get("背景模糊") + "   " + Design.WorkbenchPreferences.glassBlur + " px";color:Design.Theme.secondary }
            Slider { Layout.fillWidth:true;from:0;to:48;stepSize:1;value:Design.WorkbenchPreferences.glassBlur;Accessible.name: Design.UiText.get("背景模糊");enabled:!solid.checked;onMoved:Design.WorkbenchPreferences.glassBlur=Math.round(value) }
            Switch { id:solid; text:Design.UiText.get("使用实色");checked:Design.WorkbenchPreferences.solidPanels;onToggled: Design.WorkbenchPreferences.solidPanels=checked }
            Design.DialogAction { Layout.fillWidth:true; text:Design.UiText.get("主题与动态效果"); onClicked:{options.close();bar.settingsRequested()} }
        }
    }
}
