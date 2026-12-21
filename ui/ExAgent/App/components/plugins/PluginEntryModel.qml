pragma ComponentBehavior: Bound
import QtQuick
// 稳定ID更新运行状态，轮询不重建列表，保留滚动位置、焦点和展开上下文。
ListModel {
    id: rows
    dynamicRoles: true
    property var entries: []
    onEntriesChanged: synchronize()
    function synchronize() {
        let same=count===entries.length
        if(same)for(let i=0;i<count;i++)if(get(i).payload.id!==entries[i].id){same=false;break}
        if(!same){clear();for(const item of entries)append({payload:item});return}
        for(let i=0;i<count;i++)
            if(JSON.stringify(get(i).payload)!==JSON.stringify(entries[i]))setProperty(i,"payload",entries[i])
    }
}
