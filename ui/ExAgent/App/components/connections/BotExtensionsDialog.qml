pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ExAgent.App as Design
Design.WorkbenchDialog {
 id: root
 required property var service
 property var bot: ({})
 property string errorText
 property int memoryRevision: 0
 property var channels: []
 Item { Design.BotChannelActivity { id: activity; service: root.service; onChannelChangedByUser: root.refreshChannels() } }
 title: Design.UiText.get("Bot 记忆与连接")
 anchors.centerIn: Overlay.overlay
 sizeClass: Design.WorkbenchDialog.Wide
 modal: true
 standardButtons: Dialog.Close
 function api(action,p) {const r=service.operate(action,p||{});errorText=r.ok?"":r.error;return r.ok?r.result:null}
 function begin(id) {
  const b=api("get",{id:id});if(!b)return;bot=b
  const memory=api("memory",{id:id});if(!memory)return
  memoryRevision=memory.revision;memoryText.text=memory.text
  agent.currentIndex=["codex","openai","pi","claude"].indexOf(b.agent)
  host.text=b.host;prompt.text="";refreshChannels();open()
 }
 function refreshChannels(){const r=api("channel-list",{});channels=(r?.items||[]).filter(c=>c.bot===bot.id)}
 contentItem: ScrollView {
  implicitHeight: Math.min(650,root.maximumBodyHeight)
  contentWidth: availableWidth;clip:true
  ColumnLayout {
   width: root.availableWidth;spacing:12
   Label {textFormat:Text.PlainText;text:root.bot.name||"";font.bold:true;Layout.fillWidth:true}
   Label {visible:root.channels.length>0;text:Design.UiText.get("已绑定渠道");font.bold:true}
   Repeater {
    model:root.channels
    delegate:RowLayout {
     id: channelRow
     required property var modelData
     Layout.fillWidth:true
     ColumnLayout {
      Layout.fillWidth:true; Layout.minimumWidth:0; spacing:4
      Design.InterfaceLabel {text:channelRow.modelData.name+" · "+channelRow.modelData.identity;Layout.fillWidth:true;Layout.minimumWidth:0;elide:Text.ElideMiddle;textFormat:Text.PlainText}
      Design.InterfaceLabel {text:"/bots/"+channelRow.modelData.id;Layout.fillWidth:true;Layout.minimumWidth:0;wrapMode:Text.WrapAnywhere;font.pixelSize:Design.Theme.captionSize;color:Design.Theme.secondary;textFormat:Text.PlainText}
     }
     Design.DialogAction {text:Design.UiText.get("渠道活动");onClicked:activity.begin(channelRow.modelData)}
     Label {visible:channelRow.modelData.state===2;text:Design.UiText.get("已撤权");color:Design.Theme.secondary}
     Design.DialogAction {visible:channelRow.modelData.state!==2;text:Design.UiText.get(channelRow.modelData.state===1?"停用":"启用");onClicked:{if(root.api("channel-set",{channel:channelRow.modelData.id,state:channelRow.modelData.state===1?0:1}))root.refreshChannels()}}
    }
   }
   Label {text:Design.UiText.get("长期记忆");font.bold:true}
   Label {Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:Design.UiText.get("由你确认的参考资料，随此 Bot 的新旧聊天使用。运行中不可修改，最多4096字符。")}
   Design.DialogTextArea {id:memoryText;Layout.fillWidth:true}
   Design.DialogAction {text:Design.UiText.get("保存记忆");enabled:memoryText.text.length<=4096;onClicked:{const r=root.api("save-memory",{id:root.bot.id,revision:root.memoryRevision,text:memoryText.text});if(r)root.memoryRevision=r.revision}}
   Label {text:Design.UiText.get("执行目标");font.bold:true}
   RowLayout {
    Layout.fillWidth:true
    Design.DialogSelect {id:agent;model:["codex","openai","pi","claude"];Layout.preferredWidth:130}
    Design.DialogInput {id:host;Layout.fillWidth:true;placeholderText:Design.UiText.get("local 或已配置的网络主机 ID")}
   }
   Label {Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:Design.UiText.get("暂停后才能修改目标。本机需在专属聊天配置对应 Agent；远程任务沿用监督审批。")}
   Design.DialogAction {text:Design.UiText.get("保存执行目标");onClicked:{const r=root.api("route",{id:root.bot.id,revision:root.bot.revision,agent:agent.currentText,host:host.text});if(r)root.bot=r}}
   Design.DialogInput {id:nativeSession;Layout.fillWidth:true;placeholderText:Design.UiText.get("已导入并配置的 Pi／Claude 聊天 ID")}
   Design.DialogAction {text:Design.UiText.get("绑定原生聊天");onClicked:{const r=root.api("adopt-native",{id:root.bot.id,revision:root.bot.revision,session:nativeSession.text});if(r){root.bot=r;agent.currentIndex=["codex","openai","pi","claude"].indexOf(r.agent)}}}
   Design.DialogTextArea {id:prompt;Layout.fillWidth:true;placeholderText:Design.UiText.get("发送给此 Bot 的任务")}
   Design.DialogAction {text:Design.UiText.get("发送任务");primary:true;onClicked:if(root.api("send",{id:root.bot.id,prompt:prompt.text}))prompt.text=""}
   Label {text:Design.UiText.get("Webhook 渠道");font.bold:true}
   Label {Layout.fillWidth:true;wrapMode:Text.Wrap;color:Design.Theme.secondary;text:Design.UiText.get("固定绑定外部身份和回复地址。新渠道默认关闭；密钥从私有文件读取。")}
   Design.DialogInput {id:channelName;Layout.fillWidth:true;placeholderText:Design.UiText.get("渠道名称")}
   Design.DialogInput {id:identity;Layout.fillWidth:true;placeholderText:Design.UiText.get("允许的外部身份")}
   Design.DialogInput {id:keyFile;Layout.fillWidth:true;placeholderText:Design.UiText.get("私有签名密钥文件绝对路径")}
   Design.DialogInput {id:callback;Layout.fillWidth:true;placeholderText:Design.UiText.get("固定 HTTPS 回复地址（本机可用 HTTP）")}
   Design.DialogAction {text:Design.UiText.get("添加渠道");onClicked:{if(root.api("channel-add",{id:root.bot.id,name:channelName.text,identity:identity.text,keyFile:keyFile.text,callback:callback.text}))root.refreshChannels()}}
   Label {text:Design.UiText.get("渠道监听");font.bold:true}
   RowLayout {
    Design.DialogInput {id:address;Layout.fillWidth:true;text:"127.0.0.1"}
    Design.DialogInput {id:port;Layout.preferredWidth:100;text:"8766"}
   }
   Design.DialogInput {id:certificate;Layout.fillWidth:true;placeholderText:Design.UiText.get("TLS 证书路径（非回环必填）")}
   Design.DialogInput {id:tlsKey;Layout.fillWidth:true;placeholderText:Design.UiText.get("TLS 私钥路径（非回环必填）")}
   RowLayout {
    Design.DialogAction {text:Design.UiText.get("启动监听");onClicked:{const r=root.api("channel-start",{address:address.text,port:Number(port.text),certificate:certificate.text,key:tlsKey.text});if(r)status.text=r.origin}}
    Design.DialogAction {text:Design.UiText.get("停止监听");onClicked:if(root.api("channel-stop",{}))status.text=""}
    Label {id:status;textFormat:Text.PlainText;Layout.fillWidth:true;wrapMode:Text.Wrap}
   }
   Label {visible:!!root.errorText;text:root.errorText;textFormat:Text.PlainText;color:Design.Theme.danger;Layout.fillWidth:true;wrapMode:Text.Wrap}
  }
 }
}
