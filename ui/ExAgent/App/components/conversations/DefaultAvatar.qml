pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

Image {
    id: root
    required property string identity
    property bool personal: false
    // 同一名字在不同岗位、消息和列表中保留轮廓与主色。个人头像仍走原资源。
    function variantFor(name) {
        const key = name.trim()
        if (!key || key === "Pini Agent") return 0
        let seed = 0
        for (const c of key) seed = (seed * 31 + c.codePointAt(0)) >>> 0
        return seed % 12
    }

    // 只把有限的本地样式编码为矢量图，避免把员工输入拼进 SVG，复用 Qt 图片缓存。
    function art(index, darkMode) {
        const palette = [
            ["#416CFA","#DFE9FF","#243864"], ["#B67724","#FFF1CE","#543F24"],
            ["#8161DF","#EEE6FF","#433563"], ["#BF547A","#FFE5EE","#593244"],
            ["#2289AD","#DBF4FF","#20465A"], ["#349270","#D9F8E8","#214D41"],
            ["#DC7348","#FFE8D9","#5D382D"], ["#139889","#D5F6F1","#1B4B49"],
            ["#5163D7","#E5E7FF","#333967"], ["#3580DC","#D9ECFF","#204263"],
            ["#A356C9","#F4DEFF","#51315D"], ["#84842B","#F0F3C7","#454821"]
        ][index]
        const trim = [
            "M11 30 Q7 1 23 16 L32 24 L41 16 Q57 1 53 30Z",
            "M16 24 C8 6 18 4 24 13 L30 23 L34 23 L41 13 C49 4 55 8 48 24Z",
            "M28 24 V16 A6 6 0 1 1 36 16 V24Z M12 30 Q3 25 5 36 Q5 44 14 43Z M52 30 Q61 25 59 36 Q59 44 50 43Z",
            "M9 33 Q1 6 18 18 L32 26 L46 18 Q63 6 55 33Z",
            "M15 25 Q9 5 30 19 Q39 1 45 15 L48 27Z",
            "M9 35 Q4 13 21 20 Q23 10 32 10 Q41 10 43 20 Q60 13 55 35Z"
        ][(index + Math.floor(index / 6) * 3) % 6]
        const eyes = index % 3 === 1
            ? '<path d="M20 36 Q24 27 28 36 M36 36 Q40 27 44 36" fill="none" stroke="#FFF" stroke-width="4" stroke-linecap="round"/>'
            : '<rect x="21" y="29" width="6" height="11" rx="3" fill="#FFF"/><rect x="37" y="29" width="6" height="11" rx="3" fill="#FFF"/>'
        return '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">'
             + '<circle cx="32" cy="32" r="32" fill="' + palette[darkMode ? 2 : 1] + '"/>'
             + '<g fill="' + palette[0] + '"><path d="' + trim + '"/>'
             + '<rect x="9" y="17" width="46" height="36" rx="17"/></g>'
             + '<rect x="14" y="23" width="36" height="23" rx="11.5" fill="#142953"/>' + eyes + '</svg>'
    }
    source: personal ? "../assets/figma/avatar-0.svg"
                     : "data:image/svg+xml," + encodeURIComponent(art(variantFor(identity), Design.Theme.dark))
    mipmap: true
    sourceSize: Qt.size(96, 96)
    fillMode: Image.PreserveAspectFit
    Accessible.ignored: true
}
