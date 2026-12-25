// Repack Ledger scan core: reads a PSA cert barcode/QR from a camera frame, tolerant of glare, blur, tilt and dim light.
// No DOM, so it runs in a Web Worker. Live video uses our own reader on every frame (a few ms). The general engine
// (zxing-wasm, ZXingWASM global) is slow, so on video it only gets an occasional look, for QR codes and unusual labels;
// for photos every step runs.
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
function lumOf(id){const d=id.data,n=id.width*id.height,g=new Uint8ClampedArray(n);
  if(d.byteOffset%4===0){const u=new Uint32Array(d.buffer,d.byteOffset,n);for(let i=0;i<n;i++){const v=u[i];g[i]=((v&255)*77+(v>>8&255)*150+(v>>16&255)*29)>>8}return g}
  for(let i=0,j=0;i<n;i++,j+=4)g[i]=(d[j]*77+d[j+1]*150+d[j+2]*29)>>8;return g}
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
// ---- find barcode patches ----
// Direction and strength of the edges in small cells, measured on a half-size copy: a quarter of the work, and the
// averaging hides camera noise in dim light. Both search sizes come out of the same pass.
function edgeCells(l,w,h,c){
  const cw=(w/c)|0,ch=(h/c)|0,n=cw*ch,xx=new Int32Array(n),yy=new Int32Array(n),xy=new Int32Array(n);
  for(let cy=0;cy<ch;cy++)for(let y=cy*c,ye=Math.min(h-1,y+c);y<ye;y++){let i=y*w,k=cy*cw;
    for(let cx=0;cx<cw;cx++,k++){const e=Math.min(y*w+w-1,y*w+(cx+1)*c);let a=0,b=0,d=0,p=l[i],q=l[i+w];
      for(;i<e;i++){const r=l[i+1],s=l[i+w+1],m=s-p,t=r-q,gx=m+t,gy=m-t;a+=gx*gx;b+=gy*gy;d+=gx*gy;p=r;q=s}
      xx[k]+=a;yy[k]+=b;xy[k]+=d}}
  return{xx,yy,xy,cw,ch,c}}
function coarser(m){const cw=m.cw>>1,ch=m.ch>>1,n=cw*ch,o={xx:new Int32Array(n),yy:new Int32Array(n),xy:new Int32Array(n),cw,ch,c:m.c*2};
  for(const f of ["xx","yy","xy"]){const s=m[f],d=o[f];for(let y=0;y<ch;y++)for(let x=0;x<cw;x++){const i=2*y*m.cw+2*x;d[y*cw+x]=s[i]+s[i+1]+s[i+m.cw]+s[i+m.cw+1]}}
  return o}
// exact direction of a patch, measured on the full-size picture
function trueDir(L,W,H,cells,cw,cell,th){
  const step=Math.max(1,Math.round(cells.length*cell*cell/9000));let a=0,b=0,d=0;
  for(let z=0;z<cells.length;z++){const k=cells[z],x0=(k%cw)*cell,y0=((k/cw)|0)*cell,x1=Math.min(W-1,x0+cell),y1=Math.min(H-1,y0+cell);
    for(let y=y0+(z%step);y<y1;y+=step){let i=y*W+x0;for(let x=x0;x<x1;x++,i++){const m=L[i+W+1]-L[i],t=L[i+1]-L[i+W],gx=m+t,gy=m-t;a+=gx*gx;b+=gy*gy;d+=gx*gy}}}
  const r=0.5*Math.atan2(2*d,a-b);return angGap(r,th)<0.3?r:th}
function patches(m,maxN,L,W0,H0,up){
  const {cw,ch,c:cell,xx,yy,xy}=m,n=cw*ch,C=new Float32Array(n),S=new Float32Array(n),wt=new Float32Array(n),area=cell*cell;
  // camera noise adds the same amount in every direction: take it out before judging how one-directional a cell is
  const hist=new Int32Array(64);let hn=0;
  for(let k=0;k<n;k+=3){const d=xx[k]-yy[k],v=(xx[k]+yy[k]-Math.sqrt(d*d+4*xy[k]*xy[k]))/(2*area);hist[v<=1?0:Math.min(63,(Math.log(v)*6)|0)]++;hn++}
  let nb=0,acc=hist[0];while(acc<hn*0.3&&nb<63)acc+=hist[++nb];const nz=Math.min(nb?Math.exp((nb+0.5)/6):0,160)*area;
  const e0=Math.max(area*22,nz*2.2);
  for(let k=0;k<n;k++){const e=xx[k]+yy[k];if(e<e0)continue;const d=xx[k]-yy[k],x2=2*xy[k],r=Math.sqrt(d*d+x2*x2);
    if((e+r)/2<e0)continue;const coh=r/Math.max(r,e-1.5*nz);if(coh<0.7)continue;C[k]=d/r;S[k]=x2/r;wt[k]=r*coh}
  // group touching cells whose bars run the same way (within ~12 degrees)
  const seen=new Uint8Array(n),q=new Int32Array(n),groups=[];
  for(let s=0;s<n;s++){if(!wt[s]||seen[s])continue;let qn=0,qi=0,W=0,c2=0,s2=0;q[qn++]=s;seen[s]=1;
    while(qi<qn){const k=q[qi++],x=k%cw,y=(k/cw)|0,ck=C[k],sk=S[k],w=wt[k];W+=w;c2+=w*ck;s2+=w*sk;
      const xa=x?x-1:0,xb=x<cw-1?x+1:x,ya=y?y-1:0,yb=y<ch-1?y+1:y;
      for(let Y=ya;Y<=yb;Y++)for(let j=Y*cw+xa,je=Y*cw+xb;j<=je;j++)if(wt[j]&&!seen[j]&&C[j]*ck+S[j]*sk>0.913){seen[j]=1;q[qn++]=j}}
    if(qn>=3)groups.push({cells:q.slice(0,qn),W,th:0.5*Math.atan2(s2,c2)})}
  for(const g of groups)g.sc=g.W/g.cells.length*Math.sqrt(Math.min(g.cells.length,50));
  groups.sort((a,b)=>b.sc-a.sc);if(groups.length>12)groups.length=12;
  // box along and across the bars. A slab tipped two ways leans the barcode's long side away from square to its bars:
  // `sk` is that lean, so the rows we read later follow the barcode and not just the bars
  const boxOf=(cells,th)=>{const c=Math.cos(th),s=Math.sin(th),N=cells.length;let mx=0,my=0;for(const k of cells){mx+=(k%cw+0.5)*cell;my+=(((k/cw)|0)+0.5)*cell}mx/=N;my/=N;
    let uu=0,uv=0;for(const k of cells){const px=(k%cw+0.5)*cell-mx,py=(((k/cw)|0)+0.5)*cell-my,u=px*c+py*s,v=py*c-px*s;uu+=u*u;uv+=u*v}
    let sk=uu>N*cell*cell*2?uv/uu:0;sk=Math.max(-0.5,Math.min(0.5,sk));if(Math.abs(sk)<0.03)sk=0;
    let u0=1e9,u1=-1e9,v0=1e9,v1=-1e9;for(const k of cells){const px=(k%cw+0.5)*cell-mx,py=(((k/cw)|0)+0.5)*cell-my,u=px*c+py*s,v=py*c-px*s-sk*u;if(u<u0)u0=u;if(u>u1)u1=u;if(v<v0)v0=v;if(v>v1)v1=v}
    return{th,sk,cx:mx,cy:my,u0,u1,v0,v1}};
  const top=groups.map(g=>{const th=up>1?trueDir(L,W0,H0,g.cells,cw,cell*up,g.th):g.th;return Object.assign(boxOf(g.cells,th),{W:g.W,sc:g.sc,cells:g.cells})}),out=[];
  // a reflection can cut one barcode into two patches that lie on the same line: put them back together
  for(let i=0;i<top.length;i++)for(let j=i+1;j<top.length;j++){const a=top[i],b=top[j];if(b.W<a.W*0.08||angGap(a.th,b.th)>0.12)continue;
    const c=Math.cos(a.th),s=Math.sin(a.th),dx=b.cx-a.cx,dy=b.cy-a.cy,uo=dx*c+dy*s,du=Math.abs(uo),dv=Math.abs(dy*c-dx*s-a.sk*uo),wa=a.u1-a.u0,wb=b.u1-b.u0,ha=a.v1-a.v0+cell,hb=b.v1-b.v0+cell;
    const gap=du-(wa+wb)/2;if(dv>Math.max(ha,hb)*0.6||gap>(wa+wb)*0.6+cell*2||gap<-cell||Math.min(ha,hb)<Math.max(ha,hb)*0.3)continue;
    const cells=new Int32Array(a.cells.length+b.cells.length);cells.set(a.cells);cells.set(b.cells,a.cells.length);out.push(Object.assign(boxOf(cells,a.th),{sc:Math.min(a.sc,b.sc)*1.05}))}
  for(const g of top)out.push(g);
  const res=[];
  for(const g of out){const pu=(g.u1-g.u0)*0.26+cell*1.5,pv=cell*0.9,wd=g.u1-g.u0+2*pu,ht=g.v1-g.v0+2*pv;
    // a PSA barcode is much wider than tall; a tall or square patch is text, art or an edge
    if(wd<cell*5||wd<1.5*ht||g.u1-g.u0>1.02*Math.max(cw,ch)*cell||g.v1-g.v0>0.5*ch*cell)continue;
    res.push({th:g.th,sk:g.sk,cx:g.cx*up,cy:g.cy*up,u0:(g.u0-pu)*up,u1:(g.u1+pu)*up,v0:(g.v0-pv)*up,v1:(g.v1+pv)*up,core:(g.u1-g.u0+cell)*up,sc:g.sc})}
  return res.sort((a,b)=>b.sc-a.sc).slice(0,maxN)}
// ---- blur-tolerant Code 128 reader ----
// The main reader needs crisp bar edges. When the label is small in the frame, out of focus or dim the edges smear
// together, but a PSA barcode is still a fixed grid of symbols with a checksum. So: average along the bars into one clean
// line, lay the grid over it, and pick the symbols whose blurred pattern fits best. It only answers when the start, stop
// and checksum are right and every symbol fits well.
const C128=("212222222122222221121223121322131222122213122312132212221213221312231212112232122132122231113222123122123221223211221132221231213212223112312131311222321122321221312212322112322211212123212321232121111323131123131321112313132113132311211313231113231311112133112331132131113123113321133121313121211331231131213113213311213131311123311321331121312113312311332111314111221411431111111224111422121124121421141122141221112214112412122114122411142112142211241211221114413111241112134111111242121142121241114212124112124211411212421112421211212141214121412121111143111341131141114113114311411113411311113141114131311141411131211412211214211232").match(/.{6}/g);
const C128_STOP="2331112",SPM=4; // samples per module
const toBits=(p)=>{const b=[];[...p].forEach((n,i)=>{for(let k=0;k<+n;k++)b.push(i%2?0:1)});return b};
const c128Bits=C128.map(toBits),c128Stop=toBits(C128_STOP);
// the blurred step from white to black, as a table
const STEP=(()=>{const n=1201,t=new Float32Array(n);let s=0;const d=new Float64Array(n);for(let i=0;i<n;i++){const x=(i-600)/200;d[i]=Math.exp(-x*x/2)}for(let i=0;i<n;i++){s+=d[i];t[i]=s}for(let i=0;i<n;i++)t[i]/=s;return t})();
// a run of modules blurred and sampled: out covers modules [a,b). gain = how much wider the ink made every bar
function synth(bits,a,b,sig,gain,out){
  const N=(b-a)*SPM,n=bits.length,k=200/(sig*SPM),R=3*sig*SPM,g=gain/2*SPM;out.fill(0,0,N);
  const from=Math.max(0,Math.floor(a-3*sig-1-Math.abs(gain))),to=Math.min(n,Math.ceil(b+3*sig+1+Math.abs(gain)));
  let on=from>0?bits[from-1]:0;if(on)out.fill(1,0,N);
  for(let m=from;m<=to;m++){const v=m<n?bits[m]:0;if(v===on)continue;on=v;const e=(m-a)*SPM+(v?-g:g)-0.5,sg=v?1:-1;
    let i0=Math.ceil(e-R),i1=Math.floor(e+R);if(i0<0)i0=0;if(i1>N-1)i1=N-1;
    for(let i=i0;i<=i1;i++)out[i]+=sg*STEP[(600+(i-e)*k+0.5)|0];
    for(let i=Math.max(0,i1+1);i<N;i++)out[i]+=sg}
  return out}
function ncc(y,o,t,to,n){let sy=0,st=0,yy=0,tt=0,yt=0;for(let i=0;i<n;i++){const a=y[o+i],b=t[to+i];sy+=a;st+=b;yy+=a*a;tt+=b*b;yt+=a*b}
  const vy=yy-sy*sy/n,vt=tt-st*st/n;return vy<=1e-6||vt<=1e-6?0:(yt-sy*st/n)/Math.sqrt(vy*vt)}
const SIGS=[0.5,0.7,0.95,1.25],PRE=0.45,QS=[0,0.05,-0.05,0.11,-0.11,0.18,-0.18,0.27,-0.27];
// symbols of a 107-code sequence -> the digits it spells, or null
function c128Text(seq){let set=seq[0]===105?"C":seq[0]===104?"B":"A",t="";
  for(let i=1;i<seq.length-1;i++){const v=seq[i];
    if(set==="C"){if(v<100)t+=(v<10?"0":"")+v;else if(v===100)set="B";else if(v===101)set="A";else return null}
    else{if(v===99)set="C";else if(v===100&&set==="A")set="B";else if(v===101&&set==="B")set="A";else if(v>=16&&v<=25)t+=v-16;else return null}}
  return t}
// samples of line p (length n) at modules [a,b) of a grid of N modules that starts at x0, spans len, seen in perspective q
function samp(p,n,x0,len,eq,N,a,b,out,off){const k=(b-a)*SPM,s=1/(SPM*N),t0=a/N+0.5*s;for(let i=0;i<k;i++){const t=t0+i*s,x=x0+len*t/(t+(1-t)*eq),xi=Math.floor(x),f=x-xi;out[off+i]=xi<0?p[0]:xi>=n-1?p[n-1]:p[xi]*(1-f)+p[xi+1]*f}}
const synC=new Map();
function endTpl(code,sig,gain){const key=(code+1)*10000+Math.round(sig*20)*100+Math.round((gain+1)*10);let t=synC.get(key);if(t)return t;
  const pad=6,b=new Array(pad).fill(0).concat(code<0?c128Stop:c128Bits[code],new Array(pad).fill(0)),len=code<0?13:11;t=synth(b,pad,pad+len,sig,gain,new Float32Array(len*SPM));if(synC.size>400)synC.clear();synC.set(key,t);return t}
const bufA=new Float32Array(13*SPM),bufB=new Float32Array(13*SPM),sA=new Float32Array(8);
// where the barcode could start and end on this line, and which way round it is; best guesses first
function c128Hyps(p,n,core,rev,hyp){
  let lo=1e9,hi=-1e9;for(let i=0;i<n;i++){if(p[i]<lo)lo=p[i];if(p[i]>hi)hi=p[i]}if(hi-lo<12)return;
  const mid=(lo+hi)/2,up=[],dn=[],half=[];
  for(let i=1;i<n;i++){if(p[i-1]<mid&&p[i]>=mid)up.push(i-1+(mid-p[i-1])/(p[i]-p[i-1]));else if(p[i-1]>=mid&&p[i]<mid)dn.push(i-1+(p[i-1]-mid)/(p[i-1]-p[i]))}
  if(up.length<10||dn.length<10)return;
  // white in front of each bar start, and behind each bar end
  const L=[],R=[];let j=0;for(let i=0;i<up.length;i++){while(j<dn.length&&dn[j]<up[i])j++;L.push([up[i],j?up[i]-dn[j-1]:up[i]+n*0.02])}
  j=0;for(let i=0;i<dn.length;i++){while(j<up.length&&up[j]<=dn[i])j++;R.push([dn[i],j<up.length?up[j]-dn[i]:n-dn[i]+n*0.02])}
  L.sort((a,b)=>b[1]-a[1]);R.sort((a,b)=>b[1]-a[1]);
  for(const [xa,gl] of L.slice(0,5))for(const [xb,gr] of R.slice(0,5)){
    const span=xb-xa;if(span<core*0.55||span>core*1.5||span<60)continue;
    for(const k of [6,8]){const N=11*k+13,m=span/N;if(m<0.85||m>12||gl<m*2.2||gr<m*2.2)continue;let xl=xa,len=span;
      // ink spread, from how dark the start and stop are (6 + 8 dark modules, 7 bars)
      samp(p,n,xl,len,1,N,0,11,bufA,0);samp(p,n,xl,len,1,N,N-13,N,bufB,0);
      let dk=0;for(let i=0;i<11*SPM;i++)dk+=bufA[i];for(let i=0;i<13*SPM;i++)dk+=bufB[i];
      let ge=Math.max(-0.4,Math.min(0.6,(dk/100/SPM-14)/7));ge=Math.round(ge*5)/5;xl=xa+ge/2*m;len=span-ge*m;
      let bs=0,bh=null;
      for(const q of QS){const eq=Math.exp(-q);samp(p,n,xl,len,eq,N,0,11,bufA,0);
        let s1=0;for(let z=0;z<SIGS.length;z++){const s=ncc(bufA,0,endTpl(105,SIGS[z],ge),0,10*SPM);sA[z]=s;if(s>s1)s1=s}
        if(s1<0.45)continue;
        samp(p,n,xl,len,eq,N,N-13,N,bufB,0);
        for(let z=0;z<SIGS.length;z++){const sig=SIGS[z],a=sA[z],b=ncc(bufB,0,endTpl(-1,sig,ge),0,13*SPM);
          if(a<0.86||b<0.87){if(a>0.45&&b>0.94||b>0.45&&a>0.94)half.push({xl,len,k,N,q,sig,gain:ge,s:a+b-0.3,rev,p});continue}
          if(a+b>bs){bs=a+b;if(bh)hyp.push(bh);bh={xl,len,k,N,q,sig,gain:ge,s:a+b,rev,p}}else hyp.push({xl,len,k,N,q,sig,gain:ge,s:a+b,rev,p})}}
      if(bh)hyp.push(bh)}}
  if(!hyp.length&&up.length<44){half.sort((a,b)=>b.s-a.s);for(const h of half.slice(0,2))hyp.push(h)}}
// read line p both ways round. Crisp bars only match when the grid sits within a fraction of a bar, so the search runs on
// a slightly smoothed copy, where close is good enough, and the last steps lock on to the real line
function smooth(p,n,sd){const r=Math.max(1,Math.ceil(sd*2.5)),k=[];let t=0;for(let i=-r;i<=r;i++){const v=Math.exp(-i*i/(2*sd*sd));k.push(v);t+=v}
  const o=new Float32Array(n);for(let i=0;i<n;i++){let s=0;for(let j=-r;j<=r;j++){const x=i+j;s+=p[x<0?0:x>=n?n-1:x]*k[j+r]}o[i]=s/t}return o}
function c128Fit(p,n,core,until,tries,keep){
  const sd=PRE*core/90,ps=sd>0.35?smooth(p,n,sd):p,hyp=[];c128Hyps(ps,n,core,0,hyp);c128Hyps(flip(ps),n,core,1,hyp);
  if(!hyp.length)return null;hyp.sort((a,b)=>b.s-a.s);
  let best=null,t=0,real=null;const used=new Map();
  for(const H of hyp){if(H.s<hyp[0].s-0.12)break;const key=H.rev+"|"+Math.round(H.xl)+"|"+Math.round(H.len)+"|"+H.k,c=used.get(key)||0;if(c>=2)continue;used.set(key,c+1);if(++t>tries||(until&&Date.now()>until))break;
    H.real=H.rev?(real||(real=flip(p))):p;H.pre=sd>0.35?sd/(H.len/H.N):0;
    const r=c128Seq(H,n);if(r)r.rev=H.rev;if(r&&(!best||r.score>best.score))best=r;if(best&&best.ok&&(!best.weak||best.short))break}
  // not readable as a whole: hand over the symbols that did come through clearly
  if(keep&&best&&!(best.ok&&!best.weak)&&best.all>0.55&&best.sig<0.9){const sure=best.seq.map((c,i)=>best.sc[i]>0.95&&best.mg[i]>0.08),n=sure.filter(Boolean).length;if(n>=3&&(!keep.part||n>keep.part.n))keep.part={k:best.k,seq:best.seq.slice(),sure,n}}
  return best&&best.ok?best:null}
// nudge the grid (ends, perspective, blur, ink) until the symbols just read fit the line best
function c128Tune(H,bits,n,st,rounds){
  const M=H.N*SPM,Y=new Float32Array(M),T=new Map(),tpl=h=>{const key=Math.round(h.sig*20)*100+Math.round((h.gain+1)*20);let t=T.get(key);if(!t){t=synth(bits,0,H.N,h.sig,h.gain,new Float32Array(M));T.set(key,t)}return t};
  const val=h=>{samp(H.p,n,h.xl,h.len,Math.exp(-h.q),H.N,0,H.N,Y,0);return ncc(Y,0,tpl(h),0,M)};
  let h=Object.assign({},H),v=val(h);
  for(let z=0;z<rounds;z++,st/=2){const m=h.len/H.N;
    for(const d of [{xl:-st*m,len:st*m},{xl:st*m,len:-st*m},{len:st*m},{len:-st*m},{xl:st*m},{xl:-st*m},{q:st*0.08},{q:-st*0.08},{sig:st*0.3},{sig:-st*0.3},{gain:st*0.3},{gain:-st*0.3}])
      for(let rep=0;rep<2;rep++){const g=Object.assign({},h);for(const k in d)g[k]+=d[k];g.sig=Math.max(0.12,Math.min(1.5,g.sig));g.gain=Math.max(-0.5,Math.min(0.7,g.gain));const x=val(g);if(x>v+1e-5){v=x;h=g}else break}}
  return Object.assign(h,{v})}
function c128Seq(H,n){
  let r=c128Dec(H,n);
  for(let it=0;it<2&&r.all>=0.66;it++){const h=c128Tune(H,r.bits,n,0.5,4);if(h.v-r.all<0.002&&it)break;H=h;const r2=c128Dec(H,n);if(r2.all<=r.all&&!r2.ok)break;const same=r2.seq.join()===r.seq.join();r=r2;if(same)break}
  if(r.all<0.66)return null;
  if(!H.pre)return r;
  // now the real line: take the smoothing back out of the blur
  let F=Object.assign({},H,{p:H.real,sig:Math.max(0.15,Math.sqrt(Math.max(0,H.sig*H.sig-H.pre*H.pre)))}),best=null;
  for(let it=0;it<2;it++){F=c128Tune(F,r.bits,n,0.25,4);const r2=c128Dec(F,n);if(!best||r2.score>best.score)best=r2;if(best.ok&&!best.weak)break;if(r2.seq.join()===r.seq.join())break;r=r2}
  return best}
// each symbol blurred once per blur and ink level, on a window that reaches M modules past both ends
const M128=2,L128=(11+2*M128)*SPM,tplC=new Map();
function tpls(sig,gain){const key=Math.round(sig*20)*100+Math.round((gain+1)*20);let t=tplC.get(key);if(t)return t;const n=106,T=new Float32Array(n*L128),pad=6,buf=new Float32Array(L128);
  for(let c=0;c<n;c++){const b=new Array(pad).fill(0).concat(c128Bits[c],new Array(pad).fill(0));synth(b,pad-M128,pad+11+M128,sig,gain,buf);T.set(buf,c*L128)}
  if(tplC.size>60)tplC.clear();tplC.set(key,T);return T}
function c128Dec(H,n){
  const {k,N}=H,sig=Math.round(H.sig*20)/20,gain=Math.round(H.gain*20)/20,Y=new Float32Array(N*SPM);samp(H.p,n,H.xl,H.len,Math.exp(-H.q),N,0,N,Y,0);
  const seq=new Array(k),bits=new Array(N).fill(0),put=(i,c)=>{const b=c128Bits[c]||c128Bits[0];for(let j=0;j<11;j++)bits[i*11+j]=b[j]};
  for(let j=0;j<13;j++)bits[N-13+j]=c128Stop[j];
  const T=tpls(sig,gain),nb=new Float32Array(L128),sc=new Array(k),mg=new Array(k),short=[],scr=new Float32Array(106);
  for(let pass=0;pass<3;pass++){let ch=false;
    for(let i=0;i<k;i++){let b1=-2,b2=-2,bc=-1;
      const m=pass?M128:0,A=Math.max(0,i*11-m),E=Math.min(N,i*11+11+m),o=(A-(i*11-M128))*SPM,nn=(E-A)*SPM,y0=A*SPM;
      // everything around this symbol, blurred once; the symbol itself is added per candidate
      for(let j=0;j<11;j++){bits[i*11+j]=0;if(!pass&&i+1<k)bits[(i+1)*11+j]=j<2?1:0}
      synth(bits,A,E,sig,gain,nb);
      let sy=0,yy=0;for(let z=0;z<nn;z++){const v=Y[y0+z];sy+=v;yy+=v*v}const vy=yy-sy*sy/nn;
      const c0=i?0:103,c1=i?103:106,list=pass&&i?short[i]:null,cn=list?list.length:c1-c0;
      for(let x=0;x<cn;x++){const c=list?list[x]:c0+x,q=c*L128+o;let st=0,tt=0,yt=0;for(let z=0;z<nn;z++){const t=T[q+z]+nb[z];st+=t;tt+=t*t;yt+=Y[y0+z]*t}
        const vt=tt-st*st/nn,s=vy<=1e-6||vt<=1e-6?0:(yt-sy*st/nn)/Math.sqrt(vy*vt);scr[x]=s;if(s>b1){b2=b1;b1=s;bc=c}else if(s>b2)b2=s}
      // the later passes only look again at symbols that came close
      if(!pass&&i){const l=[];for(let x=0;x<103;x++)if(scr[x]>b1-0.22)l.push(x);short[i]=l}
      put(i,bc);if(seq[i]!==bc){seq[i]=bc;ch=true}sc[i]=b1;mg[i]=b1-b2}
    if(!pass){let t=0;for(const x of sc)t+=x;if(t/k<0.72)break}
    if(pass&&!ch)break}
  const min=Math.min(...sc),mgn=Math.min(...mg),good=t=>!!t&&/^([1-9]\d{7}|1\d{8})$/.test(t),need=sig<=0.8?0.004:0.004+(sig-0.8)*0.04;
  const sumOf=()=>{let t=seq[0];for(let i=1;i<k-1;i++)t+=i*seq[i];return t%103};
  let ck=sumOf()===seq[k-1],text=ck?c128Text(seq):null,weak=false;
  const all=ncc(Y,0,synth(bits,0,N,sig,gain,new Float32Array(N*SPM)),0,N*SPM);
  // sure: a very good fit where every symbol clearly beats the runner-up. Just short of that counts as weak: it can back up
  // a sure read but never adds a cert by itself. So does an 8-digit read that starts with 1: it can be the first 8 digits
  // of a 9-digit cert whose end is covered
  let ok=good(text)&&all>0.95&&(min>0.88&&mgn>Math.max(0.04,need)||min>0.82&&mgn>0.12);
  const short8=ok&&text.length===8&&text[0]==="1";if(short8)weak=true;
  if(!ok&&good(text)&&all>0.93&&min>0.86&&mgn>Math.max(0.04,need))ok=weak=true;
  if(!ok&&sig<=0.9&&all>0.72){
    // spoiled: covered by glare, a scratch or a finger. Every other symbol has to be a sure one
    const bad=[],stop=ncc(Y,(N-13)*SPM,synth(bits,N-13,N,sig,gain,new Float32Array(13*SPM)),0,13*SPM);for(let i=0;i<k;i++)if(sc[i]<0.92||mg[i]<0.05)bad.push(i);
    if(stop<0.88)bad.push(-1);
    if(bad.length===1){const j=bad[0];
      if(good(text))ok=weak=j<=0||sc[j]>0.65&&mg[j]>0.04;
      else if(j>=0){
        // the check digit says what the spoiled symbol was; what can still be seen of it has to agree
        const rest=()=>{const keep=seq[j];seq[j]=0;const t=sumOf();seq[j]=keep;return t};let v=-1;
        if(j===0)v=105;else if(j===k-1)v=sumOf();else{const d=((seq[k-1]-rest())%103+103)%103;for(let x=0;x<103;x++)if(j*x%103===d){v=x;break}}
        const was=seq[j];if(v>=0){seq[j]=v;put(j,v)}
        if(v>=0&&sumOf()===seq[k-1]&&good(text=c128Text(seq))){
          const A=j*11*SPM,fit=ncc(Y,A,synth(bits,j*11,j*11+11,sig,gain,new Float32Array(11*SPM)),0,11*SPM);if(fit>0.6&&fit>sc[j]-0.12)ok=weak=true}
        if(!ok){seq[j]=was;put(j,was)}}}}
  return{ok,weak,short:short8,grid:{xl:H.xl,len:H.len,q:H.q,N},text,seq,bits,min,mgn,all,sc,mg,score:all+(ok?weak?0.3:1:0),sig,gain,q:H.q,k}}
// the strips of region g whose neighbouring rows look the same, as they do across bars but not across text. Striped art
// under a barcode does that too, so up to three strips come back, strongest first
function barRows(l,w,h,g){
  if(Math.abs(g.sk||0)<0.07)return barRows1(l,w,h,g);
  const f=Object.assign({},g,{sk:0}),a=barRows1(l,w,h,g),b=barRows1(l,w,h,f),val=x=>x[0].sc*(x[0].b-x[0].a);
  if(val(b)>val(a)*1.1){g.sk=0;return b}return a}
function barRows1(l,w,h,g){
  const c=Math.cos(g.th),s=Math.sin(g.th),cu=c-s*(g.sk||0),su=s+c*(g.sk||0),uW=g.u1-g.u0,st=Math.max(1,uW/420),n=Math.floor(uW/st),vs=Math.max(1.5,(g.v1-g.v0)/64),R=Math.floor((g.v1-g.v0)/vs);
  if(R<4||n<30)return[{a:g.v0,b:g.v1,sc:0}];const D=[],E=new Float32Array(R);
  for(let r=0;r<R;r++){const v=g.v0+(r+0.5)*vs,d=new Float32Array(n);let sx=g.cx+g.u0*cu-v*s,sy=g.cy+g.u0*su+v*c,last=0,e=0;
    for(let i=0;i<n;i++,sx+=cu*st,sy+=su*st){let X=sx<0?0:sx>w-1.001?w-1.001:sx,Y=sy<0?0:sy>h-1.001?h-1.001:sy;const x0=X|0,y0=Y|0,fx=X-x0,k=y0*w+x0;const z=l[k]*(1-fx)+l[k+1]*fx;if(i){d[i]=z-last;e+=d[i]*d[i]}last=z}
    D.push(d);E[r]=e}
  // three rows together, so camera noise does not hide that they match
  const P=[],Q=new Float32Array(R);for(let r=0;r<R;r++){const x=D[r?r-1:r],y=D[r],z=D[r<R-1?r+1:r],p=new Float32Array(n);let e=0;for(let i=0;i<n;i++){const v=x[i]+y[i]+z[i];p[i]=v;e+=v*v}P.push(p);Q[r]=e}
  const gap=Math.min(3,Math.max(2,Math.round(4/vs))),lk=new Float32Array(R);let mx=0;
  for(let r=0;r+gap<R;r++){const A=P[r],B=P[r+gap];let bst=0;for(let o=-1;o<=1;o++){let t=0;for(let i=1;i<n-1;i++)t+=A[i]*B[i+o];const q=t/Math.sqrt(Q[r]*Q[r+gap]+1);if(q>bst)bst=q}lk[r]=bst;if(bst>mx)mx=bst}
  const lim=mx<0.45?2:Math.min(0.8,mx*0.86),out=[];let i=0;
  while(i+gap<R){let j=i,e=0;while(j+gap<R&&lk[j]>lim){e+=E[j];j++}
    if(j-i>=2)out.push({a:g.v0+i*vs,b:g.v0+(j+gap)*vs,sc:e/(j-i+3)*Math.min(1,(j-i)/6)});i=Math.max(j,i)+1}
  if(!out.length)return[{a:g.v0,b:g.v1,sc:0}];
  out.sort((x,y)=>y.sc-x.sc);return out.filter(x=>x.sc>out[0].sc*0.12).slice(0,3)}
const flip=p=>{const o=new Float32Array(p.length);for(let i=0;i<p.length;i++)o[i]=p[p.length-1-i];return o};
// the rows of region g, straightened: every row is one cut across the bars
function barStack(l,w,h,g){
  const c=Math.cos(g.th),s=Math.sin(g.th),cu=c-s*(g.sk||0),su=s+c*(g.sk||0),uw=g.u1-g.u0,ex=uw*0.05,U0=g.u0-ex,uW=uw+2*ex,st=uW<520?0.5:1,n=Math.floor(uW/st);
  const B=g.band,tr=(B.b-B.a)*0.1,a=B.a+tr,b=B.b-tr;
  const R=Math.max(6,Math.min(21,Math.round((b-a)/1.3))),rows=new Float32Array(R*n);
  for(let r=0;r<R;r++){const v=a+(b-a)*(r+0.5)/R;let sx=g.cx+U0*cu-v*s,sy=g.cy+U0*su+v*c;const dx=cu*st,dy=su*st,o=r*n;
    for(let i=0;i<n;i++,sx+=dx,sy+=dy){let X=sx<0?0:sx>w-1.001?w-1.001:sx,Y=sy<0?0:sy>h-1.001?h-1.001:sy;const x0=X|0,y0=Y|0,fx=X-x0,fy=Y-y0,k=y0*w+x0;
      rows[o+i]=255-((l[k]*(1-fx)+l[k+1]*fx)*(1-fy)+(l[k+w]*(1-fx)+l[k+w+1]*fx)*fy)}}
  // leftover slant: the shift per row that makes the averaged line sharpest, judged on the left and the right half on
  // their own, because the bars fan out when the slab is tipped two ways
  const avg=sl=>{const p=new Float32Array(n);for(let r=0;r<R;r++){const d=sl*(r-(R-1)/2),di=Math.floor(d),f=d-di,o=r*n;for(let i=0;i<n;i++){let j=i+di;if(j<0)j=0;if(j>n-2)j=n-2;p[i]+=rows[o+j]*(1-f)+rows[o+j+1]*f}}return p};
  const rs=(b-a)/R/st*0.025,h2=n>>1,m0=Math.round(n*0.12),eL=[],eR=[],T=6;
  for(let t=-T;t<=T;t++){const p=avg(t*rs);let x=0,y=0;for(let i=m0;i<n-m0;i++){const d=p[i]-p[i-2];if(i<h2)x+=d*d;else y+=d*d}eL.push(x);eR.push(y)}
  const peak=e=>{let i=0;for(let j=1;j<e.length;j++)if(e[j]>e[i])i=j;if(!i||i===e.length-1)return i-T;const p=e[i-1],q=e[i],s=e[i+1],z=p-2*q+s;return i-T+(z<0?0.5*(p-s)/z:0)};
  let tL=peak(eL),tR=peak(eR);const tA=peak(eL.map((x,i)=>x+eR[i]));
  if(Math.abs(tL-tR)<0.5||Math.abs(tL-tR)>7){tL=tR=tA}
  const out=new Float32Array(R*n),s0=(tL+tR)/2*rs,s1=(tR-tL)*rs*2;
  for(let r=0;r<R;r++){const c0=r-(R-1)/2,o=r*n;for(let i=0;i<n;i++){let j=i+c0*(s0+s1*(i/n-0.5));if(j<0)j=0;if(j>n-1.001)j=n-1.001;const ji=j|0,f=j-ji;out[o+i]=rows[o+ji]*(1-f)+rows[o+ji+1]*f}}
  // how much the rows disagree (glare, scratches, text in the way), compared with the contrast
  let dis=0,con=0,last=0;for(let i=m0;i<n-m0;i+=3){let t=0;for(let r=0;r<R;r++)t+=out[r*n+i];t/=R;let d=0;for(let r=0;r<R;r++){const v=out[r*n+i]-t;d+=v*v}dis+=Math.sqrt(d/R);if(i>m0)con+=Math.abs(t-last);last=t}
  return{rows:out,R,n,st,rough:dis/(con+1)}}
// every row levelled on its own (between the black and white around each point), then averaged with the rows that still
// have contrast counting most: a reflection only washes out the rows and bars it actually covers
function evenLine(stk,core){
  const {rows,R,n,st}=stk,W=Math.max(4,Math.round(core/st/90*5.5)),lo=new Float32Array(n),hi=new Float32Array(n),row=new Float32Array(n),A=new Float32Array(n),B=new Float32Array(n);
  for(let r=0;r<R;r++){const o=r*n;for(let i=0;i<n;i++)row[i]=rows[o+i];runMM(row,n,W,lo,false);runMM(row,n,W,hi,true);
    for(let i=0;i<n;i++){const c=hi[i]-lo[i],w=c*c+1;A[i]+=w*(row[i]-lo[i])/Math.max(c,6);B[i]+=w}}
  const q=new Float32Array(n);for(let i=0;i<n;i++)q[i]=100*A[i]/B[i];return{p:q,n,st}}
const dq=new Int32Array(8192);
function runMM(a,n,W,out,max){let h=0,t=0;for(let i=0,j=0;i<n;i++){for(const e=Math.min(n-1,i+W);j<=e;j++){const v=a[j];while(t>h&&(max?a[dq[t-1]]<=v:a[dq[t-1]]>=v))t--;dq[t++]=j}if(dq[h]<i-W)h++;out[i]=a[dq[h]]}}
// one clean line across the bars. way: "all" rows averaged | 1-3 one third of the rows | "dark" the darkest rows at each
// point, so a reflection that covers different bars in different rows drops out
function barLine(stk,way,core){
  if(way==="even")return evenLine(stk,core);
  const {rows,R,n,st}=stk,bp=new Float32Array(n);
  if(way==="dark"||way==="darkest"){const keep=Math.max(2,Math.round(R*(way==="dark"?0.4:0.2))),col=new Float32Array(R);
    for(let i=0;i<n;i++){for(let r=0;r<R;r++){const v=rows[r*n+i];let j=r;while(j>0&&col[j-1]<v){col[j]=col[j-1];j--}col[j]=v}let t=0;for(let r=0;r<keep;r++)t+=col[r];bp[i]=t/keep}}
  else{const a=way>0?Math.floor(R*(way-1)/3):0,b=way>0?Math.ceil(R*way/3):R;for(let r=a;r<b;r++){const o=r*n;for(let i=0;i<n;i++)bp[i]+=rows[o+i]}for(let i=0;i<n;i++)bp[i]/=b-a}
  // local black and white level
  const W=Math.max(8,Math.round(n*0.07)),q=new Float32Array(n),lo=new Float32Array(n),hi=new Float32Array(n);let gl=1e9,gh=-1e9;for(let i=0;i<n;i++){if(bp[i]<gl)gl=bp[i];if(bp[i]>gh)gh=bp[i]}
  if(gh-gl<6)return null;
  runMM(bp,n,W,lo,false);runMM(bp,n,W,hi,true);
  const fl=Math.max(5,(gh-gl)*0.28);
  const box=(arr,out)=>{let t=0,m=0;for(let j=0;j<Math.min(n,W);j++){t+=arr[j];m++}for(let i=0;i<n;i++){out[i]=t/m;if(i+W<n){t+=arr[i+W];m++}if(i-W>=0){t-=arr[i-W];m--}}};
  const L2=new Float32Array(n),H2=new Float32Array(n);box(lo,L2);box(hi,H2);
  for(let i=0;i<n;i++){const r=Math.max(H2[i]-L2[i],fl);q[i]=Math.max(0,Math.min(1.15,(bp[i]-L2[i])/r))*100}
  return{p:q,n,st}}
// is there plain label paper right after the last bar (and not glare, a shadow or a finger that may hide more bars)?
// It has to be flat, and as bright as the paper between the bars or as the plain strip in front of the first bar
function cleanEnd(stk,r){
  const {rows,R,n}=stk,g=r.grid,at=m=>{const t=m/g.N,x=g.xl+g.len*t/(t+(1-t)*Math.exp(-g.q));return r.rev?n-1-x:x};
  const val=m=>{const x=at(m),i=Math.floor(x),f=x-i;if(i<0||i>=n-1)return null;let s=0;for(let k=0;k<R;k++){const o=k*n+i;s+=rows[o]*(1-f)+rows[o+1]*f}return s/R};
  const inside=[];for(let m=g.N-34;m<g.N;m+=0.5){const v=val(m);if(v!=null)inside.push(v)}
  inside.sort((a,b)=>a-b);const paper=inside[(inside.length*0.15)|0],ink=inside[(inside.length*0.9)|0],c=ink-paper;
  // level of a plain strip, or null when it isn't plain: judged over a module and a half, so camera noise doesn't count
  const plain=(m0,m1)=>{const v=[];for(let m=m0;m<=m1;m+=0.25){const x=val(m);if(x==null)return null;v.push(x)}const M=v.reduce((a,b)=>a+b,0)/v.length;
    for(let i=0;i+6<=v.length;i++){let t=0;for(let k=0;k<6;k++)t+=v[i+k];if(Math.abs(t/6-M)>c*0.17)return null}return M};
  const e=plain(g.N+1.5,g.N+9);if(paper<=5||e===null||e<=5)return false;
  if(Math.abs(e-paper)<c*0.19)return true;
  const f=plain(-9,-1.5);return f!==null&&e<paper&&Math.abs(e-f)<c*0.15}
let WAYS=G.__ways||null;
// dark/light run widths of a clean line, for the Interleaved 2 of 5 reader
function lineRuns(p,n){const r=[];let on=p[0]>50,last=0;for(let i=1;i<n;i++){const d=p[i]>50;if(d!==on){const x=i-1+(50-p[i-1])/(p[i]-p[i-1]);r.push(x-last);last=x;on=d}}r.push(n-last);return[r,p[0]>50]}
// old labels have no checksum: the whole barcode and at least two of its three strips must give the same digits
function readItfLine(stk,first){
  const digits=b=>{const [r,s0]=lineRuns(b.p,b.n),seen=new Set();for(const d of itfRow(r,s0))seen.add(d);for(const d of itfRow(r.slice().reverse(),r.length%2?s0:!s0))seen.add(d);return seen};
  const s0=digits(first);if(s0.size!==1)return null;const whole=[...s0][0];let votes=0;
  for(const pt of [1,2,3]){const b=barLine(stk,pt);if(b&&digits(b).has(whole))votes++}
  if(votes<2)return null;
  let t=whole;if(t.length===10&&t[0]==="0")t=t.slice(1);return/^([1-9]\d{7}|1\d{8})$/.test(t)?t:null}
// everything that can be read from one straightened strip. weak = right check digit but part of the barcode was spoiled
function readStrip(stk,core0,full,until,keep){
  const first=barLine(stk,"all");if(!first)return null;const core=core0/first.st;let weak=null;
  const t=readItfLine(stk,first);if(t)return{cert:t,format:"ITF",how:"own-itf"};
  for(const way of WAYS||(full?["all","even","dark","darkest",1,2,3]:stk.rough>ROUGH?["all","even","darkest","dark"]:["all","even"])){if(until&&Date.now()>until)break;
    const b=way==="all"?first:barLine(stk,way,core0);if(!b)continue;
    const r=c128Fit(b.p,b.n,core,until,full?6:5,keep);
    if(r&&r.short&&cleanEnd(stk,r))r.weak=false;
    if(r&&!r.weak)return{cert:r.text,format:"Code128",how:"own",way,q:[r.min,r.all,r.mgn]};
    if(r&&!full&&!weak)weak={cert:r.text,format:"Code128",how:"own-weak",weak:true,way,q:[r.min,r.all,r.mgn]}}
  return weak}
// A reflection slides over the barcode as the slab moves, so different frames show different symbols. Symbols seen clearly
// within the last second are put together. It only answers when every symbol was clear in two frames,
// nothing disagreed, and the check digit is right; anything that disagrees starts it over
function pieces(st,part){
  const now=Date.now();let P=st.P;
  if(!P||P.k!==part.k||now-P.t>900||part.seq.some((c,i)=>part.sure[i]&&P.c[i]>=0&&P.c[i]!==c))P=st.P={k:part.k,c:new Array(part.k).fill(-1),n:new Array(part.k).fill(0)};
  P.t=now;part.seq.forEach((c,i)=>{if(part.sure[i]){P.c[i]=c;P.n[i]++}});
  if(P.n.some((x,i)=>i&&x<2)||P.c[0]>=0&&P.c[0]!==105)return null;P.c[0]=105;
  let s=P.c[0];for(let i=1;i<P.k-1;i++)s+=i*P.c[i];if(s%103!==P.c[P.k-1])return null;
  const t=c128Text(P.c);return t&&/^([1-9]\d{7}|1\d{8})$/.test(t)?t:null}
// Every barcode-looking patch, read with the blur-tolerant readers above. Three search sizes: coarse cells hold a big or
// blurry barcode together, fine ones split a small barcode from the text around it, and the full-size picture is for a
// label that is very small in the frame (on live video only every other frame, it is the slow one).
function ownRead(l,w,h,level,state){
  const full=level==="full",until=Date.now()+(full?900:45),st=state||{},near=g=>Math.hypot(g.cx-w/2,g.cy-h/2);
  const s=half(l,w,h),m1=edgeCells(s.l,s.w,s.h,4),plan=[0,1];if(st.cell===1)plan.reverse();
  if(full||st.cell===2||(st.odd=!st.odd))plan.splice(st.cell===2?0:2,0,2);
  let weak=null;const keep=full?null:{part:null},end=()=>{if(keep&&keep.part){const t=pieces(st,keep.part);if(t)return Object.assign({cert:t,format:"Code128",how:"own-pieces"},t.length===8&&t[0]==="1"?{weak:true}:{})}return weak};
  for(const z of plan){if(Date.now()>until)return end();
    const m=z===2?edgeCells(l,w,h,6):z===1?m1:coarser(m1);let gs=patches(m,full?7:5,l,w,h,z===2?1:2);if(!gs.length)continue;
    const top=gs[0].sc;gs=gs.filter(g=>g.sc>top*0.06).sort((a,b)=>near(a)-near(b));
    for(const g of gs)for(const band of barRows(l,w,h,g)){if(Date.now()>until)return end();
      g.band=band;const r=readStrip(barStack(l,w,h,g),g.core,full,until,keep);if(!r)continue;
      r.at=[Math.round(g.cx),Math.round(g.cy)];r.deg=Math.round(g.th*180/Math.PI);
      if(!r.weak){st.cell=z;return r}if(!weak)weak=r}}
  return end()}
const ROUGH=0.25;
// share of the frame that is blown-out white (glare), for the on-screen hint
function glareOf(l){let n=0;for(let i=0;i<l.length;i+=3)if(l[i]>=250)n++;return n/(l.length/3)}
// live video. Frames with nothing to read have to be cheap, or the next slab waits behind them
async function readLive(l,w,h,st){
  const r=ownRead(l,w,h,"fast",st);if(r&&!r.weak){st.miss=0;return r}
  const glare=glareOf(l);if(r){r.glare=glare;return r}
  st.miss=(st.miss|0)+1;
  if(G.ScanCore.engine&&st.miss%4===2){
    // mostly at half size (plenty for a QR code), sometimes in full for fine print. Only a QR code checks itself well
    // enough to count as a sure read
    const s=st.miss%12===6?{l,w,h}:half(l,w,h),z=await zread(grayID(s.l,s.w,s.h));
    if(z)return Object.assign(z,{how:"raw",glare,weak:z.format!=="QRCode"})}
  return{cert:null,glare}}
// a still photo: every step, ours first
async function readPhoto(id,l){
  const w=id.width,h=id.height,t0=Date.now();
  let r=ownRead(l,w,h,"full",null);if(r)return r;
  r=await zread(id);if(r)return Object.assign(r,{how:"raw"});
  const glare=glareOf(l),fl=flatten(l,w,h,Math.max(6,Math.round(w/70)),0.15);
  r=await zread(grayID(fl,w,h));if(r)return Object.assign(r,{how:"flat",glare});
  // tilted slab: read each barcode-looking patch turned upright.
  // Two search sizes: fine cells find short PSA barcodes, coarse cells find big or blurry ones.
  // Ways to read a patch: as is | glare-flattened | flattened, smoothed along the bars and sharpened across them.
  const fine=Math.max(7,Math.round(Math.max(w,h)/125)),coarse=Math.max(10,Math.round(Math.max(w,h)/90));
  const TV={l:g=>upright(l,w,h,g,OPT.tiltUp),f:g=>upright(fl,w,h,g,OPT.tiltUp),
    s:g=>{const p=upright(fl,w,h,g,1),s=barSmooth(p.l,p.w,p.h,0,Math.min(8,Math.max(3,Math.round(p.h/8))),0.1,0.5,OPT.ys),u=hSharpUp(s.l,p.w,s.h,1.2,1.0,2);return{l:u.l,w:u.w,h:s.h}}};
  // both sizes, every way
  const PLAN=[[fine,"fls"],[coarse,"fls"]];
  const tried=[];
  for(const [cell,ways] of PLAN){
    const regs=tiltRegions(l,w,h,cell,3).filter(x=>offAxis(x.th)>0.04);
    for(const g of regs){
      // the same barcode found at both sizes: read it once
      if(tried.some(t=>Math.abs(t.cx-g.cx)<cell*2&&Math.abs(t.cy-g.cy)<cell*2&&angGap(t.th,g.th)<0.07))continue;tried.push(g);
      for(const v of ways){const p=TV[v](g);r=await zread(grayID(p.l,p.w,p.h),{tryRotate:OPT.tiltRot});
        if(r)return Object.assign(r,{how:"tilt",glare,deg:Math.round(g.th*180/Math.PI)})}}}
  const reg=barRegion(l,w,h,12),R=Math.max(4,Math.round(w/110));
  if(!reg||reg.x1-reg.x0<60||reg.y1-reg.y0<12)return{cert:null,glare,ms:Date.now()-t0};
  const th=reg.th,bb=OPT.band?cropL(fl,w,reg):{l:fl,w,h},bw=bb.w,bh=bb.h;
  const vars=[[0.1,0.5,false],[0.1,0.5,true],[0.25,0.75,false],[0.25,0.75,true]];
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
      let digs="",ok=true,maxWide=sp[0];
      for(let p=0;p<k&&ok;p++){const g=runs.slice(i+4+10*p,i+14+10*p);
        for(const off of [0,1]){const w=[g[off],g[off+2],g[off+4],g[off+6],g[off+8]],srt=w.slice().sort((a,b)=>b-a);
          if(srt[1]<srt[2]*1.5){ok=false;break}const cut=(srt[1]+srt[2])/2;const pat=w.map(x=>x>cut?"1":"0").join(""),d=ITF_D.indexOf(pat);if(d<0){ok=false;break}digs+=d;if(srt[0]>maxWide)maxWide=srt[0]}}
      if(ok&&Math.min(i?q:n*10,qr)>maxWide*1.1&&Math.max(i?q:n*10,qr)>maxWide*1.3)out.push(digs)}}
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
// frame: ImageData, or {l,width,height} when only the brightness was taken from the camera
async function readFrame(id,level,state){
  const l=id.l||lumOf(id),w=id.width,h=id.height,full=level==="full";
  let r=full?await readPhoto(id.l?grayID(l,w,h):id,l):await readLive(l,w,h,state||{});
  if(full&&(!r||!r.cert)){const x=itfRead(l,w,h);if(x)r=Object.assign(r||{},x)}
  // PSA certs never start with 0, so a read that does is a misread
  if(r&&r.cert&&r.cert[0]==="0")return Object.assign(r,{cert:null,why:"leading0"});
  // PSA certs run up to the 100-million range: a 9-digit read starting 2-9 or a 10-digit barcode read is a misread
  if(r&&r.cert&&r.format!=="QRCode"&&(r.cert.length>9||(r.cert.length===9&&r.cert[0]!=="1")))return Object.assign(r,{cert:null,why:"range"});
  return r;
}
// a drawn label to practise on: the first real frames are read at full speed instead of while the browser is still
// getting the code up to speed
function practice(i){
  const w=900,h=560,l=new Uint8ClampedArray(w*h).fill(150),d=String(10000000+i*7654321%80000000),sq=[105];for(let k=0;k<8;k+=2)sq.push(+d.slice(k,k+2));
  let t=105;for(let k=1;k<sq.length;k++)t+=k*sq[k];sq.push(t%103);const bits=[].concat(...sq.map(v=>c128Bits[v]),c128Stop),m=2+i%4*0.6,a=(i%5-2)*0.3,c=Math.cos(a),s=Math.sin(a);
  for(let y=0;y<h;y++)for(let x=0;x<w;x++){const u=((x-450)*c+(y-280)*s)/m+39.5,v=(y-280)*c-(x-450)*s;if(Math.abs(v)<70&&u>-14&&u<93){const b=u>=0&&u<79&&Math.abs(v)<18&&!(i%3===2&&u>30&&u<50)?bits[u|0]:0;l[y*w+x]=(b?50:225)+((x*7+y*13)%9)}}
  return{l,width:w,height:h}}
G.ScanCore={OPT,engine:false,readFrame,practice,itfRead,ownRead,lumOf,flatten,glareOf,certOf,half,_t:{tiltRegions,upright,offAxis,barSmooth,hSharpUp}};
})(typeof self!=="undefined"?self:window);
