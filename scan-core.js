// Repack Ledger scan core: reads a PSA cert barcode/QR from a camera frame, tolerant of glare on the slab plastic.
// Works on ImageData only (no DOM), so it runs in a Web Worker. Needs zxing-wasm's reader (ZXingWASM global).
(function(G){
"use strict";
const OPT={ys:2,band:true};
// newer PSA labels use Code 128 (or a QR on the back); older labels use Interleaved 2 of 5 (ITF), some Code 39
const FORMATS=["Code128","QRCode","ITF","Code39"];
const certOf=t=>{const s=String(t||"").trim();const m=s.match(/(?:cert(?:ificate)?[^0-9]{0,12}|\/)(\d{7,10})(?!\d)/i);if(m)return m[1];const d=s.replace(/[\s-]/g,"");return /^\d{7,10}$/.test(d)?d:null};
async function zread(id,opt){
  // one clean line across a Code 128 is enough: its checksum guards the read
  const r=await G.ZXingWASM.readBarcodes(id,Object.assign({formats:FORMATS,tryHarder:true,maxNumberOfSymbols:4,minLineCount:1},opt||{}));
  // more than one label in view (a stack of slabs): take the one closest to the middle of the box
  let best=null,bd=1e18;const cx=id.width/2,cy=id.height/2;
  for(const x of r){if(!x.isValid)continue;
    // ITF has no built-in check: only a full 8-digit or 10-digit read counts (a 9-digit cert is printed as 0 + cert)
    let t=String(x.text||"").trim();if(x.format==="ITF"){if(!/^\d{8}$|^\d{10}$/.test(t))continue;if(t.length===10&&t[0]==="0")t=t.slice(1)}
    const c=certOf(t);if(!c)continue;
    const p=x.position,mx=p?(p.topLeft.x+p.topRight.x+p.bottomLeft.x+p.bottomRight.x)/4:cx,my=p?(p.topLeft.y+p.topRight.y+p.bottomLeft.y+p.bottomRight.y)/4:cy,d=(mx-cx)*(mx-cx)+(my-cy)*(my-cy);
    if(d<bd){bd=d;best={cert:c,format:x.format}}}
  return best;
}
function lumOf(id){const d=id.data,n=id.width*id.height,g=new Uint8ClampedArray(n);for(let i=0,j=0;i<n;i++,j+=4)g[i]=(d[j]*77+d[j+1]*150+d[j+2]*29)>>8;return g}
function grayID(g,w,h){const id=new ImageData(w,h),d=id.data,u=new Uint32Array(d.buffer);for(let i=0;i<w*h;i++){const v=g[i];u[i]=0xff000000|(v<<16)|(v<<8)|v}return id}
// ---- glare flattening: stretch each patch between its local black and white level ----
// min/max are found on a half-size copy (glare changes slowly), then read back with bilinear interpolation
function half(l,w,h){const W=w>>1,H=h>>1,o=new Uint8ClampedArray(W*H);for(let y=0;y<H;y++)for(let x=0;x<W;x++){const i=2*y*w+2*x;o[y*W+x]=(l[i]+l[i+1]+l[i+w]+l[i+w+1]+2)>>2}return{l:o,w:W,h:H}}
function slide1(src,dst,len,stride,count,cstride,r,isMax){
  const k=2*r+1,g=new Uint8ClampedArray(len+k),hh=new Uint8ClampedArray(len+k);
  for(let c=0;c<count;c++){const base=c*cstride;
    for(let i=0;i<len;i+=k){let m=isMax?0:255;const e=Math.min(len,i+k);for(let j=i;j<e;j++){const v=src[base+j*stride];m=isMax?(v>m?v:m):(v<m?v:m);g[j]=m}m=isMax?0:255;for(let j=e-1;j>=i;j--){const v=src[base+j*stride];m=isMax?(v>m?v:m):(v<m?v:m);hh[j]=m}}
    for(let j=0;j<len;j++){const a=j-r<0?0:j-r,b=j+r>=len?len-1:j+r,x=hh[a],y=g[b];dst[base+j*stride]=isMax?(x>y?x:y):(x<y?x:y)}}
}
function boxBlur(a,w,h,r){const out=new Float32Array(w*h),tmp=new Float32Array(w*h),n=2*r+1;
  for(let y=0;y<h;y++){let s=0;const o=y*w;for(let x=-r;x<=r;x++)s+=a[o+Math.min(w-1,Math.max(0,x))];for(let x=0;x<w;x++){tmp[o+x]=s/n;s+=a[o+Math.min(w-1,x+r+1)]-a[o+Math.max(0,x-r)]}}
  for(let x=0;x<w;x++){let s=0;for(let y=-r;y<=r;y++)s+=tmp[Math.min(h-1,Math.max(0,y))*w+x];for(let y=0;y<h;y++){out[y*w+x]=s/n;s+=tmp[Math.min(h-1,y+r+1)*w+x]-tmp[Math.max(0,y-r)*w+x]}}
  return out}
function flatten(l,w,h,r,floor){
  const s=half(l,w,h),r2=Math.max(3,r>>1),t=new Uint8ClampedArray(s.w*s.h),mx=new Uint8ClampedArray(s.w*s.h),mn=new Uint8ClampedArray(s.w*s.h);
  slide1(s.l,t,s.w,1,s.h,s.w,r2,true);slide1(t,mx,s.h,s.w,s.w,1,r2,true);slide1(s.l,t,s.w,1,s.h,s.w,r2,false);slide1(t,mn,s.h,s.w,s.w,1,r2,false);
  const B=boxBlur(mx,s.w,s.h,r2),K=boxBlur(mn,s.w,s.h,r2),o=new Uint8ClampedArray(w*h),W=s.w,H=s.h;
  for(let y=0;y<h;y++){const fy=Math.min(H-1.001,Math.max(0,y/2-0.25)),y0=fy|0,ay=fy-y0;
    for(let x=0;x<w;x++){const fx=Math.min(W-1.001,Math.max(0,x/2-0.25)),x0=fx|0,ax=fx-x0,i=y0*W+x0;
      const b=(B[i]*(1-ax)+B[i+1]*ax)*(1-ay)+(B[i+W]*(1-ax)+B[i+W+1]*ax)*ay,k=(K[i]*(1-ax)+K[i+1]*ax)*(1-ay)+(K[i+W]*(1-ax)+K[i+W+1]*ax)*ay;
      const rg=Math.max(b-k,floor*b+8);let v=1-(b-l[y*w+x])/rg;o[y*w+x]=v<0?0:v>1?255:v*255}}
  return o}
// ---- bar direction: smooth along the bars, ignoring the brightest samples (glare) ----
function barRegion(l,w,h,cell){
  const cw=Math.floor(w/cell),ch=Math.floor(h/cell),arr=[],rowS=new Float32Array(ch),cells=[];
  for(let cy=0;cy<ch;cy++)for(let cx=0;cx<cw;cx++){let sxx=0,syy=0,sxy=0;
    for(let y=cy*cell+1;y<(cy+1)*cell-1;y+=2)for(let x=cx*cell+1;x<(cx+1)*cell-1;x++){const i=y*w+x,gx=l[i+1]-l[i-1],gy=l[i+w]-l[i-w];sxx+=gx*gx;syy+=gy*gy;sxy+=gx*gy}
    const e=sxx+syy;if(e<cell*cell*100)continue;const d=sxx-syy,coh=Math.sqrt(d*d+4*sxy*sxy)/e;if(coh<0.75)continue;const th=0.5*Math.atan2(2*sxy,d);if(Math.abs(th)<0.35){arr.push([th,e*coh]);rowS[cy]+=e*coh;cells.push([cx,cy])}}
  if(arr.length<4)return null;arr.sort((a,b)=>a[0]-b[0]);const tot=arr.reduce((s,a)=>s+a[1],0);let acc=0,th=0;for(const a of arr){acc+=a[1];if(acc>=tot/2){th=a[0];break}}
  // strongest run of rows = the barcode band
  let best=0;for(let y=1;y<ch;y++)if(rowS[y]>rowS[best])best=y;const lim=rowS[best]*0.25;let y0=best,y1=best;while(y0>0&&rowS[y0-1]>lim)y0--;while(y1<ch-1&&rowS[y1+1]>lim)y1++;
  let x0=cw,x1=0;for(const [cx,cy] of cells)if(cy>=y0&&cy<=y1){if(cx<x0)x0=cx;if(cx>x1)x1=cx}
  const mx=Math.round((x1-x0+1)*cell*0.25)+cell;
  return{th,y0:Math.max(0,(y0-1)*cell),y1:Math.min(h,(y1+2)*cell),x0:Math.max(0,x0*cell-mx),x1:Math.min(w,(x1+1)*cell+mx)}}
function cropL(l,w,r){const W=r.x1-r.x0,H=r.y1-r.y0,o=new Uint8ClampedArray(W*H);for(let y=0;y<H;y++)o.set(l.subarray((r.y0+y)*w+r.x0,(r.y0+y)*w+r.x1),y*W);return{l:o,w:W,h:H}}
// output keeps every `ys`-th row (the reader only needs some rows across the barcode)
function barSmooth(l,w,h,th,R,q0,q1,ys){
  const H=Math.floor(h/ys),o=new Uint8ClampedArray(w*H),sh=-Math.tan(th),buf=new Float32Array(2*R+1);
  for(let Y=0;Y<H;Y++){const y=Y*ys;for(let x=0;x<w;x++){let n=0;
    for(let k=-R;k<=R;k++){const yy=y+k;if(yy<0||yy>=h)continue;const xx=x+k*sh;if(xx<0||xx>w-1.001)continue;const x0=xx|0,f=xx-x0,i=yy*w+x0,v=l[i]*(1-f)+l[i+1]*f;
      let j=n++;while(j>0&&buf[j-1]>v){buf[j]=buf[j-1];j--}buf[j]=v}
    if(!n){o[Y*w+x]=l[y*w+x];continue}const lo=Math.floor(n*q0),hi=Math.max(lo+1,Math.ceil(n*q1));let s=0;for(let k=lo;k<hi;k++)s+=buf[k];o[Y*w+x]=s/(hi-lo)}}
  return{l:o,h:H}}
function hSharpUp(l,w,h,sig,amt,up){const W=w*up,o=new Uint8ClampedArray(W*h),k=Math.ceil(sig*3),g=[];let gs=0;for(let i=-k;i<=k;i++){const v=Math.exp(-i*i/(2*sig*sig));g.push(v);gs+=v}
  const row=new Float32Array(w);
  for(let y=0;y<h;y++){const b=y*w;for(let x=0;x<w;x++){let a=0;for(let j=-k;j<=k;j++)a+=l[b+Math.min(w-1,Math.max(0,x+j))]*g[j+k];row[x]=l[b+x]+amt*(l[b+x]-a/gs)}
    for(let X=0;X<W;X++){const xs=(X+0.5)/up-0.5,x0=Math.max(0,Math.min(w-2,Math.floor(xs))),f=Math.max(0,Math.min(1,xs-x0));const v=row[x0]*(1-f)+row[x0+1]*f;o[y*W+X]=v<0?0:v>255?255:v}}
  return{l:o,w:W}}
// share of the frame that is blown-out white (glare), for the on-screen hint
function glareOf(l){let n=0;for(let i=0;i<l.length;i+=3)if(l[i]>=250)n++;return n/(l.length/3)}
// level "fast": for live video, ~1 heavy step per frame. "full": every step, for a still photo.
async function readFrame(id,level,state){
  const w=id.width,h=id.height,t0=Date.now();
  let r=await zread(id);if(r)return Object.assign(r,{how:"raw"});
  const l=lumOf(id),glare=glareOf(l),fl=flatten(l,w,h,Math.max(6,Math.round(w/70)),0.15);
  r=await zread(grayID(fl,w,h));if(r)return Object.assign(r,{how:"flat",glare});
  const reg=barRegion(l,w,h,12),R=Math.max(4,Math.round(w/110));
  if(!reg||reg.x1-reg.x0<60||reg.y1-reg.y0<12)return{cert:null,glare,ms:Date.now()-t0};
  const th=reg.th,bb=OPT.band?cropL(fl,w,reg):{l:fl,w,h},bw=bb.w,bh=bb.h;
  const vars=level==="full"?[[0.1,0.5,false],[0.1,0.5,true],[0.25,0.75,false],[0.25,0.75,true]]:[state&&state.flip?[0.25,0.75,true]:[0.1,0.5,true]];
  if(state)state.flip=!state.flip;
  for(const [q0,q1,up] of vars){
    const s=barSmooth(bb.l,bw,bh,th,R,q0,q1,OPT.ys);
    if(up){const u=hSharpUp(s.l,bw,s.h,1.2,1.0,2);r=await zread(grayID(u.l,u.w,s.h),{tryRotate:false})}
    else r=await zread(grayID(s.l,bw,s.h),{tryRotate:false});
    if(r)return Object.assign(r,{how:"bars",glare});
  }
  return{cert:null,glare,ms:Date.now()-t0};
}
G.ScanCore={OPT,readFrame,lumOf,flatten,glareOf,certOf};
})(typeof self!=="undefined"?self:window);
