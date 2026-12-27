pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.Chat
import ExAgent.App as Design
ColumnLayout {
    id: root
    required property var queue
    required property QtObject controller
    property string pairId: ""
    property var agent: ({})
    property string older: ""
    property bool reading: false
    property bool sending: false
    property string retryId: ""
    property string retryPrompt: ""
    property string notice: ""
    property int generation: 0
    property bool loadingText: false
    property bool followTail: true
    property int tailPasses: 0
    property string tailLayoutKey: ""
    property var heights: ({})
    property var heightKeys: []
    function rememberHeight(key,height) {
        if(heights[key]===height)return
        const next=Object.assign({},heights);next[key]=height
        if(heightKeys.indexOf(key)<0)heightKeys=heightKeys.concat([key])
        while(heightKeys.length>1024){delete next[heightKeys[0]];heightKeys=heightKeys.slice(1)}
        heights=next
    }
    onPairIdChanged: {
        generation++;followTail=true;messages.clear();agent={};older="";retryId="";retryPrompt="";reading=false;sending=false;notice=""
        const r=controller.ssh.operate("pairs",{}), current=(r.result?.items||[]).find(p=>p.id===pairId)
        if(current?.pending){retryId=current.pending.request;retryPrompt=current.pending.prompt}
        input.text=retryPrompt;refresh("")
    }
    function refresh(before) {
        if(!pairId||reading)return
        if(before)followTail=false
        reading=true;const token=generation
        const request=queue.call("pair-call",{pair:pairId,action:"snapshot",before:before},r=>{
            if(token!==generation)return
            reading=false;if(!r)return
            agent=r.agent||{};if(before||!messages.count)older=r.older||""
            let changed=false
            for(const row of r.items||[]) {
                let index=-1
                for(let i=0;i<messages.count;i++)if(messages.get(i).messageId===row.id){index=i;break}
                const item={messageId:row.id,body:row.text,role:row.role,status:row.status,position:row.position,revision:row.revision,total:row.length}
                if(index>=0){if(messages.get(index).revision!==row.revision){changed=true;messages.setProperty(index,"body",row.text);messages.setProperty(index,"revision",row.revision);messages.setProperty(index,"total",row.length)}messages.setProperty(index,"status",row.status)}
                else {changed=true;let at=0;while(at<messages.count&&messages.get(at).position>row.position)at++;messages.insert(at,item)}
            }
            if(changed&&root.followTail){root.tailPasses=3;tailTimer.restart()}
        })
        if(!request)reading=false
    }
    function loadText(id) {
        if(loadingText)return
        let at=-1;for(let i=0;i<messages.count;i++)if(messages.get(i).messageId===id)at=i
        if(at<0)return
        const item=messages.get(at), revision=item.revision, offset=item.body.length, token=generation
        loadingText=true
        const request=queue.call("pair-call",{pair:pairId,action:"text",message:id,revision:revision,offset:offset},r=>{
            loadingText=false;if(!r||token!==generation)return
            for(let i=0;i<messages.count;i++)if(messages.get(i).messageId===id&&messages.get(i).revision===revision&&messages.get(i).body.length===offset)messages.setProperty(i,"body",messages.get(i).body+r.text)
        });if(!request)loadingText=false
    }
    function send() {
        if(!pairId||sending)return
        sending=true;const token=generation
        const p={pair:pairId,action:"send",prompt:retryId?retryPrompt:input.text}
        if(retryId)p.request=retryId
        const request=queue.call("pair-call",p,r=>{
            if(token!==generation)return
            sending=false
            if(!r){notice=Design.UiText.get("发送结果待核对，重试沿用同一消息标识。");return}
            if(r.state===0){notice=Design.UiText.get("发送意图已保存，结果待核对；不会重复执行。");return}
            if(r.state===1){input.text="";retryId="";retryPrompt="";notice="";refresh("")}
            else {notice=r.detail||"";retryId="";retryPrompt=""}
        })
        if(request){retryId=request.messageRequest;retryPrompt=p.prompt}else sending=false
    }
    // 每次消息变化最多定位三次，等待异步排版；禁止高度变化无限触发定位。
    Timer {id:tailTimer;interval:240;onTriggered:if(root.followTail&&root.tailPasses>0){root.tailPasses--;view.currentIndex=0;view.forceLayout();if(view.currentItem)view.contentY=Math.max(view.originY,view.currentItem.y+view.currentItem.height-view.height);if(root.tailPasses>0)restart()}}
    ListModel {id:messages}
    Timer {interval:1000;repeat:true;running:root.visible&&!!root.pairId;onTriggered:root.refresh("")}
    RowLayout {
        Design.DialogAction {text:Design.UiText.get("重新加载历史");enabled:!root.reading;onClicked:{messages.clear();root.older="";root.refresh("")}}
        Design.DialogAction {text:Design.UiText.get("更早消息");enabled:!!root.older&&!root.reading;onClicked:root.refresh(root.older)}
        Label {text:Design.UiText.get(root.agent.state===1?"远端执行中":"远端空闲");color:Design.Theme.secondary;Layout.fillWidth:true}
        Design.DialogAction {text:Design.UiText.get("停止");enabled:root.agent.state===1;onClicked:root.queue.call("pair-call",{pair:root.pairId,action:"stop",run:root.agent.run},r=>root.refresh(""))}
    }
    ListView {
        id: view; Layout.fillWidth:true;Layout.fillHeight:true;clip:true;reuseItems:false;cacheBuffer:height;spacing:16
        // 最新消息固定为底部锚点，较早长正文的排版不会移动它。
        verticalLayoutDirection: ListView.BottomToTop
        currentIndex: 0
        model:messages;ScrollBar.vertical:ScrollBar{}
        // 只在消息变化后贴底，不能让列表估算高度反复触发定位和委托重建。
        onMovementStarted: root.followTail=false
        onMovementEnded: root.followTail=atYEnd
        delegate:Item {
            id: row
            required property int index
            required property string body
            required property string messageId
            required property string revision
            required property int role
            required property int total
            property bool pooled: false
            ListView.onPooled: row.pooled=true
            ListView.onReused: row.pooled=false
            width:view.width-16
            clip:true
            function settleTail() {
                if(index!==0||!root.followTail||(prepared.state!==WorkspaceMarkdownModel.Ready&&prepared.state!==WorkspaceMarkdownModel.Failed))return
                const key=root.pairId+":"+messageId+":"+revision+":"+body.length+":"+width
                if(root.tailLayoutKey===key)return
                root.tailLayoutKey=key;root.tailPasses=Math.max(1,root.tailPasses);tailTimer.restart()
            }
            onHeightChanged: settleTail()
            Connections {target:prepared;function onChanged(){Qt.callLater(row.settleTail)}}
            readonly property string geometryKey:root.pairId+":"+messageId+":"+Math.floor(width)
            // 回收期间保留该消息已排版高度，不能把长正文临时缩成只有标题的行。
            height:prepared.state===WorkspaceMarkdownModel.Ready||prepared.state===WorkspaceMarkdownModel.Failed ? Math.max(48,bodyLayout.implicitHeight) : (root.heights[geometryKey]||80)
            ColumnLayout {
            id:bodyLayout;width:row.width
            onImplicitHeightChanged: {
                if(!row.pooled&&(prepared.state===WorkspaceMarkdownModel.Ready||prepared.state===WorkspaceMarkdownModel.Failed))root.rememberHeight(row.geometryKey,Math.max(48,implicitHeight))

            }
            Label {text:Design.UiText.get(row.role===1?"用户":"远程 Agent");color:Design.Theme.secondary;font.pixelSize:Design.Theme.captionSize}
            Design.DialogAction {visible:row.body.length<row.total;text:Design.UiText.get("加载后续正文");enabled:!root.loadingText;onClicked:root.loadText(row.messageId)}
            WorkspaceMarkdownModel {id:prepared;active:root.visible;filePath:"ssh:"+root.pairId+":"+row.messageId;source:row.body;dark:Design.Theme.dark;previewWidth:Math.max(16,row.width)}
            Loader {
                active:prepared.state===WorkspaceMarkdownModel.Failed
                Layout.fillWidth:true
                sourceComponent:Component {Design.CodeBlock {code:row.body;language:"text";controller:root.controller;messageId:root.pairId+":"+row.messageId;maximumCodeHeight:280}}
            }
            Repeater {
                model:prepared.blocks
                delegate:Loader {
                    id: blockSlot;required property var modelData;required property int index;Layout.fillWidth:true
                    sourceComponent:modelData.kind===1?code:prose
                    Component {id:code;Design.CodeBlock {code:blockSlot.modelData.text;language:blockSlot.modelData.language;controller:root.controller;messageId:root.pairId+":"+row.messageId;blockIndex:blockSlot.index;sourceBlock:({blockId:"ssh-"+root.pairId+"-"+row.messageId+"-"+blockSlot.index});maximumCodeHeight:280}}
                    Component {id:prose;Design.MarkdownText {id:paragraph;messageId:root.pairId+":"+row.messageId;blockIndex:blockSlot.index;block:blockSlot.modelData;suppliedPresentation:blockSlot.modelData;preparation:Design.ProsePreparation {slot:paragraph;source:""}}}
                }
            }
            }
        }
    }
    Repeater {
        model:root.agent.approvals||[]
        delegate:RowLayout {
            id:approval;required property var modelData
            Label {text:approval.modelData.detail||approval.modelData.title||Design.UiText.get("远端请求审批");textFormat:Text.PlainText;wrapMode:Text.Wrap;Layout.fillWidth:true}
            Design.DialogAction {text:Design.UiText.get("拒绝");onClicked:root.queue.call("pair-call",{pair:root.pairId,action:"approve",run:root.agent.run,token:approval.modelData.token,allow:0},r=>root.refresh(""))}
            Design.DialogAction {text:Design.UiText.get("允许");onClicked:root.queue.call("pair-call",{pair:root.pairId,action:"approve",run:root.agent.run,token:approval.modelData.token,allow:1},r=>root.refresh(""))}
        }
    }
    Label {visible:!!root.notice;text:root.notice;wrapMode:Text.Wrap;Layout.fillWidth:true;color:Design.Theme.warning}
    RowLayout {
        Design.DialogInput {id:input;Layout.fillWidth:true;enabled:!root.retryId;placeholderText:Design.UiText.get("发送到配对的远程会话");onAccepted:root.send()}
        Design.DialogAction {text:Design.UiText.get(root.retryId?"核对并重试":"发送");enabled:!!root.pairId&&!root.sending&&(!!input.text.trim()||!!root.retryId);onClicked:root.send()}
    }
}
