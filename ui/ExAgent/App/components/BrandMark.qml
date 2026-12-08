import QtQuick

// 品牌资源集中加载，各入口复用同一比例。
Item {
    id: root
    property bool navigationMark: false
    implicitWidth: 48
    implicitHeight: 48
    Accessible.name: "Pini Agent"
    Image {
        x: root.navigationMark ? root.width * 0.1051 : 0
        y: root.navigationMark ? root.height * 0.105 : 0
        width: root.navigationMark ? root.width * 0.8276 : root.width
        height: root.navigationMark ? root.height * 0.7778 : root.height
        source: root.navigationMark ? "../assets/figma/logo.svg" : "../assets/pini.png"
        fillMode: Image.PreserveAspectFit
        mipmap: true
    }
}
