#pragma once
namespace exagent::teams::delivery {
// 固定宿主驱动经标准输入接收数据。员工只能指定界面动作，不能传入脚本、命令、网址或存档。
// 单独的浏览器进程和配置目录，不连接用户已有会话。所有交互都经浏览器原生输入事件。
inline constexpr char browserDriver[] = R"PINI(
'use strict';
const fs=require('node:fs'), path=require('node:path'), crypto=require('node:crypto');
const {spawn}=require('node:child_process'), {pathToFileURL}=require('node:url');
const {root,folder,files,actions,chrome,prefix,manifest,rows,budgetMs,csvCapture,isolatedProfile,previousHash}=JSON.parse(fs.readFileSync(0,'utf8'));
if(!Number.isInteger(budgetMs)||budgetMs<=0||budgetMs>115000)throw Error('场景预算无效');
const sceneEnd=performance.now()+budgetMs;
const hash=b=>crypto.createHash('sha256').update(b).digest('hex');
const wait=n=>new Promise(r=>setTimeout(r,n));
const entry=folder+'/index.html', url=pathToFileURL(path.join(root,entry)).href;
const allowed=new Set(), out=path.join(root,folder,'evidence');
function checkFiles(){
  for(const [file,digest] of Object.entries(files)){
    const abs=path.join(root,file);
    if(!file.startsWith(folder+'/') || file.includes('/evidence/') ||
       !abs.startsWith(path.join(root,folder)+'/') || fs.realpathSync(abs)!==abs ||
       !fs.statSync(abs).isFile() || hash(fs.readFileSync(abs))!==digest) throw Error('交付清单变化');
    allowed.add(pathToFileURL(abs).href);
  }
  if(!allowed.has(url))throw Error('缺少入口');
}
checkFiles();
if(!fs.existsSync(out))fs.mkdirSync(out,{mode:0o700});
function save(name,data){
  if(fs.realpathSync(out)!==out || path.dirname(path.join(root,name))!==out) throw Error('取证目录不匹配');
  fs.writeFileSync(path.join(root,name),data,{flag:'wx',mode:0o600});
  return hash(data);
}
const profile=isolatedProfile||fs.mkdtempSync(path.join(require('node:os').tmpdir(),'pini-web-'));
const proc=spawn(chrome,['--headless=new','--no-first-run','--no-default-browser-check',
 '--disable-extensions','--disable-background-networking','--disable-component-update',
 '--disable-sync','--disable-gpu','--disable-breakpad','--disable-default-apps','--disk-cache-size=1048576',
 '--host-resolver-rules=MAP * ~NOTFOUND','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],
 {stdio:['ignore','ignore','ignore','pipe','pipe']});
let seq=0,sessionId,mainTarget,buffer='',closed=false;
const pending=new Map(),issues=[],steps=[],shots=[],trace=[],resources=new Set();
// 默认拒绝下载。仅在指定动作期间接收一个本页 Blob，隔离区按浏览器生成的 GUID 命名。
let csv=null;
const csvLimit=256*1024;
function downloadEvent(method,p){
  const invalid=()=>{if(csv)csv.error=true;issue('隔离下载类型、数量或大小超限');proc.kill()};
  if(!csv||csv.error)return invalid();
  if(method==='Browser.downloadWillBegin'){
    if(csv.id||p.frameId!==csv.frame||!/^blob:/.test(p.url)||!(/^[a-f0-9-]{36}$/i.test(p.guid))||
       !/^[^\/\\\x00-\x1f]{1,120}\.csv$/i.test(p.suggestedFilename))return invalid();
    csv.id=p.guid;csv.name=p.suggestedFilename;
  }else if(!csv.id||p.guid!==csv.id||p.totalBytes>csvLimit||p.receivedBytes>csvLimit||p.state==='canceled'){
    return invalid();
  }else if(p.state==='completed')csv.done=true;
}
function issue(msg){if(issues.length<12)issues.push(String(msg).slice(0,140))}
function call(method,params={},session=sessionId,until=sceneEnd){
  return new Promise((resolve,reject)=>{
    const id=++seq;
    // 卡住的命令只能结束本组。操作结果不确定时也不能重发输入，迟到回执按原序号丢弃。
    const remaining=method==='Browser.close'?1200:Math.min(steps.length?8000:budgetMs,until-performance.now());
    if(remaining<=0)return reject(Error('场景或操作等待超时'));
    const timer=setTimeout(()=>{
      pending.delete(id);
      reject(Error('浏览器命令超时 '+method));
    },Math.ceil(remaining));
    timer.unref();
    pending.set(id,{resolve,reject,timer});
    proc.stdio[3].write(JSON.stringify({id,method,params,sessionId:session||undefined})+'\0');
  });
}
proc.on('exit',()=>{if(!closed)process.exit(2)});
proc.stdio[4].setEncoding('utf8');
proc.stdio[4].on('data',chunk=>{
  buffer+=chunk;
  let end;
  while((end=buffer.indexOf('\0'))>=0){
    const msg=JSON.parse(buffer.slice(0,end)); buffer=buffer.slice(end+1);
    const job=pending.get(msg.id);
    if(job){clearTimeout(job.timer);pending.delete(msg.id);msg.error?job.reject(Error(msg.error.message)):job.resolve(msg.result);continue}
    if(msg.id)continue;
    const p=msg.params;
    if(msg.method==='Browser.downloadWillBegin'||msg.method==='Browser.downloadProgress'){
      downloadEvent(msg.method,p);continue;
    }
    // 导航前开启请求拦截。只允许清单中的本地文件及页面内嵌资源，不把外部地址写入记录。
    if(msg.method==='Fetch.requestPaused'){
      const u=p.request.url.split(/[?#]/)[0];
      const permit=allowed.has(u)||u.startsWith('data:')||u.startsWith('blob:');
      if(!permit)issue('已阻止未声明资源或外链');
      const arg={requestId:p.requestId};
      if(!permit)arg.errorReason='BlockedByClient';
      call(permit?'Fetch.continueRequest':'Fetch.failRequest',arg,msg.sessionId)
        .catch(()=>{issue('请求拦截失败');proc.kill()});
      continue;
    }
    // 新页面与工作线程保持暂停，关闭附加目标失败时终止整个隔离进程。
    if(msg.method==='Target.attachedToTarget' && mainTarget && p.targetInfo.targetId!==mainTarget){
      issue('已阻止额外浏览器目标');
      call('Target.closeTarget',{targetId:p.targetInfo.targetId},null).catch(()=>proc.kill());
      continue;
    }
    if(msg.method==='Runtime.exceptionThrown')issue(p.exceptionDetails.exception?.description||p.exceptionDetails.text);
    if(msg.method==='Runtime.consoleAPICalled' && p.type==='error')issue(p.args[0]?.value||'控制台错误');
    if(msg.method==='Network.requestWillBeSent'){
      const u=p.request.url.split(/[?#]/)[0];
      if(!u.startsWith('data:')&&!u.startsWith('blob:')){
        if(!allowed.has(u))issue('未声明资源或外链');
        else resources.add(u);
      }
    }
    if(msg.method==='Network.loadingFailed')issue(p.errorText);
    if(msg.method==='Page.javascriptDialogOpening')call('Page.handleJavaScriptDialog',{accept:false}).catch(()=>{});
  }
});
async function read(expression,until=sceneEnd){
  const frameId=(await call('Page.getFrameTree',{},sessionId,until)).frameTree.frame.id;
  const {executionContextId:contextId}=await call('Page.createIsolatedWorld',{frameId,worldName:'pini-observe'},sessionId,until);
  const x=await call('Runtime.evaluate',{contextId,expression,returnByValue:true,timeout:1200},sessionId,until);
  if(x.exceptionDetails)throw Error('只读页面检查失败');
  return x.result.value;
}
async function observe(){
  return read('JSON.stringify([innerWidth,innerHeight,document.documentElement.scrollWidth,document.documentElement.scrollHeight,document.activeElement?.id,document.body.innerText.slice(0,'+(actions.length>40?96:230)+'),document.querySelector("[data-status]")?.getAttribute("data-status")?.slice(0,130)])');
}
// 每个窗口只读取同一目标，不重做触发操作。首窗过后必须仍在总预算内，严格等待最多一个窗口。
async function waitFor(s,ms,step){
  if(typeof s!=='string'||!s||s.length>160)throw Error('选择器无效');
  const start=performance.now(),deadline=Math.min(sceneEnd,start+ms);
  const check=probeTarget(s,null);
  step.windows=0;
  try{
    while(performance.now()<deadline){
      const end=Math.min(start+(++step.windows)*3000,deadline);
      while(performance.now()<end){
        const ready=await read(check,deadline),at=performance.now();
        if(ready?.hit&&!ready.disabled&&at<=deadline){step.elapsedMs=Math.ceil(at-start);return}
        await wait(Math.min(80,end-performance.now()));
      }
    }
    throw Error('等待目标可操作超时');
  }finally{step.elapsedMs??=Math.ceil(performance.now()-start)}
}
// 在隔离世界只读检查目标。屏外坐标也会收到协议应答，必须另验落点，不能把应答当作命中。
function locate(e,at){
  if(!e)return null;
  const r=e.getBoundingClientRect();
  if(!r.width||!r.height||!e.checkVisibility({opacityProperty:true,visibilityProperty:true}))return null;
  const [x,y]=at||[r.x+r.width/2,r.y+r.height/2];
  const hit=e.contains(document.elementFromPoint(x,y));
  const point={x,y,hit,disabled:e.matches(':disabled')};
  if(hit||at)return point;
  // 从内向外寻找实际可滚动区域。外框裁剪时仍允许滚动内层列表，不通过脚本滚动隐藏内容。
  const delta=(pos,start,len,mode,page)=>{
    if(mode==='hidden'||mode==='clip'||(!page&&mode==='visible'))return 0;
    return pos<start||pos>=start+len?pos-start-len/2:0;
  };
  for(let a=e.parentElement;a;a=a.parentElement){
    const b=a.getBoundingClientRect(),style=getComputedStyle(a),page=a===document.scrollingElement;
    const left=page?0:b.left+a.clientLeft,top=page?0:b.top+a.clientTop;
    const w=page?innerWidth:a.clientWidth,h=page?innerHeight:a.clientHeight;
    const dx=a.scrollWidth>w?delta(x,left,w,style.overflowX,page):0;
    const dy=a.scrollHeight>h?delta(y,top,h,style.overflowY,page):0;
    if(!dx&&!dy)continue;
    const x0=Math.max(0,left),y0=Math.max(0,top);
    const width=Math.min(innerWidth,left+w)-x0,height=Math.min(innerHeight,top+h)-y0;
    if(width<=0||height<=0)continue;
    // 滚轮可能被无关子列表接收。仅选属于当前滚动区的落点，找不到则保留缺证。
    for(const [fx,fy] of [[.5,.5],[.15,.5],[.85,.5],[.5,.15],[.5,.85]]){
      const cx=x0+width*fx,cy=y0+height*fy;
      let child=document.elementFromPoint(cx,cy);
      if(!a.contains(child))continue;
      for(;child!==a;child=child.parentElement){
        const css=getComputedStyle(child);
        if((dx&&child.scrollWidth>child.clientWidth&&/^(auto|scroll)$/.test(css.overflowX))||
           (dy&&child.scrollHeight>child.clientHeight&&/^(auto|scroll)$/.test(css.overflowY)))break;
      }
      if(child!==a)continue;
      point.wheel={x:cx,y:cy,deltaX:dx,deltaY:dy};
      return point;
    }
    break;
  }
  return point;
}
function probeTarget(s,at){
  return '('+locate+')(document.querySelector('+JSON.stringify(s)+'),'+JSON.stringify(at)+')';
}
async function point(s,at=null,step=null,activate=true){
  if(typeof s!=='string'||!s||s.length>160)throw Error('选择器无效');
  const check=probeTarget(s,at);
  let p=await read(check);
  if(activate&&p?.disabled)throw Error('目标已禁用 '+s);
  if(p?.wheel){
    // 每个目标至多发一次原生滚轮，随后只读检查。应用拦截或目标仍不可见时不猜坐标、不补发。
    await call('Input.dispatchMouseEvent',{type:'mouseWheel',...p.wheel});
    if(step)step.scrolls=(step.scrolls||0)+1;
    for(let i=0;i<4;i++){
      await wait(50);
      p=await read(check);
      if(p?.hit)break;
    }
  }
  if(!p?.hit)throw Error('目标不可见、被遮挡或已移位 '+s);
  if(activate&&p.disabled)throw Error('目标已禁用 '+s);
  return [p.x,p.y];
}
const mouse=(type,[x,y],down=false,count=1)=>call('Input.dispatchMouseEvent',{type,x,y,
 button:type==='mouseMoved'&&!down?'none':'left',buttons:down?1:0,clickCount:type==='mouseMoved'?0:count});
async function pointer(op,s,to,step){
  const p=await point(s,null,step,op!=='move');await mouse('mouseMoved',p);
  if(op==='move')return;
  const q=to?await point(to,null,step,false):p;
  // 悬停或滚动终点可能挪走起点。按下前只复核原坐标，不追着新位置重放输入。
  await point(s,p);
  if(step)step.pressAt=p;
  await mouse('mousePressed',p,true);
  if(to)for(let i=1;i<=10;i++){
    await mouse('mouseMoved',[p[0]+(q[0]-p[0])*i/10,p[1]+(q[1]-p[1])*i/10],true);await wait(18);
  }
  await mouse('mouseReleased',q);
  if(op==='doubleClick'){
    await wait(55);
    await point(s,p);
    await mouse('mousePressed',p,true,2);
    await mouse('mouseReleased',p,false,2);
  }
}
async function key(k,hold=0){
  const v={Enter:13,Space:32,Escape:27,ArrowLeft:37,ArrowUp:38,ArrowRight:39,ArrowDown:40,Tab:9,Backspace:8};
  if(typeof k!=='string'||(!Object.hasOwn(v,k)&&!/^[a-zA-Z0-9]$/.test(k)))throw Error('按键不在允许范围内');
  const opts={key:k==='Space'?' ':k,code:Object.hasOwn(v,k)?k:(/\d/.test(k)?'Digit':'Key')+k.toUpperCase(),
    windowsVirtualKeyCode:v[k]||k.toUpperCase().charCodeAt(0)};
  // 原生按钮依赖可打印按键的字符信息。保留浏览器默认行为，不补发点击或直接调用页面处理器。
  const text=k==='Enter'?'\r':k==='Space'?' ':k.length===1?k:'';
  await call('Input.dispatchKeyEvent',{type:'keyDown',...opts,text,unmodifiedText:text});
  try{
    const until=performance.now()+hold;
    while(performance.now()<until){
      await wait(Math.min(80,until-performance.now()));
      if(performance.now()<until)await call('Input.dispatchKeyEvent',{type:'keyDown',...opts,text,unmodifiedText:text,autoRepeat:true});
    }
  }finally{await call('Input.dispatchKeyEvent',{type:'keyUp',...opts})}
}
const size=(width,height)=>call('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
// 先为首屏与所有显式截图留足额度，自动探索只用剩余额度。
let reservedShots=1+actions.filter(a=>a[0]==='snap').length;
async function snap(label,explicit=false){
  if(explicit)--reservedShots;
  if(shots.length>=22-reservedShots)return;
  const data=Buffer.from((await call('Page.captureScreenshot',{format:'png'})).data,'base64');
  const file=prefix+(shots.length?'-'+shots.length:'')+'.png';
  shots.push({file,label,hash:save(file,data)});
}
// 棋盘类页面可公开当前格子和候选形状。仅按可见状态选择落点，不调用业务函数或改写状态。
async function play(limit,strategy){
  const seen=new Set();
  for(let turn=0;turn<limit;turn++){
    const [cells,pieces,pulse,ended]=await read('[[...document.querySelectorAll("[data-cell]")].slice(0,400).map(e=>[+e.dataset.cell,+e.dataset.filled,+e.dataset.echo]),[...document.querySelectorAll("[data-piece][data-shape]")].slice(0,8).filter(e=>!e.disabled&&e.dataset.shape).map(e=>[+e.dataset.piece,e.dataset.shape.slice(0,128)]),!!document.querySelector("[data-pulse]:enabled"),!!document.querySelector("[data-over]:not([hidden])")]');
    const n=Math.sqrt(cells.length);
    if(!Number.isInteger(n)||n<3)throw Error('无可读棋盘');
    const full=new Set(cells.filter(c=>c[1]).map(c=>c[0])),echo=new Set(cells.filter(c=>c[2]).map(c=>c[0]));
    const moves=[];
    for(const [pid,shape] of pieces){
      if(!Number.isInteger(pid)||!/^-?\d+,-?\d+( -?\d+,-?\d+)*$/.test(shape)){
        issue('无法读取候选形状');continue;
      }
      const offsets=shape.split(' ').map(pair=>pair.split(',').map(Number));
      // 兼容包围盒坐标和实体相对坐标，点击位置始终按首行最左实体计算。
      const [ax,ay]=[...offsets].sort(([x,y],[u,v])=>y-v||x-u)[0];
      for(let i=0;i<n*n;i++){
        // 点击锚点是最上行首个实体。后续行可以在其左侧，必须逐轴判断，不能跨行折返。
        const ids=offsets.map(([x,y])=>{
          const col=i%n+x-ax,row=Math.floor(i/n)+y-ay;
          return col>=0&&col<n&&row>=0&&row<n?row*n+col:-1;
        });
        if(ids.some(j=>j<0||full.has(j)))continue;
        const a=new Set([...full,...ids]);
        let lines=0,near=0;
        for(let j=0;j<n;j++){
          let row=0,col=0;
          for(let k=0;k<n;k++){row+=a.has(j*n+k);col+=a.has(k*n+j)}
          lines+=(row===n)+(col===n);near+=row*row+col*col;
        }
        const hits=ids.filter(j=>echo.has(j)).length;
        moves.push({pid,i,lines,hits,score:lines*1000+hits*350+near+ids.length*6});
      }
    }
    moves.sort((a,b)=>b.score-a.score);
    const m=(strategy==='crowd'&&turn>6)?moves.at(-1):moves[0];
    if(ended){await snap('结束界面');break}
    if(!m&&!pulse){issue('未找到落点，页面未显示结束');await snap('未找到落点');break}
    let center=null;
    if(pulse&&(!m||strategy!=='crowd')){
      // 释放需要瞄准和选中心两步。优先用页面标记的救局位置，否则选实体密集处。
      const selected=await read('document.querySelector("[data-cell].save")?.dataset.cell');
      const rank=i=>[...full].filter(j=>Math.abs(j%n-i%n)<=1 && Math.abs(Math.floor(j/n)-Math.floor(i/n))<=1).length;
      center=selected===undefined ? [...full].sort((a,b)=>rank(b)-rank(a))[0] : Number(selected);
      if(!Number.isInteger(center)||center<0||center>=n*n){issue('无法选择共振中心');break}
      const cell='[data-cell="'+center+'"]';
      await pointer('click','[data-pulse]');await pointer('move',cell);await wait(90);
      if(!seen.has('pulse'))await snap('共振瞄准');
      await pointer('click',cell);await wait(65);
      if(!seen.has('pulse'))await snap('确认共振后');
      seen.add('pulse');
    }else{
      await pointer('click','[data-piece="'+m.pid+'"]');
      await pointer('click','[data-cell="'+m.i+'"]');
      if(m.lines||m.hits){
        const label=m.lines>1?'多线落点':m.lines?'满线落点':'回响落点';
        if(!seen.has(label)){await wait(65);await snap(label);seen.add(label)}
      }
    }
    await wait(340);
    const actual=await observe();
    trace.push({turn,full:full.size,echo:echo.size,pulse,center,move:center===null?m:null,actual});
    if(center!==null && await read('!!document.querySelector("[data-pulse]:enabled")')){
      issue('确认共振后按钮仍可用，停止连续操作');break;
    }
    if(await read('!!document.querySelector("[data-over]:not([hidden])")')){
      await snap('结束界面');break;
    }
  }
  await snap('连续操作后');
}
async function captureCsv(selector,step){
  if(csvCapture!==1||csv)throw Error('本组 CSV 未授权或已取证');
  const dir=fs.mkdtempSync(path.join(profile,'csv-'));
  csv={frame:(await call('Page.getFrameTree')).frameTree.frame.id};
  await call('Browser.setDownloadBehavior',{behavior:'allowAndName',downloadPath:dir,eventsEnabled:true},null);
  try{
    await pointer('click',selector,null,step);
    const until=Math.min(sceneEnd,performance.now()+5000);
    while(!csv.done&&!csv.error&&performance.now()<until)await wait(40);
  }finally{
    await call('Browser.setDownloadBehavior',{behavior:'deny',eventsEnabled:false},null);
  }
  if(!csv.done||csv.error||fs.readdirSync(dir).length!==1)throw Error('没有取得唯一的 CSV 下载文件');
  const file=path.join(dir,csv.id);
  const fd=fs.openSync(file,fs.constants.O_RDONLY|fs.constants.O_NOFOLLOW|fs.constants.O_NONBLOCK);
  try{
    const stat=fs.fstatSync(fd);
    if(!stat.isFile()||stat.nlink!==1||stat.size<1||stat.size>csvLimit)throw Error('CSV 大小不符合要求');
    const bytes=Buffer.alloc(stat.size+1);
    if(fs.readSync(fd,bytes,0,bytes.length,0)!==stat.size)throw Error('CSV 文件变化');
    const data=bytes.subarray(0,stat.size);
    const text=new TextDecoder('utf-8',{fatal:true}).decode(data);
    if(text.includes('\0')||!text.includes(',')||!text.trim())throw Error('CSV 不含有效 UTF-8 表格');
    const name=prefix+'-export.csv';
    step.csv={file:name,hash:save(name,data),bytes:data.length,bom:data.subarray(0,3).toString('hex')==='efbbbf',name:csv.name};
  }finally{fs.closeSync(fd)}
}
async function main(){
  const browser=await call('Browser.getVersion');
  await call('Browser.setDownloadBehavior',{behavior:'deny'});
  const {targetId}=await call('Target.createTarget',{url:'about:blank'});
  sessionId=(await call('Target.attachToTarget',{targetId,flatten:true})).sessionId;
  mainTarget=targetId;
  // 在载入交付页之前冻结关联目标，禁止弹窗、新标签页和子目标另行执行。
  await call('Target.autoAttachRelated',{targetId,waitForDebuggerOnStart:true},null);
  await call('Target.setAutoAttach',{autoAttach:true,waitForDebuggerOnStart:true,flatten:true});
  await call('Fetch.enable',{patterns:[{urlPattern:'*',requestStage:'Request'}]});
  for(const domain of ['Page','Runtime','Network'])await call(domain+'.enable');
  await call('Network.emulateNetworkConditions',{offline:true,latency:0,downloadThroughput:0,uploadThroughput:0});
  await call('Network.setBlockedURLs',{urls:['http://*','https://*','ws://*','wss://*','ftp://*']});
  await size(1440,900);await call('Page.navigate',{url});await wait(850);
  if((await read('location.href'))!==url)throw Error('入口未正常打开');
  await snap('初始界面',true);
  steps.push({action:'离线打开入口',observed:await observe()});
  for(const a of actions){
    const [op,x,y]=a;
    const step={action:JSON.stringify(a)};
    let failure='';
    try{
      if(performance.now()>=sceneEnd)throw Error('场景预算已耗尽');
      if(op==='click'||op==='doubleClick'||op==='move'||op==='drag')await pointer(op,x,op==='drag'?y:null,step);
      // 显式滚轮只命中当前可见目标，不借自动定位多滚一次，也不重发。
      else if(op==='wheel'&&(y===120||y===-120)){
        const p=await read(probeTarget(x,null));
        if(!p?.hit||p.disabled)throw Error('滚轮目标中心不可见或不可用');
        await call('Input.dispatchMouseEvent',{type:'mouseWheel',x:p.x,y:p.y,deltaX:0,deltaY:y});
        step.wheelAt=[p.x,p.y];step.deltaY=y;
      }
      // 仅在当前焦点且中心可见的普通文本框输入。使用原生文本事件，不读取剪贴板或修改 DOM。
      else if(op==='csv')await captureCsv(x,step);
      else if(op==='insertText'&&typeof y==='string'&&y.length&&y.length<=256&&!y.includes('\0')){
        const target=JSON.stringify(x);
        const editable='(()=>{const e=document.querySelector('+target+');return !!e&&e===document.activeElement&&'+
          '(e instanceof HTMLTextAreaElement||(e instanceof HTMLInputElement&&["text","search"].includes(e.type)))&&'+
          '!e.readOnly&&!e.matches(":disabled")&&('+locate+')(e,null)?.hit})()';
        if(!await read(editable))throw Error('请先点击可见且可编辑的普通文本框');
        await call('Input.insertText',{text:y});
        step.inputUnits=y.length;
      }
      else if(op==='holdKey'&&Number.isInteger(y)&&y>=200&&y<=1500)await key(x,y);
      else if((op==='waitFor'||op==='waitReady')&&Number.isInteger(y)&&y>=100&&y<=(op==='waitReady'?12000:3000))await waitFor(x,y,step);
      else if(op==='key')await key(x);
      // 桌面浏览器改变 CSS 视口，仅能证明窄屏布局，不代表手机硬件或触摸实测。
      else if(op==='size'&&Number.isInteger(x)&&Number.isInteger(y)&&x>=320&&x<=2048&&y>=480&&y<=1200){
        await size(x,y);
        if(!await read('innerWidth==='+x+'&&innerHeight==='+y))throw Error('实际视口尺寸不符');
      }
      else if(op==='reload'){await call('Page.reload');await wait(750)}
      else if(op==='wait'&&Number.isInteger(x)&&x>=0&&x<=2000)await wait(x);
      else if(op==='snap'){
        if(shots.length>=22)throw Error('截图额度已用完');
        await snap(String(x).slice(0,45),true);
      }
      else if(op==='play'&&Number.isInteger(x)&&x>0&&x<=80&&trace.length+x<=150)await play(x,y);
      else throw Error('未知操作或超出上限');
      await wait(165);
      step.observed=await observe();
    }catch(e){failure=e.message.slice(0,120);issue(failure)}
    if(failure){
      // 封存已执行前缀及未执行数量，故障现场只读。不把尚未执行的动作记作通过。
      step.skipped=actions.length-steps.length;
      step.observed='失败 '+failure;
      if(!failure.startsWith('浏览器命令超时')&&performance.now()<sceneEnd){
        try{
          step.observed+=' '+await observe();
          if(shots.length<22){reservedShots=0;await snap('操作失败现场');step.failureShot=shots.length-1}
        }catch(e){issue('现场记录不完整 '+e.message)}
      }
    }
    steps.push(step);
    if(failure)break;
  }
  checkFiles();
  const raw=JSON.stringify(trace);
  const traceFile=prefix+'-trace.json';
  const traceHash=save(traceFile,raw);
  const record={entry,sha256:files[entry],assets:files,imageHash:shots[0].hash,steps,shots,issues,
    traceFile,traceHash,browser:browser.product,offline:true,resources:[...resources]};
  if(previousHash)record.previousHash=previousHash;
  const body=JSON.stringify(record);
  if(Buffer.byteLength(body)>65536)throw Error('实测记录超出上限');
  const recordHash=save(prefix+'.json',body);
  const proof={screenshot:shots[0].file,imageHash:shots[0].hash,record:prefix+'.json',recordHash};
  if(!manifest)return process.stdout.write(JSON.stringify(proof));
  rows.push(proof);
  manifest.groups=manifest.groups.map(({codes,expected,estimateMs,actions,resume},i)=>
    ({codes,expected,estimateMs,actions,...(resume===1?{resume}:{}),proof:rows[i]}));
  const index=JSON.stringify(manifest);
  if(Buffer.byteLength(index)>65536)throw Error('分组索引超出上限');
  const recordPath=manifest.base+'-index.json';
  const digest=save(recordPath,index);
  process.stdout.write(JSON.stringify({...rows[0],record:recordPath,recordHash:digest}));
}
const timeout=setTimeout(()=>{proc.kill();process.exit(3)},125000);
main().catch(e=>{console.error(e.message.slice(0,160));process.exitCode=1}).finally(async()=>{
  closed=true;clearTimeout(timeout);
  await Promise.race([call('Browser.close').catch(()=>{}),wait(1200)]);
  // 续段要等待浏览器正常退出并提交本地存档，未正常退出的回执不可续用。
  if(isolatedProfile && proc.exitCode===null)
    await Promise.race([new Promise(resolve=>proc.once('exit',resolve)),wait(3500)]);
  if(isolatedProfile && proc.exitCode!==0)process.exitCode=1;
  if(proc.exitCode===null)proc.kill();
});
)PINI";
}
