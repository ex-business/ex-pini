'use strict';
import {t} from './appearance.js';

// 接入地址来自本会话的桌面邀请。两端独立配对，不共享令牌、文件或会话历史。
export function ask(title, detail, confirm, field = null) {
  const dialog=document.createElement('dialog');
  dialog.className='relay';
  const heading=document.createElement('h2'), note=document.createElement('p');
  heading.textContent=t(title);note.textContent=detail;
  dialog.append(heading,note);
  if (field) dialog.append(field);
  const actions=document.createElement('div');actions.className='actions';
  const cancel=document.createElement('button'), ok=document.createElement('button');
  cancel.textContent=t('取消');cancel.className='quiet';ok.textContent=t(confirm);
  actions.append(cancel,ok);dialog.append(actions);document.body.append(dialog);
  return new Promise(resolve=>{
    dialog.onclose=()=>{dialog.remove();resolve(false);};
    cancel.onclick=()=>dialog.close();ok.onclick=()=>{resolve(true);dialog.close();};
    dialog.showModal();
  });
}

export function bridge({info, refresh, paint, status, receive}) {
  let channel=null, child=null, peer=null, origin='', last=0, awaiting='', expiry=0;
  let busy=false, invite=false, approval=null, handshake;
  const pendingKey=()=> 'piniAwaiting:'+info().deviceId;
  const pendingId=()=>localStorage.getItem(pendingKey())||'';
  // 通道关闭不会清除已交接但未取得回执的编号，重连后仍需先核对。
  function markUnknown(){
    if(!pendingId())return;
    status(t('连接中断，请核对交接回执'));
    paint(peer?{...peer,receipt:4}:null);
  }
  function settle(key,value) {
    if(pendingId()!==key)return;
    if(value!==4)localStorage.removeItem(pendingKey());
    awaiting='';expiry=0;
    publish({...peer,receipt:value});
    status(t(value===1?'另一台电脑已接收，执行结果请在对端查看':value===3?'对端未接受交接':'交接回执未知，请在对端核对'));
  }
  function requestApproval(port,key,phase) {
    return new Promise(resolve=>{
      if(port!==channel || approval){resolve(false);return;}
      const guard=setTimeout(()=>finish(false),12500);
      function finish(approved){clearTimeout(guard);approval=null;resolve(approved);}
      approval={key,phase,finish};
      send({kind:5,key,phase});
    });
  }
  const numeric=(value, allowed)=>Number.isInteger(value)&&allowed.includes(value);
  const identity=()=>{
    const data=info();
    return data.online && data.scope===2 && data.peerOrigin && !data.sharing ? data.peerOrigin:'';
  };
  function publish(value) {peer=value;paint(value);}
  function send(message) {if(channel)channel.postMessage(message);}
  function end() {
    clearTimeout(handshake);send({kind:0});
    approval?.finish(false);
    if(channel)for(const node of document.querySelectorAll('dialog.relay[open]'))node.close();
    channel?.close();channel=null;child=null;origin='';last=0;awaiting='';expiry=0;
    publish(null);
  }
  function pulse() {
    if (!channel) return;
    if (!identity() || identity()!==origin || Date.now()>last+45000) {end();return;}
    const state=info();
    send({kind:1,platform:state.platform,ready:state.canSend?1:0,running:state.running===1?1:0});
  }
  function acceptPort(port) {
    last=Date.now();channel=port;
    // 发出端口不代表已连接。收到此端口首个有效状态后才显示成功。
    let ready=false;
    status(t('等待另一台电脑确认连接'));
    handshake=setTimeout(()=>{
      if(channel===port && !ready){end();status(t('连接未确认，请重新连接'));}
    },15000);
    channel.onmessage=async event=>{
      if (port!==channel) return;
      const data=event.data;
      if (!identity() || identity()!==origin || !data || data.kind===0) {end();return;}
      last=Date.now();
      if(data.kind===1 && ['Mac','Windows PC','Linux'].includes(data.platform)
          && numeric(data.ready,[0,1]) && numeric(data.running,[0,1])) {
        if(!ready){
          clearTimeout(handshake);ready=true;
          status(t('已确认连接，可返回原指挥台'));
        }
        publish({platform:data.platform,online:true,canSend:data.ready===1,running:data.running,receipt:pendingId()?4:(peer?.receipt||0)});
      } else if(data.kind===5 && numeric(data.phase,[1,2]) && typeof data.key==='string'
        && /^[a-f0-9-]{36}$/.test(data.key)) {
        // 第一次核对接收端再传正文。最终确认时反向核对发送端，后台标签不依赖缓存状态。
        const valid=()=>port===channel && info().canSend && origin===identity() &&
          (data.phase===1 ? !busy && !pendingId() : data.key===awaiting && pendingId()===data.key && Date.now()<expiry);
        const ready=valid() && await refresh() && valid();
        if(port===channel)send({kind:6,key:data.key,phase:data.phase,ready:ready?1:0});
      } else if(data.kind===6 && approval && approval.key===data.key && approval.phase===data.phase){
        approval.finish(data.ready===1);
      } else if(data.kind===2 && !busy && typeof data.text==='string' && data.text.trim()
          && data.text.length<=4096 && typeof data.key==='string' && /^[a-f0-9-]{36}$/.test(data.key)) {
        busy=true;
        try {
          // 只显示对方明确填写的交接文字。收件人必须先看清全文再确认，不能自动执行。
          const receipt=await receive(data.text,origin,()=>channel===port,
            ()=>requestApproval(port,data.key,2),data.key);
          if(port===channel)send({kind:3,key:data.key,receipt});
        } finally {busy=false;}
      } else if(data.kind===3 && awaiting && data.key===awaiting && numeric(data.receipt,[1,3,4])) {
        settle(data.key,data.receipt);
      }
    };
    channel.onmessageerror=end;
    pulse();
  }
  // 两端的服务均只接受同源请求。跨标签只使用绑定来源、窗口的专用消息通道。
  addEventListener('message',async event=>{
    const data=event.data;
    if(!child || event.source!==child || event.origin!==origin || !identity() ||
       event.origin!==identity() || data?.kind!==8 || data.protocol!=='pini08' || event.ports.length!==1 || channel)return;
    const port=event.ports[0];
    if(await refresh() && event.source===child && event.origin===identity() && !channel)acceptPort(port);
    else port.close();
  });
  async function join() {
    if(!window.opener || !identity() || channel || invite || location.hash!=='#pini-link')return;
    history.replaceState(null,'','/');
    invite=true;
    const target=identity(), opener=window.opener;
    try {
      if(!await ask('允许本次双机协作？',target+'\n'+t('共享在线与忙闲状态。每次收到交接文字都需要你确认，不传输文件或授权。'),'允许本次连接'))return;
      if(!await refresh() || target!==identity() || opener!==window.opener){
        if(info().connected)status(t('连接未确认，请重新连接'));
        return;
      }
      const pair=new MessageChannel();origin=target;acceptPort(pair.port1);
      opener.postMessage({protocol:'pini08',kind:8},target,[pair.port2]);
      window.opener=null;
    } finally {invite=false;}
  }
  // 设备详情只读。断开操作单独确认，旧弹窗不能断开之后新建的通道。
  async function disconnect(){
    const port=channel;
    if(port && await ask('断开双机协作？',origin+'\n'+t('保留两端当前会话。'),'断开') && port===channel)end();
  }
  async function pair(){
    if(channel){status(t('等待另一台电脑确认连接'));return;}
    if (!identity()) {
      await ask('需要两台电脑分别授权',t('在每台电脑的移动接入中选择可发送会话，互填接入地址。使用同一浏览器分别配对后再连接。'),'知道了');
      return;
    }
    const target=identity();
    if(!await ask('连接另一台电脑',target+'\n'+t('请先在此浏览器配对对端。连接后只共享忙闲状态和你确认的交接文字。'),'打开对端'))return;
    if (target!==identity())return;
    origin=target;
    child=window.open(target+'/#pini-link','_blank');
    status(t(child?'请在新页面确认连接，然后返回':'请允许打开对端页面'));
  }
  async function handoff(){
    if(pendingId()&&!awaiting){
      const key=pendingId();
      if(await ask('已在对端核对交接？',key+'\n'+t('清除待核对提示，不会重新发送。'),'确认已核对') && pendingId()===key){
        localStorage.removeItem(pendingKey());publish(peer?{...peer,receipt:0}:null);
      }
      return;
    }
    if(!peer || !channel)return pair();
    const port=channel;
    if(awaiting){status(t('上一条交接尚未核对，请到对端查看'));return;}
    if(!peer.canSend || peer.running===1 || !info().canSend){status(t('两端都需要空闲且有发送权限'));return;}
    const note=document.createElement('textarea');note.rows=5;note.maxLength=4096;
    note.placeholder=t('填写版本、工作目标和检查要求。请勿包含口令。');
    note.setAttribute('aria-label',t('交接内容'));
    const accepted=await ask('交给另一台电脑',origin+'\n'+t('只转交以下文字，不会传输项目文件。对端确认后才会执行。'),'交给对端核对',note);
    if(!accepted || !note.value.trim() || awaiting)return;
    const key=crypto.randomUUID();
    if(!await requestApproval(port,key,1) || !await refresh() || channel!==port ||
        origin!==identity() || !info().canSend || !peer?.canSend || pendingId()) {
      status(t('连接或权限已变化，未交接'));return;
    }
    localStorage.setItem(pendingKey(),key);
    awaiting=key;expiry=Date.now()+90000;
    publish({...peer,receipt:0});
    send({kind:2,key:awaiting,text:note.value.trim()});
    status(t('已转交文字，请切换到对端页面确认'));
  }
  setInterval(()=>{
    if(expiry && Date.now()>=expiry && peer){expiry=0;awaiting='';markUnknown();}
    pulse();
  },10000);
  addEventListener('pagehide',end);
  return {pair,disconnect,handoff,end,join,pulse};
}
