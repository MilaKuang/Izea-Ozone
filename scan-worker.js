// Background barcode reader. scan-core.js reads on its own right away; the general engine (zxing-cpp, WebAssembly, 1 MB)
// loads behind it and is only needed for photos and the odd label.
importScripts("scan-core.js"+self.location.search);
let zx=null;
const engine=()=>zx||(zx=(async()=>{
  importScripts("scan/zxing-3.1.8/zxing-reader.js");
  ZXingWASM.setZXingModuleOverrides({locateFile:p=>new URL("scan/zxing-3.1.8/"+p,self.location.href).href});
  await ZXingWASM.prepareZXingModule({fireImmediately:true});ScanCore.engine=true})().catch(e=>{zx=null;throw e}));
const st={};
// ---- camera pictures -> brightness ----
// a raw camera frame: its brightness comes as a plane of its own, so nothing has to be converted
async function fromFrame(f,q,max){
  try{
    const v=f.visibleRect||f.codedRect,fmt=f.format||"",yuv=/^(I4|NV12)/.test(fmt);if(!yuv&&!/^(RGB|BGR)[AX]$/.test(fmt))throw new Error("format "+fmt);
    const x=v.x+(Math.round(q.x*v.width)&~1),y=v.y+(Math.round(q.y*v.height)&~1),w=Math.min(v.width-(x-v.x),Math.round(q.w*v.width))&~1,h=Math.min(v.height-(y-v.y),Math.round(q.h*v.height))&~1,rect={x,y,width:w,height:h};
    const buf=new Uint8Array(f.allocationSize({rect})),p=(await f.copyTo(buf,{rect}))[0],l=new Uint8ClampedArray(w*h);
    if(yuv)for(let j=0;j<h;j++)l.set(buf.subarray(p.offset+j*p.stride,p.offset+j*p.stride+w),j*w);
    else{const r=fmt[0]==="R"?0:2;for(let j=0;j<h;j++)for(let i=0,o=p.offset+j*p.stride,k=j*w;i<w;i++,o+=4,k++)l[k]=(buf[o+r]*77+buf[o+1]*150+buf[o+2-r]*29)>>8}
    return shrink({l,width:w,height:h},max)}
  finally{f.close()}}
let ocv=null,octx=null;
function fromBitmap(b){try{const w=b.width,h=b.height;if(!ocv){ocv=new OffscreenCanvas(w,h);octx=ocv.getContext("2d",{willReadFrequently:true})}
  if(ocv.width!==w)ocv.width=w;if(ocv.height!==h)ocv.height=h;octx.drawImage(b,0,0);const id=octx.getImageData(0,0,w,h);return{l:ScanCore.lumOf(id),width:w,height:h}}finally{b.close()}}
function shrink(id,max){const L=Math.max(id.width,id.height);if(!max||L<=max*1.3)return id;const k=L/max,w=Math.floor(id.width/k),h=Math.floor(id.height/k),o=new Uint8ClampedArray(w*h),l=id.l,W=id.width;
  for(let y=0;y<h;y++){const y0=Math.floor(y*k),y1=Math.max(y0+1,Math.min(id.height,Math.floor((y+1)*k)));for(let x=0;x<w;x++){const x0=Math.floor(x*k),x1=Math.max(x0+1,Math.min(W,Math.floor((x+1)*k)));let s=0;for(let j=y0;j<y1;j++)for(let i=x0;i<x1;i++)s+=l[j*W+i];o[y*w+x]=s/((y1-y0)*(x1-x0))}}
  return{l:o,width:w,height:h}}
// a stamp-sized copy, so the page can check that a new way of taking frames shows the same picture as the screen
function stamp(id,w,h){const o=new Float32Array(w*h),n=new Float32Array(w*h),l=id.l,W=id.width,H=id.height,sx=Math.max(1,(W/w/6)|0),sy=Math.max(1,(H/h/6)|0);
  for(let y=0;y<H;y+=sy)for(let x=0;x<W;x+=sx){const k=Math.min(h-1,(y*h/H)|0)*w+Math.min(w-1,(x*w/W)|0);o[k]+=l[y*W+x];n[k]++}for(let k=0;k<o.length;k++)o[k]/=n[k]||1;return o}
// a fingerprint of the picture: two camera frames never have exactly the same noise
function print(id){const l=id.l,n=l.length,st=Math.max(1,(n/4000)|0);let h=2166136261;for(let i=0;i<n;i+=st)h=Math.imul(h^l[i],16777619);return h>>>0}
self.onmessage=async e=>{
  const m=e.data,t0=performance.now();
  try{
    let id=m.frame?await fromFrame(m.frame,m.crop,m.max):m.bmp?fromBitmap(m.bmp):new ImageData(new Uint8ClampedArray(m.buf),m.w,m.h);
    if(!id.l&&m.level!=="full")id.l=ScanCore.lumOf(id);
    const t1=performance.now();
    if(m.probe){self.postMessage({id:m.id,stamp:stamp(id,m.probe[0],m.probe[1]),got:t1-t0});return}
    if(m.level==="full")await engine();
    const r=await ScanCore.readFrame(id,m.level||"fast",st);self.postMessage({id:m.id,r,sum:id.l&&print(id),got:t1-t0,ms:performance.now()-t1})}
  catch(err){self.postMessage({id:m.id,err:String((err&&err.message)||err)})}
};
self.postMessage({hello:1,frame:typeof VideoFrame!=="undefined"&&!!VideoFrame.prototype.copyTo,bmp:typeof OffscreenCanvas!=="undefined"&&typeof ImageBitmap!=="undefined"});
// practise between messages until the reader runs at full speed, then load the engine
(async()=>{const s={};for(let i=0;i<14;i++){try{ScanCore.ownRead(ScanCore.practice(i).l,900,560,"fast",s)}catch(e){}await new Promise(r=>setTimeout(r,0))}engine().catch(()=>{})})();
