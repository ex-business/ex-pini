pragma ComponentBehavior: Bound
import QtQuick
import ExAgent.Chat

// 通知只负责提醒与导航；请求及审批状态仍由团队插件持久化。
Item {
    id:root
    required property var runtime
    required property NotificationCenter center
    property bool writable:false
    function refresh() {
        if(!writable || !runtime || !center.attention)return;
        for(const row of runtime.pendingParticipationNotices()) {
            const token="participation:"+row.id+":"+row.level;
            center.record(NotificationCenter.Attention,row.session,row.id,token,row.title);
            // 只有通知中心实际保留了本次记录才消耗提醒级别，关闭通知不会丢失待办。
            for(const entry of center.entries) {
                if(entry.run===row.id && entry.participationLevel !== undefined && entry.participationLevel >= row.level) {
                    runtime.acknowledgeParticipationNotice(row.id,row.level);
                    break;
                }
            }
        }
    }
    Connections {
        target:root.runtime?.triggers || null
        function onDeliveryAlert(session,run,reason) {
            if(root.writable && session)root.center.record(NotificationCenter.Failed,session,run,"",reason)
        }
    }
    Component.onCompleted:update.start()
    Connections {target:root.runtime;function onChanged(){update.restart()}}
    Connections {target:root.center;function onSettingsChanged(){update.restart()}}
    Timer {id:update;interval:250;onTriggered:root.refresh()}
    Timer {interval:60000;running:root.writable;repeat:true;onTriggered:root.refresh()}
}
