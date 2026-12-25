// Camera frames -> barcode readers, shared by the ledger and the consigner portal.
// The screen thread does as little as possible: a frame goes to a background reader as the raw camera picture, a bitmap or
// a drawn copy, whichever works best on this phone. A new way is first checked against what is on screen.
(function(G){
"use strict";
// the reader's files carry this file's version (?v=), so a phone never mixes old and new ones
const me=new URL(document.currentScript&&document.currentScript.src||"scan-feed.js",location.href),file=n=>new URL(n+me.search,me).href,MAX=1400,KEY="scan-grab";
// phones with 4+ cores get two readers working on different camera frames at the same time
const lanes=Array.from({length:(navigator.hardwareConcurrency||2)>=4?2:1},()=>({w:null,cb:null,id:0,err:0,off:false})),can={};
let seq=0;
function boot(L){
  if(L.w||L.off)return;
  try{const w=L.w=new Worker(file("scan-worker.js"));
    w.onmessage=e=>{const d=e.data;if(d.hello){can.frame=d.frame&&"VideoFrame" in G;can.bitmap=d.bmp&&"createImageBitmap" in G;return}
      if(L.w===w&&d.id===L.id&&L.cb){if(!d.err)L.err=0;L.cb(d)}};
    w.onerror=e=>{if(e&&e.preventDefault)e.preventDefault();if(L.w===w)drop(L,"reader stopped")}}
  catch(e){L.w=null;L.off=true}}
// a reader that hangs, or that the phone shut down (low memory), is started again; it is only given up on after 5 failures in a row
function drop(L,why){
  try{if(L.w)L.w.terminate()}catch(e){}L.w=null;const cb=L.cb;L.cb=null;if(++L.err>=5)L.off=true;else setTimeout(()=>boot(L),150*L.err);if(cb)cb({err:why})}
const warm=()=>lanes.forEach(boot),dead=()=>lanes.every(L=>L.off);
// a phone that can't run background readers: the same reader, on the screen thread
let coreP=null;
const core=()=>G.ScanCore?Promise.resolve(G.ScanCore):coreP||(coreP=new Promise((res,rej)=>{const s=document.createElement("script");s.src=file("scan-core.js");s.onload=()=>res(G.ScanCore);s.onerror=()=>{coreP=null;rej(new Error("no reader"))};document.head.appendChild(s)}));
function send(L,msg,move,ms){return new Promise(res=>{
  const id=L.id=++seq,t=setTimeout(()=>{if(L.id===id&&L.cb)drop(L,"slow")},ms);L.cb=d=>{clearTimeout(t);L.cb=null;res(d)};
  try{L.w.postMessage(Object.assign({id},msg),move)}catch(e){L.cb({err:String(e&&e.message||e)})}})}
// one picture (a photo): waits for a free reader
async function read(id,level,ms){
  warm();const t0=Date.now();
  for(;;){if(dead())return core().then(C=>C.readFrame(id,level||"full",{})).catch(()=>null);const L=lanes.slice().reverse().find(x=>x.w&&!x.cb);
    if(L){const d=await send(L,{w:id.width,h:id.height,buf:id.data.buffer,level:level||"full"},[id.data.buffer],ms||15000);return d.err?null:d.r}
    if(Date.now()-t0>4000)return null;await new Promise(r=>setTimeout(r,20))}}

// crop(): the part of the video to read, as fractions {x,y,w,h}. onRead(r,frameTime). idle(): true while nothing should be read
function open(video,crop,onRead,opt){
  opt=opt||{};warm();if(dead())core().catch(()=>{});
  const o={on:true,no:0,alive:0,seen:null,sum:null,last:0,rest:0,vf:-1e9,zoomed:false,mode:"canvas",todo:null,check:0,probing:false,tries:0,stat:{},bad:0,glare:0,hit:0,ev:0,calm:0,small:false,iv:0},cvs=lanes.map(()=>null);
  const stat=m=>o.stat[m]||(o.stat[m]={n:0,main:0,got:0,read:0,all:[]}),track=()=>{const s=video.srcObject;return s&&s.getVideoTracks&&s.getVideoTracks()[0]};
  // which camera frame is showing. (A camera's currentTime is only a running clock: it moves on even when the picture doesn't.)
  // Phones without frame events, or that stop sending them, get a new number every 60 ms, and the picture itself is compared
  const events=!!video.requestVideoFrameCallback,frameNo=()=>{const now=performance.now();return events&&now-o.vf<400?o.no:"t"+Math.floor(now/60)};
  const box=()=>{const c=crop(),W=video.videoWidth,H=video.videoHeight;if(!c||!W)return null;return{W,H,x:c.x*W,y:c.y*H,w:Math.max(2,c.w*W),h:Math.max(2,c.h*H)}};
  // the raw camera picture often lies on its side compared with the screen (iPhones). The reader doesn't care which way up a label is,
  // only the box has to be turned with it: q = the box on the screen, t = how far the raw picture has to be turned to match the screen
  const spin=(q,t)=>t===90?{x:q.y,y:1-q.x-q.w,w:q.h,h:q.w}:t===270?{x:1-q.y-q.h,y:q.x,w:q.h,h:q.w}:t===180?{x:1-q.x-q.w,y:1-q.y-q.h,w:q.w,h:q.h}:q;
  // ---- three ways of taking the current camera frame; resolves to what the reader needs
  const take=async(mode,b,li,turn)=>{
    if(mode==="frame"){const t=turn==null?past.turn:turn,f=new VideoFrame(video),v=f.visibleRect||f.codedRect;
      if(!v||Math.abs(v.width/v.height/(t%180?b.H/b.W:b.W/b.H)-1)>0.02){f.close();throw new Error("shape")}
      return[{frame:f,crop:spin({x:b.x/b.W,y:b.y/b.H,w:b.w/b.W,h:b.h/b.H},t),max:MAX},[f]]}
    const k=Math.min(1,MAX/b.w),w=Math.max(1,Math.round(b.w*k)),h=Math.max(1,Math.round(b.h*k));
    if(mode==="bitmap"){const m=await createImageBitmap(video,Math.round(b.x),Math.round(b.y),Math.round(b.w),Math.round(b.h),{resizeWidth:w,resizeHeight:h,resizeQuality:"medium"});return[{bmp:m},[m]]}
    let c=cvs[li];if(!c){c=cvs[li]={cv:document.createElement("canvas")};c.cx=c.cv.getContext("2d",{willReadFrequently:true})}
    if(c.cv.width!==w)c.cv.width=w;if(c.cv.height!==h)c.cv.height=h;c.cx.drawImage(video,b.x,b.y,b.w,b.h,0,0,w,h);
    const id=c.cx.getImageData(0,0,w,h);return[{w,h,buf:id.data.buffer},[id.data.buffer]]};
  // does this way show the same picture as the screen? compared on a stamp-sized copy. null = nothing to compare yet (plain picture)
  const probe=async(m,L,t)=>{
    const b=box();if(!b)return null;const pw=32,ph=24,z=8,side=t%180,c=document.createElement("canvas");c.width=pw*z;c.height=ph*z;const x=c.getContext("2d",{willReadFrequently:true});
    try{const p=take(m,b,0,t);x.drawImage(video,b.x,b.y,b.w,b.h,0,0,pw*z,ph*z);const d=x.getImageData(0,0,pw*z,ph*z).data,[msg,mv]=await p,r=await send(L,Object.assign({probe:side?[ph,pw]:[pw,ph]},msg),mv,3000);if(r.err)return false;
      const n=pw*ph,a=new Float32Array(n),q=new Float32Array(n);let ma=0,mb=0;
      for(let i=0,k=0;i<ph*z;i++)for(let j=0;j<pw*z;j++,k+=4)a[((i/z)|0)*pw+((j/z)|0)]+=(d[k]*.3+d[k+1]*.59+d[k+2]*.11)/(z*z);
      for(let y=0;y<ph;y++)for(let i=0;i<pw;i++)q[y*pw+i]=r.stamp[t===90?(pw-1-i)*ph+y:t===270?i*ph+ph-1-y:t===180?n-1-y*pw-i:y*pw+i];
      for(let i=0;i<n;i++){ma+=a[i];mb+=q[i]}ma/=n;mb/=n;
      let aa=0,bb=0,ab=0;for(let i=0;i<n;i++){const u=a[i]-ma,v=q[i]-mb;aa+=u*u;bb+=v*v;ab+=u*v}
      return aa/n<60?null:ab/Math.sqrt(aa*bb+1e-9)>0.93}
    catch(e){return false}};
  // ---- which way costs this phone least? Each is timed for a dozen frames, the middle value counts. The answer is kept per camera size and
  // position of the phone, and timed again the next two times the scanner opens, so that one busy moment doesn't decide it for good
  const TRY=12,ua=navigator.userAgent;let past={m:"canvas",runs:0,cost:{},turn:0},at="",book={ua,by:{}};
  try{const s=JSON.parse(localStorage.getItem(KEY)||"null");if(s&&s.ua===ua&&s.by)book=s}catch(e){}
  const look=()=>{const k=video.videoWidth+"x"+video.videoHeight+"@"+((screen.orientation||{}).angle||0);if(k===at)return;
    at=k;past=book.by[k]||(book.by[k]={m:"canvas",runs:0,cost:{},turn:0});o.mode=past.m;o.todo=null;o.check=o.tries=o.bad=0;o.stat={}};
  const keep=()=>{try{localStorage.setItem(KEY,JSON.stringify(book))}catch(e){}},best=()=>Object.keys(past.cost).sort((a,b)=>past.cost[a]-past.cost[b])[0]||"canvas";
  const settle=()=>{o.todo=[];o.check=0;o.mode=past.m=best();past.runs++;keep()};
  const fail=m=>{delete past.cost[m];o.todo=(o.todo||[]).filter(x=>x!==m);o.bad=0;if(o.mode===m)o.mode=past.m=best();past.runs=0;keep()};
  const judge=(m,ms)=>{const s=stat(m);if(s.all.length>=TRY||!o.todo)return;s.all.push(ms);if(s.all.length<TRY)return;
    const v=s.all.slice().sort((a,b)=>a-b)[TRY>>1];past.cost[m]=Math.min(v,past.cost[m]||1e9);
    if(v<=3||!o.todo.length)settle();else o.check=1};
  const next=async L=>{
    const m=o.todo[0],k=at;if(!m)return settle();o.probing=true;let ok=false;
    for(const t of m==="frame"?[past.turn,0,90,270,180].filter((x,i,a)=>a.indexOf(x)===i):[0]){ok=await probe(m,L,t);if(at!==k)break;if(ok&&m==="frame")past.turn=t;if(ok!==false)break}
    o.probing=false;if(at!==k)return;
    if(ok){o.todo.shift();o.tries=0;o.check=0;o.mode=m}
    else if(ok===null){if(++o.tries>40){o.todo=[];o.check=0;o.mode=best()}else o.check=performance.now()+250}
    else if(++o.tries>=3){o.tries=0;o.todo.shift();delete past.cost[m]}};
  // ---- one frame, start to finish
  const go=async(L,li)=>{
    const id=o.seen=frameNo(),b=box();if(!b)return;look();o.last=performance.now();
    if(!o.todo&&can.frame!==undefined)o.todo=past.runs>=3?[]:["frame","bitmap","canvas"].filter(m=>m!==o.mode&&(m==="canvas"||can[m]));
    if(o.check&&!o.probing&&o.last>=o.check){L.hold=true;try{await next(L)}finally{L.hold=false}return}
    // more pixels than we read: every other frame is the middle 60% of the box at full detail
    if(b.w>MAX*1.3&&typeof id==="number"&&(o.zoomed=!o.zoomed)){b.x+=b.w*.2;b.y+=b.h*.2;b.w*=.6;b.h*=.6}
    const m=o.mode,t0=performance.now();let got,main;L.hold=true;
    try{const p=take(m,b,li);main=performance.now()-t0;got=await p}
    catch(e){L.hold=false;if(++o.bad>=2&&m!=="canvas")fail(m);return}
    const wait=performance.now()-t0-main;L.hold=false;
    if(!L.w||L.cb||!o.on){for(const x of got[1])if(x.close)x.close();return}
    const d=await send(L,Object.assign({level:"fast"},got[0]),got[1],2500);if(!o.on)return;
    if(d.err){if(++o.bad>=3&&m!=="canvas")fail(m);return}
    o.bad=0;const s=stat(m);s.n++;s.main+=main;s.got+=wait+(d.got||0);s.read+=d.ms||0;judge(m,main*2+wait+(d.got||0));
    // exactly the same picture as last time: still the same camera frame, so it can't confirm anything
    if(d.sum===o.sum)return;o.sum=d.sum;o.alive++;
    const r=d.r||{cert:null};light(r);onRead(r,id)};
  // blown-out white in the box for a while: tell the app, and darken the picture a little where the camera allows it.
  // a phone that can't keep up at full detail gets a smaller picture
  const light=r=>{const now=Date.now();if(r.cert)o.hit=now;o.glare=!r.cert&&r.glare>0.025?o.glare+1:0;if(opt.onGlare)opt.onGlare(o.glare>=5&&now-o.hit>1500);
    if(++o.calm%8)return;const tr=track(),s=o.stat[o.mode];if(!tr||!tr.applyConstraints)return;
    if(!o.small&&s&&s.n>=12&&(s.main/s.n>45||(s.read+s.got)/s.n>600)&&video.videoWidth*video.videoHeight>4e6){o.small=true;tr.applyConstraints({width:{ideal:1920},height:{ideal:1080}}).then(()=>set(tr,{})).catch(()=>{})}
    let ec=null;try{const c=tr.getCapabilities&&tr.getCapabilities();ec=c&&c.exposureCompensation}catch(e){}if(!ec||ec.min==null)return;
    const lo=Math.max(ec.min,-2),want=o.glare>=5?Math.max(lo,o.ev-.5):!o.glare&&o.ev<0?Math.min(0,o.ev+.25):o.ev;if(want!==o.ev){o.ev=want;set(tr,{exposureCompensation:want}).catch(()=>{})}};
  let slow=false;const st={},stop=()=>{o.on=false;clearInterval(o.iv)};
  const pump=()=>{
    if(!o.on)return;if(!video.isConnected){stop();return}   // the scanner was closed
    if(document.hidden||!video.videoWidth||video.readyState<2||opt.idle&&opt.idle())return;
    const id=frameNo();if(id===o.seen||performance.now()-o.last<o.rest)return;
    if(dead()){if(slow)return;slow=true;o.seen=id;o.last=performance.now();const b=box();if(!b){slow=false;return}
      Promise.all([core(),take("canvas",b,0)]).then(([C,[m]])=>C.readFrame(new ImageData(new Uint8ClampedArray(m.buf),m.w,m.h),"fast",st)).then(r=>{o.alive++;if(o.on)onRead(r||{cert:null},id)}).catch(()=>{}).then(()=>setTimeout(()=>{slow=false},60));return}
    const li=lanes.findIndex(L=>L.w&&!L.cb&&!L.hold);if(li<0)return;
    go(lanes[li],li).catch(()=>{lanes[li].hold=false}).then(()=>{if(o.on)pump()})};
  const onFrame=()=>{if(!o.on)return;o.vf=performance.now();o.no++;pump();video.requestVideoFrameCallback(onFrame)};
  if(events)video.requestVideoFrameCallback(onFrame);
  o.iv=setInterval(()=>{if(performance.now()-o.vf>150)pump()},events?60:30);
  return{
    stop,
    // changes as long as the camera delivers new pictures: stays the same when it froze
    frames(){if(opt.idle&&opt.idle())o.alive++;return o.no+":"+o.alive+(o.no?"":":"+video.currentTime)},
    // wait this long between frames (the slab just read is still lying there): keeps the phone cool. 0 = every frame
    rest(ms){o.rest=ms||0},
    info(){const s=o.stat[o.mode]||{n:0};return{cost:past.cost,turn:past.turn,mode:o.mode,lanes:lanes.filter(L=>!L.off).length,size:video.videoWidth+"x"+video.videoHeight,main:s.n?s.main/s.n:0,read:s.n?(s.got+s.read)/s.n:0,n:s.n}}}}
// camera settings (zoom, focus, flashlight, exposure) are always sent together: a new one on its own can cancel the others
function set(tr,patch){
  tr._scan=Object.assign(tr._scan||{},patch);
  return tr.applyConstraints({advanced:[Object.assign({},tr._scan)]}).catch(e=>{for(const k in patch)delete tr._scan[k];throw e})}
// when is a cert certain? One rule for every scanner in both apps: two different camera frames have to read the same number within
// 2.5 s, so one bad frame can't add a cert that doesn't exist. A weak read (part of the barcode was covered) can back up a sure one
// but never counts by itself: after eight of those the person is asked. known(cert): one read is enough for a slab already in the app
function votes(known){
  const seen=new Map();
  return{clear(){seen.clear()},
    // -> {cert} it is certain | {ask} better ask | null not yet
    add(r,id){const now=Date.now(),c=r.cert;for(const [k,v] of seen)if(now-v.t>2500)seen.delete(k);if(!c)return null;
      const v=seen.get(c)||{sure:0,weak:0,id:null};if(v.id===id)return null;v.id=id;v.t=now;r.weak?v.weak++:v.sure++;seen.set(c,v);
      if(v.sure>=2||v.sure&&v.weak||known&&known(c)){seen.clear();return{cert:c}}
      if(v.weak>=8&&!v.sure){seen.clear();return{ask:c}}
      return null}}}
G.ScanFeed={warm,read,open,dead,set,votes};
})(window);
