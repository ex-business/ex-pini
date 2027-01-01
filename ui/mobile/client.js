'use strict';
import {t,syncAppearance,applyAppearance} from './appearance.js';
import {setupPanel} from './panel.js';
import {bridge,ask} from './relay.js';
import {projectFeed} from './feed.js';
import {extraContent,clearContent} from './content.js';
import {setupUpload} from './attachments.js';
let feedCursor=null, feedRequest=null, feedMore=false, historyCursor=null, returning=false;
const ACCEPTED=1, DECLINED=3, UNKNOWN=4;
const $ = id => document.getElementById(id);
let token = localStorage.getItem('exMobileToken') || '', older = '', running = 0, scope = 1, timer, backoff = 2000, pending = null;
let deviceId=localStorage.getItem('exMobileDevice')||'', boundSession=localStorage.getItem('exMobileSession')||'';
const pendingKey=()=> 'exMobilePending:'+deviceId;
const draftKey=()=> 'exMobileDraft:'+boundSession;
function activateSession(id) {
 if(boundSession!==id) {
  if(boundSession)localStorage.setItem(draftKey(),$('draft').value);
  clearContent();feedCursor=null;boundSession=id;localStorage.setItem('exMobileSession',id);
  $('draft').value=localStorage.getItem(draftKey())||'';messages.clear();older='';windowEpoch++;
 }
}
let sharing=null, pairingOffer=false;
let messages = new Map(), authEpoch = 0, sending = false, windowEpoch = 0, browsing = false;
try { pending = JSON.parse(localStorage.getItem(pendingKey())); } catch (_) { pending = null; }
$('draft').value = localStorage.getItem(draftKey()) || '';
function receiveOffer() {
 if(location.hash.length<=1 || location.hash==='#pini-link')return false;
 if(!/^#[0-9a-f]{64}$/.test(location.hash)){history.replaceState(null,'','/');return false;}
 pairingOffer=true; $('code').value=location.hash.slice(1);history.replaceState(null,'','/');
 clearContent();authEpoch++;windowEpoch++;clearTimeout(timer);connected(false);return true;
}
let live=false, online=false, platform='', peerOrigin='', peerView=null, receipts=[], receiptSeq=0;
// 双机只使用桌面返回的剩余时长。以发起查询时为起点，扣除往返时间和标签挂起的时间。
let grantClock=0, grantWall=0, grantTimer, requestNo=0, lastGrant=0;
function authorizedPeer() {
  return performance.now()<grantClock && Date.now()<grantWall ? peerOrigin : '';
}
function peerGrant(value,start) {
  if(start.id<=lastGrant)return;
  lastGrant=start.id;
  const ms=value.peerRemainingMs;
  const prior=peerOrigin;
  clearTimeout(grantTimer);
  peerOrigin=Number.isSafeInteger(ms) && ms>0 && ms<=86400000 ? value.peerOrigin||'' : '';
  grantClock=start.clock+(ms||0);grantWall=start.wall+(ms||0);
  peerOrigin=authorizedPeer();
  if(prior && prior!==peerOrigin)relay.end();
  if(!peerOrigin)return;
  grantTimer=setTimeout(()=>{
    if(start.id!==lastGrant)return;
    peerOrigin='';relay.end();
  },Math.max(0,Math.min(grantClock-performance.now(),grantWall-Date.now())));
}
const canIssue=()=>!!token && live && online && !pairingOffer && !browsing && !pending && !sending &&
  scope===2 && (!sharing||sharing.canSend===1) && running!==1;
const current=()=>({deviceId,connected:live,online,platform,scope,canSend:canIssue(),running,browsing,checking:sending,pendingId:pending?.id,
  title:$('title').textContent,latest:browsing?'':Array.from(messages.values()).at(-1)?.text?.slice(0,140)||'',
  receipts:pending?[{id:pending.id,state:UNKNOWN,at:0},...receipts.filter(r=>r.id!==pending.id)]:receipts,peer:peerView,peerOrigin:authorizedPeer(),sharing,awaiting:localStorage.getItem("piniAwaiting:"+deviceId)});
const panel=setupPanel({
  command:()=>{if(canIssue())$('draft').focus();},
  peer:()=>relay.pair(),disconnectPeer:()=>relay.disconnect(),handoff:()=>relay.handoff(),check:()=>pending?checkPending():loadReceipts(true),status
});
const relay=bridge({info:current,refresh:loadReceipts,paint:other=>{peerView=other;paint();},status,receive:receiveTransfer});
function paint(){if(live)panel.update(current());}
async function loadReceipts(manual=false){
  if(!live||!token)return false;
  const epoch=authEpoch, seq=++receiptSeq;
  try {
    const value=(await api('receipts',{})).result;
    if(epoch!==authEpoch || seq!==receiptSeq || value.device!==deviceId)return false;
    receipts=value.items;platform=value.platform;
    // 列表和按编号核对使用同一终态判定。最近 24 条未命中不能推断发送失败。
    const terminal=!sending && pending && settle(pending,receipts.find(row=>row.id===pending.id));
    if(terminal){controls();relay.pulse();}
    else if(manual)status(t('已核对本设备的发送记录'));
    paint();return true;
  }catch(e){if(epoch===authEpoch && seq===receiptSeq){status(e.message);paint();}return false;}
}
async function receiveTransfer(text,origin,stillLinked,verifySender,id){
  const epoch=authEpoch;
  if(!await loadReceipts()||browsing||epoch!==authEpoch||!canIssue()||!stillLinked()||origin!==authorizedPeer()||sharing||document.querySelector('dialog[open]'))return 3;
  const detail=origin+' → '+platform+' · '+$('title').textContent+'\n\n'+text;
  if(!await ask('核对对端交接文字',detail,'确认交给本机执行'))return 3;
  if(!await verifySender() || !await loadReceipts() || browsing || epoch!==authEpoch || !canIssue() || !stillLinked() ||
     origin!==authorizedPeer() || sharing)return 3;
  return submit(text,origin,id);
}
const offered=receiveOffer();
addEventListener('hashchange',()=>receiveOffer());
let statusUntil=0;
function status(text) {
  $('status').textContent=text;
  // 轮询不能立即覆盖刚显示的核对结果或双机连接提示。
  statusUntil=performance.now()+4500;
}
function connected(value) {
  const first=value&&!live;live=value;online=value;
  if(!value){
    historyCursor=null;returning=false;
    for(const node of document.querySelectorAll('dialog.relay[open]'))node.close();
    clearTimeout(grantTimer);relay.end();panel.reset();receipts=[];platform='';peerOrigin='';}
  if(first)loadReceipts();
  // 接入授权来自会话同步，首个回执列表超时不应吞掉双机邀请。join 自带来源和并发闸门。
  if(value && location.hash==='#pini-link')relay.join();
   $('pairing').hidden = value; $('conversation').hidden = !value; $('composer').hidden = !value; $('disconnect').hidden = !value; }
async function api(path, body, authenticated = true, timeout = 10000) {
  const epoch = authEpoch;
  const start={id:++requestNo,clock:performance.now(),wall:Date.now()};
  const response = await fetch('/api/' + path, {method:'POST', cache:'no-store', credentials:'omit', headers:{'Content-Type':'application/json', ...(authenticated ? {Authorization:'Bearer ' + token} : {})}, body:JSON.stringify(body), signal:AbortSignal.timeout(timeout)});
  const value = await response.json();
  if (authenticated && epoch !== authEpoch) throw new Error(t('连接已变化'));
  if (!value.ok) { if ((response.status===401 || (response.status===403 && ['changes','snapshot','receipts'].includes(path))) && authenticated) logout(); const error=new Error(value.error || t('请求未成功'));error.code=value.code;error.denied=response.status===403||response.status===400||response.status===409;throw error; }
  if ((path==='receipts' && value.result?.device===deviceId) ||
      ((path==='changes' || path==='snapshot') && value.result?.session===boundSession))peerGrant(value.result,start);
  return value;
}
function logout() { clearContent();feedCursor=null; authEpoch++; windowEpoch++; browsing=false; older=""; clearTimeout(timer); token = ''; messages.clear(); $('messages').replaceChildren(); localStorage.removeItem('exMobileToken'); connected(false); status(t('连接已失效，请在桌面重新配对')); }
let updateUploads=()=>{};
function controls() {
  paint();updateUploads();
  const canWrite=scope===2 && (!sharing || sharing.canSend===1);
  $('resolve').hidden=!pending || sending;
  $('control').hidden=!sharing || scope!==2;
  $('control').disabled=!online;
  $('control').textContent=t(sharing?.canSend===1?'交还控制权':'申请控制权');
  $('draft').readOnly=!!pending || sending || !canWrite;
  $('send').hidden=browsing && !pending;
  $('send').disabled=sending || !online || (!pending && (!canIssue() || !$('draft').value.trim()));
  $('send').textContent=t(pending?'核对发送':'发送');
  $('latest').hidden=!browsing;
  $('latest').disabled=!online || returning;
  let tip=scope===2 ? (running===1?'桌面正在运行':'允许发送 · 沿用桌面权限') : '只读访问';
  if(sharing && scope===2)tip=canWrite?'你正在控制 · 桌面可随时收回':'共享观看 · 发送需桌面交接';
  if(browsing && canWrite)tip='阅读历史中，回到最新后可发送';
  $('scope').textContent=t(online ? tip : '正在重连');
}
function content(article, text) {
  const parts = text.split(/```[^\n]*\n/);
  if (parts.length === 1) { const p = document.createElement('p'); p.textContent = text; article.append(p); return; }
  // 只构造文本节点，消息中的HTML、脚本及链接不能获得页面执行权限。
  let code = false;
  for (const part of text.split(/(```[^\n]*\n?|```)/g)) {
    if (part.startsWith('```')) { code = !code; continue; }
    const node = document.createElement(code ? 'pre' : 'p'); node.textContent = part; article.append(node);
  }
}
function render() {
  const list = $('messages'); const atBottom = window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 100;
  const visible = [...list.children].find(node=>node.getBoundingClientRect().bottom>100);
  const anchor = visible ? {id:visible.dataset.id,top:visible.getBoundingClientRect().top} : null;
  const existing = new Map([...list.children].map(node=>[node.dataset.id,node]));
  let index=0;
  for (const message of messages.values()) {
    let article=existing.get(message.id);
    const signature=document.documentElement.lang+JSON.stringify(message);
    if (!article) {article=document.createElement('article');article.dataset.id=message.id;}
    if (article.dataset.signature!==signature) {
      article.dataset.signature=signature;article.className=message.role===1?'user':'assistant';article.replaceChildren();
      const meta=document.createElement('div');meta.className='meta';meta.textContent=['','你','助手','工具','执行记录'].map(t)[message.role]+(message.status===1?' · '+t('进行中'):message.status===2?' · '+t('失败'):'');article.append(meta);const body=document.createElement('div');body.className='message-body';article.append(body);content(body,message.text);extraContent(article,message,api,content);
    }
    if (list.children[index]!==article) list.insertBefore(article,list.children[index]||null);
    existing.delete(message.id);index++;
  }
  for (const node of existing.values()) node.remove();
  if(document.body.dataset.page!=='1')return;
  if (atBottom) window.scrollTo(0,document.documentElement.scrollHeight);
  else if (anchor) {const node=[...list.children].find(x=>x.dataset.id===anchor.id);if(node)window.scrollBy(0,node.getBoundingClientRect().top-anchor.top);}
}
// 阅读历史期间只推进独立的状态游标，不把新消息插入当前页面。
async function syncChanges() {
  const auth=authEpoch, generation=windowEpoch;
  if(feedRequest && feedRequest.auth===auth && feedRequest.generation===generation)return feedRequest.promise;
  const request={auth,generation,promise:null};
  request.promise=(async()=>{
    const jump=returning;
    const sent=jump ? null : browsing ? historyCursor : feedCursor;
    const value=(await api('changes',sent||{})).result;
    if(auth!==authEpoch || generation!==windowEpoch || jump!==returning || (!jump && sent!==(browsing ? historyCursor : feedCursor)))return;
    if (browsing && !jump) {
      if (value.session!==boundSession) {logout();return;}
      historyCursor=projectFeed(new Map(),sent,value).cursor;
      sharing=value.sharing||null;running=value.running;scope=value.scope;
      connected(true);controls();relay.pulse();
      return;
    }
    const language=document.documentElement.lang;
    activateSession(value.session);
    const update=projectFeed(messages,sent,value);
    // 完整新快照通过校验后才离开历史；失败保留旧消息和草稿，不提前恢复发送。
    if(jump){returning=false;browsing=false;historyCursor=null;}
    messages=update.rows;feedCursor=update.cursor;feedMore=value.more===1;
    if(update.older!==undefined)older=update.older;
    if(value.appearance)applyAppearance(value.appearance);
    sharing=value.sharing||null;running=value.running;scope=value.scope;
    $('title').textContent=value.title||t('移动会话');$('older').hidden=!older;
    $('hint').textContent=value.mode===1 && sent?t('连接已重新同步，可加载更早消息'):messages.size?'':t('还没有消息');
    connected(true);controls();
    if(update.changed || language!==document.documentElement.lang)render();
    if(jump)panel.latest();
  })();
  feedRequest=request;
  try{return await request.promise;}catch(e){if(e.resetFeed && generation===windowEpoch){if(browsing)historyCursor=null;else feedCursor=null;e.message=t(e.message);}throw e;}
  finally{if(feedRequest===request)feedRequest=null;}
}
async function snapshot(before = '') {
  if(!before)return syncChanges();
  const epoch=windowEpoch;
  const value = (await api('snapshot',{before})).result;
  if(epoch!==windowEpoch)return;
  if(value.appearance)applyAppearance(value.appearance);
  sharing=value.sharing||null;
  if(value.session!==boundSession){logout();return;}
  $('title').textContent = value.title || t('移动会话'); running = value.running; scope = value.scope;
  messages=new Map([...value.items.map(x=>[x.id,x]),...messages]);older=value.older||'';
  if(messages.size>200)messages=new Map([...messages].slice(0,200));
  $('older').hidden = !older;
  $('hint').textContent = t('正在阅读历史，点击“回到最新”恢复实时更新');
  connected(true);render();controls();
}
function offline(error) {
  online=false;returning=false;relay.end();controls();
  status(error.message+' · '+t('正在重连'));
}
async function poll() {
  if (!token || pairingOffer || document.hidden) return;
  const epoch=authEpoch, generation=windowEpoch, wasOnline=online;
  try {
    await snapshot();
    if(epoch!==authEpoch || pairingOffer)return;
    if(generation!==windowEpoch && browsing)return;
    backoff=browsing ? 3000 : feedMore ? 50 : running===1 ? 250 : 2000;
    if(!wasOnline || performance.now()>=statusUntil)$('status').textContent=t('已连接桌面');
  } catch (e) {
    if(epoch!==authEpoch || generation!==windowEpoch)return;
    offline(e);backoff=Math.min(Math.max(2000,backoff*2),30000);
  }
  if (token && epoch===authEpoch && !document.hidden) {clearTimeout(timer);timer=setTimeout(poll,backoff);}
}
$('pair').onclick = async () => {
  const epoch=authEpoch; $('pair').disabled=true;
  try { const value=await api('pair',{code:$('code').value.trim(),name:$('name').value.trim()},false); if(epoch!==authEpoch)return; authEpoch++;clearTimeout(timer);connected(false);deviceId=value.device.id;localStorage.setItem('exMobileDevice',deviceId);activateSession(value.device.session);token=value.token;localStorage.setItem('exMobileToken',token);pending=null;feedCursor=null;pairingOffer=false;browsing=false;windowEpoch++;messages.clear();older='';$('code').value='';await poll(); }
  catch(e) {status(e.message);} finally {$('pair').disabled=false;}
};
$('older').onclick = async () => {
  if(!older || !live || returning)return;
  clearTimeout(timer);
  if(!browsing)historyCursor=feedCursor;
  browsing=true;
  const generation=++windowEpoch;
  controls();relay.pulse();$('older').disabled=true;
  try {await snapshot(older);}
  catch(e){if(generation===windowEpoch)offline(e);}
  finally{
    $('older').disabled=false;
    if(generation===windowEpoch && token && !document.hidden){clearTimeout(timer);timer=setTimeout(poll,3000);}
  }
};
$('latest').onclick = () => {
  if(!browsing || returning || !online)return;
  returning=true;windowEpoch++;clearTimeout(timer);controls();poll();
};
$('draft').oninput = () => {localStorage.setItem(draftKey(),$('draft').value);controls();};
// 其他标签可能已完成核对或提交新指令，旧响应不得解锁另一条指令或清除新草稿。
function owns(record) {
  if(!record || pending?.id!==record.id)return false;
  try{return JSON.parse(localStorage.getItem(pendingKey()))?.id===record.id;}
  catch{return false;}
}
function settle(record,result) {
  if(!owns(record) || result?.id!==record.id || ![ACCEPTED,DECLINED].includes(result.state))return false;
  localStorage.removeItem(pendingKey());pending=null;
  if(result.state===ACCEPTED){
    if(!record.peerOrigin && $('draft').value===record.prompt){
      $('draft').value='';
      if(localStorage.getItem(draftKey())===record.prompt)localStorage.removeItem(draftKey());
    }
    status(t('已提交桌面执行'));
  }else status(result.error || t('桌面未接受输入，草稿已保留'));
  return true;
}
function unresolved(){
  status(t('发送结果待核对，请保留请求ID并在桌面确认'));
  return UNKNOWN;
}
// 核对入口只查询原设备和原编号。即使没有回执，也绝不进入发送逻辑。
async function checkPending() {
  const record=pending, epoch=authEpoch;
  if(sending || !live || !online || !token || !owns(record))return;
  sending=true;controls();
  try {
    const value=(await api('receipts',{id:record.id})).result;
    if(epoch!==authEpoch || !owns(record))return;
    const result=value.device===deviceId ? value.items.find(row=>row.id===record.id) : null;
    if(!settle(record,result)){unresolved();return;}
    // 旧回执可能已超出最近一页。只展示这次实际查到的终态。
    ++receiptSeq;
    receipts=[result,...receipts.filter(row=>row.id!==record.id)].slice(0,24);
    if(!browsing)await snapshot().catch(()=>{});
  } catch(e) {
    if(epoch===authEpoch && owns(record))unresolved();
  } finally {sending=false;controls();relay.pulse();}
}
// 首次发送先保存意图。丢失响应后只读核对，不自动补发。
async function submit(text,origin='',requestId=''){
  if(!canIssue() || !text.trim() || localStorage.getItem(pendingKey()))return DECLINED;
  const epoch=authEpoch,record={id:requestId||crypto.randomUUID(),prompt:text,...(origin?{peerOrigin:origin}:{})};
  let attempted=false;
  sending=true;
  try {
    localStorage.setItem(pendingKey(),JSON.stringify(record));pending=record;controls();relay.pulse();
    attempted=true;
    const result=(await api('send',record)).result;
    if(epoch!==authEpoch || !owns(record))return UNKNOWN;
    if(!settle(record,result))return unresolved();
    if(!browsing)await snapshot().catch(()=>{});
    await loadReceipts();
    return result.state;
  } catch(e) {
    if(epoch!==authEpoch)return UNKNOWN;
    // 另一标签核对完毕也会清除 pending。发送后丢失所有权只表示本页结果未知。
    if(!attempted){status(e.message);return DECLINED;}
    if(!owns(record))return UNKNOWN;
    if(e.code===1 || e.denied){
      pending=null;localStorage.removeItem(pendingKey());await snapshot().catch(()=>{});status(e.message);return DECLINED;
    }
    return unresolved();
  } finally {sending=false;controls();relay.pulse();}
}
$('send').onclick=async()=>{
  if(pending)return checkPending();
  if(!canIssue())return;
  const epoch=authEpoch,text=$('draft').value;
  if(!await ask('核对指令',platform+' · '+$('title').textContent+'\n\n'+text,'确认发送'))return;
  if(epoch===authEpoch && !pending && text===$('draft').value)await submit(text);
};
$('resolve').onclick=async()=>{
  const request=pending;
  if(!request || !await ask('已在桌面核对原指令？',request.id+'\n'+t('解锁后不会自动发送。'),'确认解锁') || !owns(request) || sending)return;
  pending=null;localStorage.removeItem(pendingKey());$('resolve').hidden=true;
  controls();status(t('已按你的确认解锁，原发送记录仍保留在桌面'));
};
$('control').onclick = async () => {
  const epoch=authEpoch;
  $('control').disabled=true;
  try {
    const release=sharing?.canSend===1;
    await api('control',release?{action:2,epoch:sharing.epoch,revision:sharing.revision}:{action:1});
    if(epoch!==authEpoch)return;
    status(t(release?'已交还桌面控制':'已申请，请桌面确认'));
    await snapshot();
  } catch(e) {
    if(epoch!==authEpoch)return;
    await snapshot().catch(()=>{});status(e.message);
  } finally {$('control').disabled=false;}
};
addEventListener('visibilitychange',()=>{clearTimeout(timer);if(!document.hidden){poll();if(live)loadReceipts().then(()=>relay.pulse());}});
// 同一来源在另一标签断开或重新配对，旧标签不能继续用之前的身份操作。
addEventListener('storage',e=>{
 if(e.key==='exMobileToken' && e.newValue!==token){token='';authEpoch++;clearTimeout(timer);clearContent();messages.clear();$('messages').replaceChildren();connected(false);status(t('连接已变化'));}
 if(e.key===pendingKey()&&token){try{pending=JSON.parse(e.newValue);}catch{pending=null;}controls();}
});
$('disconnect').onclick = logout;
updateUploads=setupUpload(api,()=>!!token&&live&&online&&!pairingOffer&&!browsing&&!pending&&!sending&&scope===2&&(!sharing||sharing.canSend===1),()=>deviceId,status,()=>snapshot());
syncAppearance().catch(()=>{}).finally(()=>{controls();if(token&&!offered)poll();});
