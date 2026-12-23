.pragma library

// 只在当前 QML 引擎中保存有限数量的位置，不保存内容、标题、权限或组件实例。
const recent = new Map()
function get(key) { return key ? recent.get(key) : null }
function save(key, position, bookmark, large) {
    if (!key) return
    recent.delete(key)
    recent.set(key, { position, bookmark, large })
    if (recent.size > 32) recent.delete(recent.keys().next().value)
}
