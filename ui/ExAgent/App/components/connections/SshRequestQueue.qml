pragma ComponentBehavior: Bound
import QtQuick
QtObject {
    id: root
    required property var service
    property var pending: []
    property string errorText: ""
    function call(action, params, done) {
        if (pending.length >= 8) { errorText="远程请求正在处理，请稍后重试。"; return null }
        const response=service.operate(action,params)
        if (!response.ok) { errorText=response.error; return null }
        errorText=""
        pending=pending.concat([{id:response.result.request,done:done}])
        return response.result
    }
    property Timer poll: Timer {
        interval: 350; repeat:true; running:root.pending.length>0
        onTriggered: {
            const batch=root.pending;root.pending=[]
            for(const item of batch) {
                const response=root.service.operate("request",{id:item.id})
                if(response.ok && response.result.state===0)root.pending=root.pending.concat([item])
                else {
                    const value=response.ok?response.result:null
                    const error=response.ok ? (value.state===3?value.error:"") : response.error
                    if(error)root.errorText=error
                    item.done(error?null:value.result)
                }
            }
        }
    }
}
