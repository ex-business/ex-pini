#pragma once
namespace exagent::teams::delivery {
// 固定宿主驱动经标准输入接收数据。员工只能指定界面动作，不能传入脚本、命令、网址或存档。
// 单独的浏览器进程和配置目录，不连接用户已有会话。所有交互都经浏览器原生输入事件。
inline constexpr char browserDriver[] = R"PINI(
'use strict';
const fs=require('node:fs'), path=require('node:path'), crypto=require('node:crypto');
const {spawn}=require('node:child_process'), {pathToFileURL}=require('node:url');
const {root,folder,files,actions,chrome,prefix,manifest,rows}=JSON.parse(fs.readFileSync(0,'utf8'));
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
const profile=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'pini-web-'));
const proc=spawn(chrome,['--headless=new','--no-first-run','--no-default-browser-check',
 '--disable-extensions','--disable-background-networking','--disable-component-update',
 '--disable-sync','--disable-gpu','--disable-breakpad','--disable-default-apps','--disk-cache-size=1048576',
 '--host-resolver-rules=MAP * ~NOTFOUND','--remote-debugging-pipe','--user-data-dir='+profile,'about:blank'],
 {stdio:['ignore','ignore','ignore','pipe','pipe']});
let seq=0,sessionId,mainTarget,buffer='',closed=false;
const pending=new Map(),issues=[],steps=[],shots=[],trace=[],resources=new Set();
function issue(msg){if(issues.length<12)issues.push(String(msg).slice(0,140))}
function call(method,params={},session=sessionId){
  return new Promise((resolve,reject)=>{
    const id=++seq;
    pending.set(id,{resolve,reject});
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
    if(job){pending.delete(msg.id);msg.error?job.reject(Error(msg.error.message)):job.resolve(msg.result);continue}
    const p=msg.params;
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
async function read(expression){
  const frameId=(await call('Page.getFrameTree')).frameTree.frame.id;
  const {executionContextId:contextId}=await call('Page.createIsolatedWorld',{frameId,worldName:'pini-observe'});
  const x=await call('Runtime.evaluate',{contextId,expression,returnByValue:true,timeout:1200});
  if(x.exceptionDetails)throw Error('只读页面检查失败');
  return x.result.value;
}
async function observe(){
  return read('JSON.stringify([innerWidth,innerHeight,document.documentElement.scrollWidth,document.documentElement.scrollHeight,document.activeElement?.id,document.body.innerText.slice(0,230),document.querySelector("[data-status]")?.getAttribute("data-status")?.slice(0,130)])');
}
// 仅在隔离世界查询目标，选择器按字符串传入；等待失败后停止后续动作，防止误操作。
async function waitFor(s,ms){
  if(typeof s!=='string'||!s||s.length>160)throw Error('选择器无效');
  const deadline=performance.now()+ms;
  do{
    if(await read('((e)=>{if(!e||e.matches(":disabled"))return false;const r=e.getBoundingClientRect();const hit=document.elementFromPoint(r.x+r.width/2,r.y+r.height/2);return r.width>0&&r.height>0&&e.contains(hit)})(document.querySelector('+JSON.stringify(s)+'))'))return;
    await wait(80);
  }while(performance.now()<deadline);
  throw Error('等待目标可操作超时');
}
async function point(s){
  if(typeof s!=='string'||!s||s.length>160)throw Error('选择器无效');
  const p=await read('((e)=>{if(!e)return null;const r=e.getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2,r.width,r.height]})(document.querySelector('+JSON.stringify(s)+'))');
  if(!p||!p[2]||!p[3])throw Error('目标不可见 '+s);
  return p;
}
const mouse=(type,[x,y],down=false,count=1)=>call('Input.dispatchMouseEvent',{type,x,y,
 button:type==='mouseMoved'&&!down?'none':'left',buttons:down?1:0,clickCount:type==='mouseMoved'?0:count});
async function pointer(op,s,to){
  const p=await point(s);await mouse('mouseMoved',p);
  if(op==='move')return;
  const q=to?await point(to):p;
  await mouse('mousePressed',p,true);
  if(to)for(let i=1;i<=10;i++){
    await mouse('mouseMoved',[p[0]+(q[0]-p[0])*i/10,p[1]+(q[1]-p[1])*i/10],true);await wait(18);
  }
  await mouse('mouseReleased',q);
  if(op==='doubleClick'){
    await wait(55);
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
    let failure='';
    try{
      if(op==='click'||op==='doubleClick'||op==='move'||op==='drag')await pointer(op,x,op==='drag'?y:null);
      else if(op==='holdKey'&&Number.isInteger(y)&&y>=200&&y<=1500)await key(x,y);
      else if(op==='waitFor'&&Number.isInteger(y)&&y>=100&&y<=3000)await waitFor(x,y);
      else if(op==='key')await key(x);
      else if(op==='size'&&Number.isInteger(x)&&Number.isInteger(y)&&x>=640&&x<=2048&&y>=480&&y<=1200)await size(x,y);
      else if(op==='reload'){await call('Page.reload');await wait(750)}
      else if(op==='wait'&&Number.isInteger(x)&&x>=0&&x<=2000)await wait(x);
      else if(op==='snap'){
        if(shots.length>=22)throw Error('截图额度已用完');
        await snap(String(x).slice(0,45),true);
      }
      else if(op==='play'&&Number.isInteger(x)&&x>0&&x<=80&&trace.length+x<=150)await play(x,y);
      else throw Error('未知操作或超出上限');
    }catch(e){failure=e.message.slice(0,120);issue(failure)}
    await wait(165);
    steps.push({action:JSON.stringify(a),observed:(failure?'失败 '+failure+' ':'')+await observe()});
    if(failure)break;
  }
  checkFiles();
  const raw=JSON.stringify(trace);
  const traceFile=prefix+'-trace.json';
  const traceHash=save(traceFile,raw);
  const record={entry,sha256:files[entry],assets:files,imageHash:shots[0].hash,steps,shots,issues,
    traceFile,traceHash,browser:browser.product,offline:true,resources:[...resources]};
  const body=JSON.stringify(record);
  if(Buffer.byteLength(body)>65536)throw Error('实测记录超出上限');
  const recordHash=save(prefix+'.json',body);
  const proof={screenshot:shots[0].file,imageHash:shots[0].hash,record:prefix+'.json',recordHash};
  if(!manifest)return process.stdout.write(JSON.stringify(proof));
  rows.push(proof);
  manifest.groups=manifest.groups.map(({codes,expected,estimateMs,actions},i)=>
    ({codes,expected,estimateMs,actions,proof:rows[i]}));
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
  if(proc.exitCode===null)proc.kill();
});
)PINI";
}
