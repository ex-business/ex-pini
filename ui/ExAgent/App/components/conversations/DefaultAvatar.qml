pragma ComponentBehavior: Bound
import QtQuick

Image {
    id: root
    required property string identity
    property bool personal: false
    // 显示名决定缺省头像，不随列表排序、委托复用或语言切换重抽。
    readonly property int variant: {
        if (personal) return 0
        let seed = 0
        for (const c of identity.trim()) seed = (seed * 31 + c.codePointAt(0)) >>> 0
        return 1 + seed % 5
    }
    source: "../assets/figma/avatar-" + variant + ".svg"
    sourceSize: Qt.size(96, 96)
    fillMode: Image.PreserveAspectFit
    Accessible.ignored: true
}
