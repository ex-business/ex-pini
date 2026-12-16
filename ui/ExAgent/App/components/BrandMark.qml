import QtQuick

// 品牌资源集中加载，各入口复用同一比例。
Item {
    id: root
    property bool navigationMark: false
    implicitWidth: 48
    implicitHeight: 48
    Accessible.name: "Pini Agent"
    Image {
        anchors.fill: parent
        // 导航 SVG 已含安全边距，按高清尺寸栅格化，避免二次缩放和小数偏移。
        sourceSize: root.navigationMark ? Qt.size(Math.round(width * 2), Math.round(height * 2)) : Qt.size(-1, -1)
        source: root.navigationMark ? "../assets/figma/logo.svg" : "../assets/pini.png"
        fillMode: Image.PreserveAspectFit
        mipmap: true
    }
}
