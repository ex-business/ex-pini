'use strict';
const english = {
 // 指令核对和双机交接共用桌面下发的语言，未提供翻译时使用本地英文。
 '取消':'Cancel',
 '已核对本设备的发送记录':'Checked submissions from this device.',
 '核对指令':'Review command',
 '确认发送':'Confirm and send',
 '核对对端交接文字':'Review the incoming handoff',
 '确认交给本机执行':'Run on this computer',
 '已在桌面核对原指令？':'Did you check the original command on the desktop?',
 '解锁后不会自动发送。':'Unlocking will not send anything automatically.',
 '确认解锁':'Unlock input',
 '允许本次双机协作？':'Allow these computers to work together?',
 '共享在线与忙闲状态。每次收到交接文字都需要你确认，不传输文件或授权。':'Share connection and activity status. Each incoming handoff needs your confirmation. Files and permissions stay on each computer.',
 '允许本次连接':'Allow connection',
 '阅读历史中，回到最新后可发送':'Reading history. Return to the latest messages to send.',
 '等待另一台电脑确认连接':'Waiting for the other computer to confirm.',
 '连接未确认，请重新连接':'Connection not confirmed. Please reconnect.',
 '已确认连接，可返回原指挥台':'Connected. Return to the original command center.',
 '断开双机协作？':'Disconnect the two computers?',
 '保留两端当前会话。':'Both chats will remain open.',
 '需要两台电脑分别授权':'Both computers need to grant access',
 '在每台电脑的移动接入中选择可发送会话，互填接入地址。使用同一浏览器分别配对后再连接。':'In Mobile Access on each computer, select a chat with permission to send and enter the other computer’s address. Pair with both computers in the same browser, then connect.',
 '知道了':'Got it',
 '连接另一台电脑':'Connect another computer',
 '请先在此浏览器配对对端。连接后只共享忙闲状态和你确认的交接文字。':'Pair with the other computer in this browser first. The connection shares only activity status and handoff text you approve.',
 '打开对端':'Open the other computer',
 '请在新页面确认连接，然后返回':'Confirm the connection on the new page, then return here.',
 '请允许打开对端页面':'Allow pop-ups to open the other computer’s page.',
 '上一条交接尚未核对，请到对端查看':'Check the previous handoff on the other computer before continuing.',
 '两端都需要空闲且有发送权限':'Both computers must be idle and have permission to send.',
 '填写版本、工作目标和检查要求。请勿包含口令。':'Enter the version, goal and checks to perform. Leave out passwords.',
 '交接内容':'Handoff details',
 '交给另一台电脑':'Hand off to another computer',
 '只转交以下文字，不会传输项目文件。对端确认后才会执行。':'Only the text below will be shared. Project files stay here. Work starts after confirmation on the other computer.',
 '交给对端核对':'Send for review',
 '连接或权限已变化，未交接':'Connection or permissions changed. Handoff canceled.',
 '已转交文字，请切换到对端页面确认':'Text sent. Switch to the other computer’s page to confirm.',
 '另一台电脑已接收，执行结果请在对端查看':'Handoff received. View the results on the other computer.',
 '对端未接受交接':'The other computer declined the handoff.',
 '交接回执未知，请在对端核对':'Handoff status unknown. Check the other computer.',
 '已在对端核对交接？':'Did you check the handoff on the other computer?',
 '清除待核对提示，不会重新发送。':'This clears the reminder without resending the handoff.',
 '确认已核对':'Mark as checked',
 '连接中断，请核对交接回执':'Connection lost. Check the handoff receipt.',
'文件附件':"File attachment",'下载附件':"Download attachment",'上传附件':"Upload attachment",'同时最多下载两个附件，请稍后重试':"Two downloads are already active. Retry shortly.",'附件读取超时，请重试':"Attachment download timed out. Retry.",'附件分段校验失败':"Attachment chunk validation failed",'附件完整性校验失败':"Attachment integrity check failed",'每个附件最多20MiB':"Each attachment is limited to 20 MiB",'上传权限已变化':"Upload permission changed",'上传位置无效':"Invalid upload position",'正在上传附件':"Uploading attachment",'附件发布未完成，请重新选择同一文件重试':"Publishing is incomplete. Select the same file to resume.",'附件已共享，未启动模型':"Attachment shared; no model started",
 '图片准备超时，请重试':'Image preparation timed out. Retry.', '加载更多正文':'Load more text','下载完整文本':'Download full text','更长正文请下载':'Download to read further','查看图片':'View image','收起图片':'Collapse image','图片附件':'Image attachment','正在加载图片':'Loading image','正文分段校验失败':'Text chunk validation failed','图片分段校验失败':'Image chunk validation failed','正文超过下载容量，请在桌面导出':'Text exceeds download capacity. Export on desktop.',
 '连接已重新同步，可加载更早消息':'Connection resynchronized. Earlier messages are available.',
 '共享内容需要重新同步':'Shared content needs resynchronization',
 '申请控制权':'Request control','交还控制权':'Return control','你正在控制 · 桌面可随时收回':'You have control · desktop can reclaim',
 '共享观看 · 发送需桌面交接':'Shared view · desktop must hand over control','已交还桌面控制':'Control returned to desktop','已申请，请桌面确认':'Requested · waiting for desktop approval',
 '移动会话':'Mobile chat','连接桌面的会话':'Connect to a desktop chat','断开':'Disconnect','连接桌面会话':'Connect to a desktop chat',
 '使用桌面「移动接入」或「共享 Agent」生成的配对链接。':'Use a pairing link from Mobile Access or Share Agent on the desktop.',
 '设备名称':'Device name','我的手机':'My phone','配对码':'Pairing code','配对':'Pair','加载更早消息':'Load earlier messages','回到最新':'Back to latest',
 '消息':'Message','发送到桌面会话…':'Send to your desktop chat…','发送':'Send','已在桌面核对，解锁输入':'Checked on desktop — unlock input',
 '请求未成功':'Request failed','连接已变化':'Connection changed','连接已失效，请在桌面重新配对':'Access ended. Pair again from desktop.',
 '核对发送':'Check submission','桌面正在运行':'Desktop is running','允许发送 · 沿用桌面权限':'Can send · desktop permissions apply','只读访问':'Read-only',
 '你':'You','助手':'Assistant','工具':'Tool','执行记录':'Activity','进行中':'Running','失败':'Failed',
 '长消息显示前16K字符，完整内容请在桌面查看。':'Showing the first 16K characters. Read the full message on desktop.',
 '正在阅读历史，点击“回到最新”恢复实时更新':'Reading history. Back to latest resumes live updates.','还没有消息':'No messages yet',
 '已连接桌面':'Connected to desktop','正在重连':'Reconnecting','已提交桌面执行':'Submitted to desktop',
 '桌面未接受输入，草稿已保留':'Desktop did not accept the input. Draft kept.',
 '发送结果待核对，请保留请求ID并在桌面确认':'Submission needs review. Keep its request ID and check on desktop.',
 '保留原请求，点击核对发送可安全重试':'Request kept. Check submission to safely retry the same request.',
 '已按你的确认解锁，原发送记录仍保留在桌面':'Input unlocked as confirmed. The original submission record remains on desktop.'
};
let language='zh-CN', strings={};
export function t(source) {return strings[source] || (language.startsWith('en') ? english[source] : '') || source;}
export async function syncAppearance() {
 const response=await fetch('/appearance.json',{cache:'no-store',credentials:'omit'});if(!response.ok)return;
 applyAppearance(await response.json());
}
export function applyAppearance(value) {
 language=value.language||'zh-CN';strings=value.strings||{};document.documentElement.lang=language;
 const colors={background:'--background',text:'--text',surface:'--surface',border:'--line',secondary:'--muted',code:'--user',accent:'--button',onAccent:'--inverse'};
 for(const [key,variable] of Object.entries(colors)){const color=value.colors?.[key];if(typeof color==='string'&&CSS.supports('color',color))document.documentElement.style.setProperty(variable,color);}
 for(const node of document.querySelectorAll('[data-i18n]'))node.textContent=t(node.dataset.i18n);
 for(const node of document.querySelectorAll('[data-i18n-placeholder]'))node.placeholder=t(node.dataset.i18nPlaceholder);
}
