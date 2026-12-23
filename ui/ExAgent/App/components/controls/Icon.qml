pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import ExAgent.App as Design

Item {
    id: root
    property string name: "plus"
    property color color: Design.Theme.secondary
    property bool navigation: false
    readonly property real wash: !navigation ? 0 : (glyphName === "folder" || glyphName === "folderOpen") ? 0.24
        : ["workflow", "chat", "review", "testing", "acceptance", "bell"].includes(glyphName) ? 0.08 : 0
    implicitWidth: 16
    implicitHeight: 16
    // 所有图形使用同一设计网格，非正方形容器等比居中。
    readonly property real side: Math.min(width, height)
    readonly property string glyphName: name === "more" ? "dots" : name
    readonly property bool solid: glyphName === "dots" || glyphName === "play" || glyphName === "stop"
    readonly property var paths: ({
        "team": "M3 20v-1.5C3 12 15 12 15 18.5V20M12.5 7.5a3.5 3.5 0 1 1-7 0a3.5 3.5 0 1 1 7 0ZM16 4.5a3.2 3.2 0 0 1 0 6.2M18 14q3.5 1 3.5 5",
        "employee": "M16 7.5a4 4 0 1 1-8 0a4 4 0 1 1 8 0ZM4.5 20.5v-1c0-7.2 15-7.2 15 0v1",
        "workflow": "M5 3h4q2 0 2 2v4q0 2-2 2H5q-2 0-2-2V5q0-2 2-2ZM15 13h4q2 0 2 2v4q0 2-2 2h-4q-2 0-2-2v-4q0-2 2-2ZM7 11v3q0 3 3 3h3",
        "link": "M9 15l6-6M9 7l2.7-2.7a5.65 5.65 0 0 1 8 8L17 15M7 9l-2.7 2.7a5.65 5.65 0 0 0 8 8L15 17",
        "connections": "M8 3v5m8-5v5M5 8h14v3a7 7 0 0 1-14 0ZM12 18v3",
        "search": "M17.5 10.5a7.25 7.25 0 1 1-14.5 0a7.25 7.25 0 1 1 14.5 0ZM15.6 15.6 21 21",
        "bell": "M5.5 10a6.5 6.5 0 1 1 13 0c0 5 2 5.2 2 7q0 1-1.5 1H5q-1.5 0-1.5-1c0-1.8 2-2 2-7ZM10 21q2 1.5 4 0",
        "settings": "M3 7h3m5 0h10M3 17h10m5 0h3M11 7a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0ZM18 17a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0Z",
        "folderOpen": "M2.5 18V6a2 2 0 0 1 2-2H9l3 3h6a2 2 0 0 1 2 2v1M2.5 18l3-7a1.5 1.5 0 0 1 1.4-1H21a1.5 1.5 0 0 1 1.4 2l-2.5 6.5a2 2 0 0 1-2 1.5H4a1.5 1.5 0 0 1-1.5-2Z",
        "folder": "M2.5 7q0-2.5 2.5-2.5h4l2.5 2.75H19q2.5 0 2.5 2.5V17q0 2.5-2.5 2.5H5q-2.5 0-2.5-2.5Z",
        "workspace": "M5.5 6.5h13q3 0 3 3v8q0 3-3 3h-13q-3 0-3-3v-8q0-3 3-3ZM8 6.5V5q0-2 2-2h4q2 0 2 2v1.5M3 12q9 3 18 0M12 12v3",
        "files": "M8 4h10q2 0 2 2v10q0 2-2 2H9q-2 0-2-2V6q0-2 2-2ZM3.5 8v10q0 3.5 3.5 3.5h8M11 9h5m-5 4h3",
        "home": "M2.5 11 10 4q2-1.8 4 0l7.5 7M5 9v9.5Q5 21 7.5 21H10v-7h4v7h2.5Q19 21 19 18.5V9",
        "chat": "M6 4h12q3.5 0 3.5 3.5V14q0 3.5-3.5 3.5h-7L5 21v-3.7Q2.5 16.8 2.5 14V7.5Q2.5 4 6 4ZM7.5 9h9M7.5 13h5",
        "review": "M6 4h12q3 0 3 3v8q0 3-3 3h-7l-6 3v-3.2Q3 17 3 15V7q0-3 3-3ZM8 11l2.7 2.7L16 8.5",
        "testing": "M8 3h8M10 3v6L4 18q-1.6 3 2 3h12q3.6 0 2-3l-6-9V3M7 14h10",
        "design": "M4 18 14 3q1-1.3 2.4-.4l3 2q1.4.9.4 2.4L10 21H4ZM12 6l6 4M4 17l6 4m4 0h6",
        "acceptance": "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM8 12l3 3 5-6",
        "file": "M7 2.5h6l6 6v11q0 2-2 2H7q-2 0-2-2v-15q0-2 2-2ZM13 3v4q0 1.5 1.5 1.5H19M9 13h6m-6 4h4",
        "book": "M2.5 5.5Q7 3.5 12 6.5q5-3 9.5-1v13Q17 17 12 20q-5-3-9.5-1.5ZM12 6.5V20",
        "agent": "M6 6.5h12q4 0 4 4v5q0 4-4 4H6q-4 0-4-4v-5q0-4 4-4ZM12 6V3H9M8.5 11.5v3m7-3v3",
        "bot": "M4 9V4q0-2 2-.5l4 3q2-.5 4 0l4-3q2-1.5 2 .5v5c4 6 0 11-8 11S0 15 4 9ZM9 12v3m6-3v3",
        "participation": "M3 14l-1-2q-1-2 1-3t3 1l1 2V5q0-3 3-2l1 1v7V4q0-3 3-2l1 1v8-6q3-2 4 1v6-3q3-1 3 2v3q0 8-9 8-6 0-10-8Z",
        "activity": "M2 12h5l3-8 4 16 3-8h5",
        "history": "M3 5v5h5M3.5 10a8.75 8.75 0 1 1 1.5 7M12 7.5V12l3.5 2",
        "clock": "M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0ZM12 7v5l3.5 2",
        "branch": "M8 5.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0ZM8 18.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0ZM21 5.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0ZM5.5 8v8m0-2q1-3 6-3h4q3 0 3-3",
        "code": "M8.5 6 2.5 12l6 6M15.5 6l6 6-6 6",
        "terminal": "M5 4.5h14q2.5 0 2.5 2.5v10q0 2.5-2.5 2.5H5q-2.5 0-2.5-2.5V7q0-2.5 2.5-2.5ZM7 9l3 3-3 3m6 0h4",
        "diff": "M5 3h14q2 0 2 2v14q0 2-2 2H5q-2 0-2-2V5q0-2 2-2ZM7 9h5M12 15h5m-2.5-2.5v5",
        "server": "M5 3.5h14q2 0 2 2v4q0 2-2 2H5q-2 0-2-2v-4q0-2 2-2ZM5 13h14q2 0 2 2v4q0 2-2 2H5q-2 0-2-2v-4q0-2 2-2ZM7 7.5h2M7 17h2",
        "condition": "M10.5 3q1.5-1.5 3 0L21 10.5q1.5 1.5 0 3L13.5 21q-1.5 1.5-3 0L3 13.5q-1.5-1.5 0-3ZM9 12h6",
        "parallel": "M12 3v4M5 11V9q0-2 2-2h10q2 0 2 2v2M5 14v1q0 2 2 2h10q2 0 2-2v-1M12 17v4",
        "loop": "M3 10V9q0-4 4-4h12m-3-3 3 3-3 3M21 14v1q0 4-4 4H5m3 3-3-3 3-3",
        "connect": "M7.5 5.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0ZM21.5 18.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0ZM7.5 5.5h7q3 0 3 3t-3 3h-5q-3 0-3 3.5t3 3.5h7",
        "approval": "M12 2.5Q16 5 20 5v6q0 7-8 10.5Q4 18 4 11V5Q8 5 12 2.5ZM8.5 11.5l2.5 2.6 4.8-5.2",
        "validate": "M21 11v1a9 9 0 1 1-6-8.5M8 11.5l3.5 3.5L21 5",
        "publish": "M12 16V3M7 8l5-5 5 5M5 13v5q0 2.5 2.5 2.5h9q2.5 0 2.5-2.5v-5",
        "move": "M12 2.5v19M2.5 12h19M9 5.5l3-3 3 3M9 18.5l3 3 3-3M5.5 9l-3 3 3 3M18.5 9l3 3-3 3",
        "undo": "M8.5 4.5 3 10l5.5 5.5M3 10h10q8 0 8 8.5",
        "zoom": "M17 10a7 7 0 1 1-14 0a7 7 0 1 1 14 0ZM15 15l6 6M7 10h6m-3-3v6",
        "shield": "M12 2.5q4 2.5 8 2.5v6q0 7-8 10.5Q4 18 4 11V5q4 0 8-2.5ZM12 9v5",
        "lock": "M6.5 10h11q2 0 2 2v7q0 2-2 2h-11q-2 0-2-2v-7q0-2 2-2ZM7.5 10V7a4.5 4.5 0 0 1 9 0v3M12 14v3",
        "warning": "M10 4q2-3.5 4 0l8 14q1 2.5-2 2.5H4Q1 20.5 2 18ZM12 9v4M12 16.5v.3",
        "plugin": "M3 5h6a3 3 0 0 1 6 0h4v5a3 3 0 0 1 0 6v4h-5a3 3 0 0 0-6 0H3v-5a3 3 0 0 0 0-6Z",
        "grid": "M5 3h4q1 0 1 1v5q0 1-1 1H4q-1 0-1-1V5q0-2 2-2ZM15 3h4q2 0 2 2v4q0 1-1 1h-5q-1 0-1-1V4q0-1 1-1ZM4 14h5q1 0 1 1v5q0 1-1 1H5q-2 0-2-2v-4q0-1 1-1ZM15 14h5q1 0 1 1v4q0 2-2 2h-4q-1 0-1-1v-5q0-1 1-1Z",
        "sidebar": "M5 4h14q2.5 0 2.5 2.5v11Q21.5 20 19 20H5q-2.5 0-2.5-2.5v-11Q2.5 4 5 4ZM15 4v16",
        "split": "M5 4h14q2.5 0 2.5 2.5v11Q21.5 20 19 20H5q-2.5 0-2.5-2.5v-11Q2.5 4 5 4ZM12 4v16",
        "expand": "M4 10V4h6m4 16h6v-6M4 4l6 6m10 10-6-6",
        "collapse": "M3 9h6V3M3 3l6 6m12 6h-6v6m6 0-6-6",
        "external": "M13 3h8v8M21 3l-10 10M8 4H6q-3 0-3 3v11q0 3 3 3h11q3 0 3-3v-2",
        "select": "M8 3H5Q3 3 3 5v3m13-5h3q2 0 2 2v3M3 16v3q0 2 2 2h3M10 10l11 4-5 2-2 5Z",
        "fit": "M8 3H5q-2 0-2 2v3m13-5h3q2 0 2 2v3M3 16v3q0 2 2 2h3m8 0h3q2 0 2-2v-3",
        "original": "M3 8l3-2v12M15 8l3-2v12M11 10v.2m0 4v.2",
        "locate": "M12 2v4m0 12v4M2 12h4m12 0h4M20 12a8 8 0 1 1-16 0a8 8 0 1 1 16 0ZM12 12h.1",
        "copy": "M10 8h8q2.5 0 2.5 2.5v8Q20.5 21 18 21h-8q-2.5 0-2.5-2.5v-8Q7.5 8 10 8ZM4 15q-1-1-1-2.5v-7Q3 3 5.5 3h8q1.5 0 2 1",
        "edit": "M4.5 15.5 16.8 3.2q1-1 2 0l2 2q1 1 0 2L8.5 19.5 3 21ZM14 6l4 4",
        "new": "M20 13v5q0 3-3 3H6q-3 0-3-3V7q0-3 3-3h5M9 15l1-4 8-8q1-1 2 0l1 1q1 1 0 2l-8 8Z",
        "trash": "M3.5 6h17M9 6V3h6v3M6 6l.8 13q.2 2 2.2 2h6q2 0 2.2-2L18 6M10 10v7m4-7v7",
        "save": "M6 3h10l5 5v10q0 3-3 3H6q-3 0-3-3V6q0-3 3-3ZM8 3v6h7V3M8 21v-7h8v7",
        "download": "M12 3v12M7 10l5 5 5-5M3 16v2q0 2.5 2.5 2.5h13q2.5 0 2.5-2.5v-2",
        "upload": "M12 16V3M7 8l5-5 5 5M3 15v3q0 2.5 2.5 2.5h13q2.5 0 2.5-2.5v-3",
        "refresh": "M20 4v6h-6M4 20v-6h6M19.5 9a8 8 0 0 0-15-1m0 7a8 8 0 0 0 15 1",
        "phone": "M8 2.5h8q3 0 3 3v13q0 3-3 3H8q-3 0-3-3v-13q0-3 3-3ZM10 18h4",
        "image": "M6 3.5h12q3 0 3 3v11q0 3-3 3H6q-3 0-3-3v-11q0-3 3-3ZM3 16l5-5 6 6 3-3 4 4M16.5 8a1.5 1.5 0 1 1-3 0a1.5 1.5 0 1 1 3 0",
        "globe": "M21.5 12a9.5 9.5 0 1 1-19 0a9.5 9.5 0 1 1 19 0ZM3 12h18M12 2.5c-5.5 5-5.5 14 0 19 5.5-5 5.5-14 0-19Z",
        "sun": "M16.5 12a4.5 4.5 0 1 1-9 0a4.5 4.5 0 1 1 9 0ZM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5",
        "moon": "M20.8 14.4A9.2 9.2 0 1 1 9.6 3.2a8.2 8.2 0 0 0 11.2 11.2Z",
        "feedback": "M3 10h4v10H3ZM7 11l4-6q1-3 3-1 1 1 0 5h5q3 0 2 4l-1.5 5q-.5 2-3 2H7",
        "mic": "M8.5 6a3.5 3.5 0 0 1 7 0v5a3.5 3.5 0 0 1-7 0ZM5 11a7 7 0 0 0 14 0M12 18v3.5",
        "wave": "M3 10v4M7.5 6v12M12 3v18m4.5-14v10M21 10v4",
        "speaker": "M3 9h4l5-4v14l-5-4H3ZM16 9q3 3 0 6m3-9q6 6 0 12",
        "play": "M6.5 5q0-2 2-1l12 7q1.5 1 0 2l-12 7q-2 1-2-1Z",
        "stop": "M7 5h10q2 0 2 2v10q0 2-2 2H7q-2 0-2-2V7q0-2 2-2Z",
        "pause": "M8 5v14m8-14v14",
        "previous": "M5 4.5v15M19 5 9 12l10 7Z",
        "next": "M19 4.5v15M5 5l10 7-10 7Z",
        "plus": "M4.5 12h15M12 4.5v15",
        "minus": "M4.5 12h15",
        "check": "M4 12.5 9.5 18 20 6.5",
        "close": "M5.5 5.5l13 13M18.5 5.5l-13 13",
        "dots": "M6.4 12a1.4 1.4 0 1 1-2.8 0a1.4 1.4 0 1 1 2.8 0ZM13.4 12a1.4 1.4 0 1 1-2.8 0a1.4 1.4 0 1 1 2.8 0ZM20.4 12a1.4 1.4 0 1 1-2.8 0a1.4 1.4 0 1 1 2.8 0Z",
        "arrow": "M12 20V4M5.5 10.5 12 4l6.5 6.5",
        "forward": "M4 12h16M13 5l7 7-7 7",
        "back": "M20 12H4M11 5l-7 7 7 7",
        "down": "M5.5 9 12 15.5 18.5 9",
        "right": "M9 5.5 15.5 12 9 18.5",
        "chevrons": "M6 6l6 6 6-6M6 13l6 6 6-6"
    })
    Shape {
        width: 24
        height: 24
        x: (root.width - root.side) / 2
        y: (root.height - root.side) / 2
        preferredRendererType: Shape.CurveRenderer
        transform: Scale { xScale: root.side / 24; yScale: root.side / 24 }
        ShapePath {
            // 小尺寸稍加粗，保留内部留白。实心符号不叠加描边。
            strokeColor: root.solid ? "transparent" : root.color
            strokeWidth: root.solid ? -1 : root.glyphName === "pause" ? 3 : root.side < 16 ? 2.25 : 2
            fillColor: root.solid ? root.color : root.wash ? Qt.alpha(root.color, root.wash) : "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: root.paths[root.glyphName] || root.paths.plus }
        }
    }
}
