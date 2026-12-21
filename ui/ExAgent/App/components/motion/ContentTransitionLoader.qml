pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.App as Design

// 保留已创建页面；只在内容就绪时平移，不动画布局尺寸或重建消息列表。
Loader {
    id: root
    asynchronous: true
    transform: Design.EntranceMotion { targetItem: root; ready: root.status === Loader.Ready }
}
