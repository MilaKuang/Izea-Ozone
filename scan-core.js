// Repack Ledger scan core: reads a PSA cert barcode/QR from a camera frame, tolerant of glare on the slab plastic.
// Works on ImageData only (no DOM), so it runs in a Web Worker. Needs zxing-wasm's reader (ZXingWASM global).
(function(G){
"use strict";
const OPT={ys:2,band:true,tiltN:2,tiltUp:1,tiltRot:false};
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
    if(d<bd){bd=d;best={cert:c,format:x.format,at:[Math.round(mx),Math.round(my)]}}}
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
// ---- tilted labels: find barcode patches at any angle, then cut each one out upright ----
// A PSA barcode is wide and short, so once it tilts past ~10 degrees no straight row crosses every bar
// and the reader sees nothing. Small cells whose edges all run one way (high "coherence") are grouped
// with touching cells of the same direction; each strong group is a barcode candidate.
function tiltRegions(l,w,h,cell,maxN){
  const cw=Math.floor(w/cell),ch=Math.floor(h/cell),n=cw*ch,phi=new Float32Array(n),wt=new Float32Array(n);
  for(let cy=0;cy<ch;cy++)for(let cx=0;cx<cw;cx++){let sxx=0,syy=0,sxy=0;
    const y0=Math.max(1,cy*cell),y1=Math.min(h-1,(cy+1)*cell),x0=Math.max(1,cx*cell),x1=Math.min(w-1,(cx+1)*cell);
    for(let y=y0;y<y1;y+=2)for(let x=x0;x<x1;x++){const i=y*w+x,gx=l[i+1]-l[i-1],gy=l[i+w]-l[i-w];sxx+=gx*gx;syy+=gy*gy;sxy+=gx*gy}
    const e=sxx+syy,k=cy*cw+cx;if(e<cell*cell*120)continue;const d=sxx-syy,coh=Math.sqrt(d*d+4*sxy*sxy)/e;if(coh<0.72)continue;
    phi[k]=0.5*Math.atan2(2*sxy,d);wt[k]=e*coh*coh}
  // group touching cells whose bar direction agrees (within ~12 degrees, wrapping at 180)
  const lab=new Int32Array(n).fill(-1),groups=[],near=(a,b)=>{let d=Math.abs(a-b);if(d>Math.PI/2)d=Math.PI-d;return d<0.21};
  for(let s=0;s<n;s++){if(!wt[s]||lab[s]>=0)continue;const gi=groups.length,q=[s];lab[s]=gi;let W=0,c2=0,s2=0;const cells=[];
    while(q.length){const k=q.pop(),x=k%cw,y=(k/cw)|0;cells.push(k);W+=wt[k];c2+=wt[k]*Math.cos(2*phi[k]);s2+=wt[k]*Math.sin(2*phi[k]);
      for(let dy=-1;dy<=1;dy++)for(let dx=-1;dx<=1;dx++){const X=x+dx,Y=y+dy;if(X<0||Y<0||X>=cw||Y>=ch)continue;const j=Y*cw+X;if(wt[j]&&lab[j]<0&&near(phi[j],phi[k])){lab[j]=gi;q.push(j)}}}
    groups.push({cells,W,th:0.5*Math.atan2(s2,c2)})}
  const out=[];
  for(const g of groups.filter(g=>g.cells.length>=4).sort((a,b)=>b.W-a.W).slice(0,maxN||3)){
    const c=Math.cos(g.th),s=Math.sin(g.th);let mx=0,my=0;for(const k of g.cells){mx+=(k%cw+0.5)*cell;my+=(((k/cw)|0)+0.5)*cell}mx/=g.cells.length;my/=g.cells.length;
    let u0=1e9,u1=-1e9,v0=1e9,v1=-1e9;
    for(const k of g.cells){const px=(k%cw+0.5)*cell-mx,py=(((k/cw)|0)+0.5)*cell-my,u=px*c+py*s,v=-px*s+py*c;if(u<u0)u0=u;if(u>u1)u1=u;if(v<v0)v0=v;if(v>v1)v1=v}
    // across the bars: room for the quiet zone and edge bars the cells missed; along the bars: half a cell
    const pu=(u1-u0)*0.18+cell*1.5,pv=cell*0.9;
    // a PSA barcode is much wider than tall; a tall or square patch is text, art or an edge
    if(u1-u0+2*pu<cell*5||(u1-u0+2*pu)<1.6*(v1-v0+2*pv))continue;
    out.push({th:g.th,cx:mx,cy:my,u0:u0-pu,u1:u1+pu,v0:v0-pv,v1:v1+pv,W:g.W})}
  return out}
// the patch, turned so the bars stand straight up (bilinear sampling, `up` = optional enlargement)
function upright(l,w,h,r,up){
  const c=Math.cos(r.th),s=Math.sin(r.th),PW=Math.max(8,Math.round((r.u1-r.u0)*up)),PH=Math.max(8,Math.round((r.v1-r.v0)*up)),o=new Uint8ClampedArray(PW*PH);
  for(let y=0;y<PH;y++){const v=r.v0+y/up;for(let x=0;x<PW;x++){const u=r.u0+x/up;
    let sx=r.cx+u*c-v*s,sy=r.cy+u*s+v*c;if(sx<0)sx=0;if(sy<0)sy=0;if(sx>w-1.001)sx=w-1.001;if(sy>h-1.001)sy=h-1.001;
    const x0=sx|0,y0=sy|0,fx=sx-x0,fy=sy-y0,i=y0*w+x0;
    o[y*PW+x]=(l[i]*(1-fx)+l[i+1]*fx)*(1-fy)+(l[i+w]*(1-fx)+l[i+w+1]*fx)*fy}}
  return{l:o,w:PW,h:PH}}
// 0 when the bars already stand straight (or lie flat): the plain reads above cover those
const offAxis=th=>{const a=Math.abs(th)%(Math.PI/2);return Math.min(a,Math.PI/2-a)};
// how far apart two bar directions are (they repeat every 180 degrees)
const angGap=(a,b)=>{const d=Math.abs(a-b)%Math.PI;return Math.min(d,Math.PI-d)};
// live-video order of (search size, read way); fine + flattened first, it rescued the most real labels
const TILT_PLAN=[["fine","f"],["coarse","l"],["fine","l"],["coarse","f"],["fine","s"],["coarse","s"]];
// share of the frame that is blown-out white (glare), for the on-screen hint
function glareOf(l){let n=0;for(let i=0;i<l.length;i+=3)if(l[i]>=250)n++;return n/(l.length/3)}
// level "fast": for live video, ~1 heavy step per frame. "full": every step, for a still photo.
async function readFrame0(id,level,state){
  const w=id.width,h=id.height,t0=Date.now();
  let r=await zread(id);if(r)return Object.assign(r,{how:"raw"});
  const l=lumOf(id),glare=glareOf(l),fl=flatten(l,w,h,Math.max(6,Math.round(w/70)),0.15);
  r=await zread(grayID(fl,w,h));if(r)return Object.assign(r,{how:"flat",glare});
  // tilted slab: read each barcode-looking patch turned upright.
  // Two search sizes: fine cells find short PSA barcodes, coarse cells find big or blurry ones.
  // Ways to read a patch: as is | glare-flattened | flattened, smoothed along the bars and sharpened across them.
  const fine=Math.max(7,Math.round(Math.max(w,h)/125)),coarse=Math.max(10,Math.round(Math.max(w,h)/90));
  const TV={l:g=>upright(l,w,h,g,OPT.tiltUp),f:g=>upright(fl,w,h,g,OPT.tiltUp),
    s:g=>{const p=upright(fl,w,h,g,1),s=barSmooth(p.l,p.w,p.h,0,Math.min(8,Math.max(3,Math.round(p.h/8))),0.1,0.5,OPT.ys),u=hSharpUp(s.l,p.w,s.h,1.2,1.0,2);return{l:u.l,w:u.w,h:s.h}}};
  // live video tries one size and one way per frame (the camera gives many frames); a still photo tries them all
  const PLAN=level==="full"?[[fine,"fls"],[coarse,"fls"]]:[TILT_PLAN[state?(state.tk=((state.tk|0)+1)%TILT_PLAN.length):0]].map(([c,v])=>[c==="fine"?fine:coarse,v]);
  const tried=[];
  for(const [cell,ways] of PLAN){
    const regs=tiltRegions(l,w,h,cell,level==="full"?3:OPT.tiltN).filter(x=>offAxis(x.th)>0.04);
    for(const g of regs){
      // the same barcode found at both sizes: read it once
      if(tried.some(t=>Math.abs(t.cx-g.cx)<cell*2&&Math.abs(t.cy-g.cy)<cell*2&&angGap(t.th,g.th)<0.07))continue;tried.push(g);
      for(const v of ways){const p=TV[v](g);r=await zread(grayID(p.l,p.w,p.h),{tryRotate:OPT.tiltRot});
        if(r)return Object.assign(r,{how:"tilt",glare,deg:Math.round(g.th*180/Math.PI)})}}}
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
// ---- our own Interleaved 2 of 5 reader, for old labels the main reader skips ----
// zxing wants 10 narrow bars of blank space before an ITF barcode; on some PSA labels the red border
// comes much sooner, so the barcode never reads. This reads straight rows across the box, allows a
// short margin, and only answers when several rows read the same 8 or 10 digits.
const ITF_D=["00110","10001","01001","11000","00101","10100","01100","00011","10010","01010"];
function itfRow(runs,starts){
  // runs: widths, alternating, runs[0] is a bar when starts is true
  const out=[];
  for(let i=starts?0:1;i+4<runs.length;i+=2){
    const st=runs.slice(i,i+4),n=(st[0]+st[1]+st[2]+st[3])/4;if(n<1.2)continue;
    if(st.some(x=>x>n*1.6||x<n*0.5))continue;
    const q=i>0?runs[i-1]:0;if(q<n*2.5)continue;
    for(const k of [4,5]){
      const e=i+4+10*k;if(e+3>runs.length)continue;
      const sp=runs.slice(e,e+3);if(!(sp[0]>n*1.7&&sp[1]<n*1.6&&sp[2]<n*1.6))continue;
      const qr=e+3<runs.length?runs[e+3]:n*10;if(qr<n*2.5)continue;
      let digs="",ok=true;
      for(let p=0;p<k&&ok;p++){const g=runs.slice(i+4+10*p,i+14+10*p);
        for(const off of [0,1]){const w=[g[off],g[off+2],g[off+4],g[off+6],g[off+8]],srt=w.slice().sort((a,b)=>b-a);
          if(srt[1]<srt[2]*1.5){ok=false;break}const cut=(srt[1]+srt[2])/2;const pat=w.map(x=>x>cut?"1":"0").join(""),d=ITF_D.indexOf(pat);if(d<0){ok=false;break}digs+=d}}
      if(ok)out.push(digs)}}
  return out;
}
function itfRead(l,w,h){
  const votes=new Map(),rows=Math.min(48,h),step=h/rows,W=16;
  for(let r=0;r<rows;r++){const y=Math.floor(r*step),o=y*w;
    // threshold halfway between the darkest and lightest pixel nearby
    const row=new Array(w);for(let x=0;x<w;x++)row[x]=l[o+x];
    const lo=new Array(w),hi=new Array(w);
    for(let x=0;x<w;x++){let a=255,b=0;for(let j=Math.max(0,x-W);j<=Math.min(w-1,x+W);j+=2){const v=row[j];if(v<a)a=v;if(v>b)b=v}lo[x]=a;hi[x]=b}
    const runs=[];let cur=null,n=0,first=null;
    for(let x=0;x<w;x++){const dark=hi[x]-lo[x]>40?row[x]<(lo[x]+hi[x])/2:false;if(cur===null){cur=dark;first=dark;n=1}else if(dark===cur)n++;else{runs.push(n);cur=dark;n=1}}
    runs.push(n);if(runs.length<30)continue;
    const seen=new Set();
    for(const [rr,fb] of [[runs,first],[runs.slice().reverse(),runs.length%2?first:!first]])
      for(const d of itfRow(rr,fb))seen.add(d);
    for(const d of seen)votes.set(d,(votes.get(d)||0)+1)}
  let best=null,bv=0;for(const [d,v] of votes)if(v>bv){bv=v;best=d}
  if(!best||bv<3)return null;
  let t=best;if(t.length===10&&t[0]==="0")t=t.slice(1);
  return/^\d{8,9}$/.test(t)?{cert:t,format:"ITF",how:"itf-own",rows:bv}:null;
}
// PSA certs never start with 0, so a read that does is a misread
async function readFrame(id,level,state){
  let r=await readFrame0(id,level,state);
  if(!r||!r.cert){const x=itfRead(lumOf(id),id.width,id.height);if(x)r=Object.assign(r||{},x)}
  if(r&&r.cert&&r.cert[0]==="0")return Object.assign(r,{cert:null,why:"leading0"});
  // PSA certs run up to the 100-million range: a 9-digit read starting 2-9 or a 10-digit barcode read is a misread
  if(r&&r.cert&&r.format!=="QRCode"&&(r.cert.length>9||(r.cert.length===9&&r.cert[0]!=="1")))return Object.assign(r,{cert:null,why:"range"});
  return r;
}
G.ScanCore={OPT,readFrame,itfRead,lumOf,flatten,glareOf,certOf,_t:{tiltRegions,upright,offAxis,barSmooth,hSharpUp}};
})(typeof self!=="undefined"?self:window);
