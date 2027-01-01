// Accessibility layer for the Repack Ledger and the consigner portal (WCAG 2.1 AA).
// Both apps draw their screens as HTML text, so this watches what gets drawn and makes sure every screen, also ones added later:
//   - can be used with a keyboard or a switch (cards, lots and photos act as buttons)
//   - has a spoken name on every box, button group and pop-up
//   - says which tab, filter or toggle is on
//   - keeps focus inside an open pop-up, closes it with Escape, and puts focus back where it was
//   - reads out the short messages at the bottom of the screen (A11Y.say)
// It changes nothing about how the app looks.
(function(){
  "use strict";
  const $$=(s,r)=>[...(r||document).querySelectorAll(s)];
  const POP=".overlay,.gallery,.lightbox,.scan",NATIVE="button,a[href],input,select,textarea,summary,label",TYPED="input:not([type=hidden]):not([type=file]):not([type=checkbox]):not([type=radio]),select,textarea";
  const TAP="[data-act],[data-item],[data-retry],[role=button]",TOGGLES=".seg,.subt,.chips,.zoomb,.fs-zoom";
  const APP=/\/partner\//.test(location.pathname)?"Consigner Portal":"Repack Ledger";
  let n=0;const idOf=e=>e.id||(e.id="ay-"+(++n));
  const set=(e,k,v)=>{if(v==null){if(e.hasAttribute(k))e.removeAttribute(k)}else if(e.getAttribute(k)!==String(v))e.setAttribute(k,v)};
  const txt=e=>(e.textContent||"").replace(/\s+/g," ").trim();
  const editable=e=>!!(e&&e.matches&&e.matches(TYPED));

  // ---------- spoken messages ----------
  const live=document.createElement("div");live.id="ay-live";live.className="ay-sr";live.setAttribute("role","status");live.setAttribute("aria-live","polite");
  let sayT=0;
  function say(t){t=String(t||"").trim();if(!t)return;live.textContent="";clearTimeout(sayT);sayT=setTimeout(()=>{live.textContent=t},60)}

  // ---------- names for boxes and groups ----------
  const named=c=>!!(c.getAttribute("aria-label")||c.getAttribute("aria-labelledby")||(c.labels&&c.labels.length));
  function label(lb){
    if(lb.control||lb.dataset.ay||!txt(lb))return;
    for(let s=lb.nextElementSibling;s&&!s.matches("label,h2,h3");s=s.nextElementSibling){
      const c=(s.matches(TYPED)?[s]:$$(TYPED,s)).filter(x=>!x.classList.contains("hidesel"))[0],g=s.matches(".seg,.chips,.ptbox,.thumbs")?s:s.querySelector(".seg,.chips");
      if(g&&(!c||g.compareDocumentPosition(c)&4)){lb.dataset.ay=1;set(g,"role","group");set(g,"aria-labelledby",idOf(lb));return}
      if(c){if(!named(c)){lb.dataset.ay=1;lb.htmlFor=idOf(c)}return}
    }
  }
  function box(c){
    if(named(c))return;
    const p=String(c.getAttribute("placeholder")||c.title||"").split("\n")[0].trim();
    if(p)set(c,"aria-label",p);
  }

  // ---------- cards, lots and photos as buttons ----------
  function tap(e){
    if(e.matches(NATIVE)||e.closest("[data-ay-in]"))return;
    const pick=e.matches('[data-act="toggle-sel"],[data-act="lot-sel"]')||e.matches(".arow[data-item]")&&document.body.classList.contains("selmode");
    // something else to tap inside it: the text part becomes the button, so the two never overlap
    if(e.matches(".arow"))$$(".athumb,.cpy",e).forEach(x=>{x.inert=pick});
    const inner=$$(NATIVE+",[data-act],[role=button]:not([data-ay-in])",e).some(x=>!x.matches(".selc,.lotsel"))?e.querySelector(".main,.nm,.desc"):null,b=inner||e;
    $$("[data-ay-in]",e).forEach(x=>{if(x!==b){x.removeAttribute("data-ay-in");x.removeAttribute("role");x.removeAttribute("tabindex")}});
    if(inner){
      set(inner,"data-ay-in","");["aria-label","aria-expanded"].forEach(k=>{if(e.hasAttribute(k)){set(inner,k,e.getAttribute(k));e.removeAttribute(k)}});
      set(e,"role",null);set(e,"tabindex",null);
    }
    set(b,"role",pick?"checkbox":"button");set(b,"tabindex",b.getAttribute("tabindex")||"0");
    if(pick){
      const lot=e.closest(".lot"),some=e.querySelector(".lotsel.some"),on=e.matches(".loth")?!!(lot&&lot.classList.contains("picked")):e.classList.contains("picked");
      set(b,"aria-checked",some?"mixed":on);
    }else set(b,"aria-checked",null);
    if(!b.getAttribute("aria-label")&&!txt(b))set(b,"aria-label","Open");
  }

  // ---------- which one is on ----------
  function toggles(g){
    const bs=$$("button",g);
    if(!g.dataset.ayT&&!bs.some(b=>b.classList.contains("on")))return;
    g.dataset.ayT=1;bs.forEach(b=>{if(b.getAttribute("role")!=="tab")set(b,"aria-pressed",b.classList.contains("on"))});
  }
  function state(e){
    const g=e.closest(TOGGLES);if(g)toggles(g);
    if(e.matches("nav button,header .iconb"))set(e,"aria-current",e.classList.contains("on")?"page":null);
    else if(e.matches(".wkrow"))set(e,"aria-current",e.classList.contains("on")?"true":null);
  }

  // ---------- page structure ----------
  function page(){
    const app=document.getElementById("app");if(!app)return;
    $$(".welcome,.areas",app).forEach(e=>{if(!app.querySelector("main"))set(e,"role","main")});
    const nav=app.querySelector("nav");if(nav)set(nav,"aria-label","Main");
    [[".selbar,#selbar","Selected slabs"],[".nudge","New week"],["#dropbar","Drop off total"],[".viewbar","Read-only view"]].forEach(([q,l])=>$$(q).forEach(b=>{set(b,"role","region");set(b,"aria-label",l)}));
    $$(".banner",app).forEach(b=>set(b,"role","status"));
    const log=document.getElementById("chatlist");if(log){set(log,"role","log");set(log,"aria-label","Messages");set(log,"tabindex","0")}
    // headings step down one level at a time
    let at=0;$$("h1,h2,h3,h4",app).forEach(h=>{const lv=+h.tagName[1],use=Math.min(lv,at+1);set(h,"aria-level",use===lv?null:use);at=use});
    const h1=app.querySelector("h1"),on=app.querySelector("nav button.on"),name=on?txt(on).replace(/\s*\d+\+?$/,""):h1?txt(h1):"";
    const title=name&&name!==APP&&name!=="Repack"?name+" | "+APP:APP;if(document.title!==title)document.title=title;
  }

  // ---------- pop-ups ----------
  const z=e=>parseInt(getComputedStyle(e).zIndex,10)||0;
  const pops=()=>[...document.body.children].filter(e=>e.matches(POP));
  const topPop=()=>pops().reduce((a,b)=>!a||z(b)>=z(a)?b:a,null);
  const sheetOf=p=>p.querySelector(".sheet")||p;
  let open=null,opener=null;
  function name(p){
    const s=sheetOf(p);set(s,"role","dialog");set(s,"aria-modal","true");if(!s.hasAttribute("tabindex"))s.tabIndex=-1;
    if(s.getAttribute("aria-label")&&!s.dataset.ayN)return;
    const h=s.querySelector("h1,h2")||s.querySelector(".top b");
    if(h){s.dataset.ayN=1;set(s,"aria-labelledby",idOf(h));set(s,"aria-label",null)}
    else{s.dataset.ayN=1;set(s,"aria-labelledby",null);set(s,"aria-label",p.matches(".gallery,.lightbox")?"Photos":"Details")}
  }
  // what is behind an open pop-up can't be reached until it closes
  function behind(top){
    for(const e of document.body.children){
      if(e===live||e.id==="toast"||e.matches(".toast,script,style,link"))continue;
      const off=!!top&&e!==top;
      if(off&&!e.inert){e.inert=true;e.dataset.ayOff=1}else if(!off&&e.dataset.ayOff){e.inert=false;delete e.dataset.ayOff}
    }
  }
  function popups(){
    const ps=pops(),top=topPop();ps.forEach(name);behind(top);
    if(top===open)return;
    if(top&&!open)opener=hit;
    const was=open;open=top;
    if(top){if(!top.contains(document.activeElement))quiet(sheetOf(top));return}
    if(was){const o=opener;opener=null;if(!free())return;const e=o&&(o.el.isConnected?o.el:find(o.key,document));if(e&&!editable(e))quiet(e);else if(keys)quiet(fallback())}
  }

  // ---------- focus ----------
  // keys: the last thing used was the keyboard. hit: the last thing tapped or focused, to come back to
  let keys=false,hit=null,last=null;
  const free=()=>!document.activeElement||document.activeElement===document.body;
  const ATT=["data-act","data-id","data-item","data-tab","data-kind","data-k","data-f","data-v","data-p","data-d","data-s","data-wf","data-go","data-photo","data-nv","data-cat","data-pt","name"];
  function keyOf(e){
    const t=e.hasAttribute("data-ay-in")?e.closest(TAP+":not([data-ay-in])"):e;if(!t)return null;
    let q=t.id&&!/^ay-/.test(t.id)?"#"+CSS.escape(t.id):"";
    if(!q){q=ATT.filter(a=>t.hasAttribute(a)).map(a=>"["+a+'="'+CSS.escape(t.getAttribute(a))+'"]').join("");if(!q)return null;q=t.tagName.toLowerCase()+q}
    return{q,i:$$(q).indexOf(t),in:t!==e};
  }
  function find(k,root){
    if(!k)return null;let l=[];try{l=$$(k.q,root)}catch(e){}
    const t=l[k.i]||l[0];return t&&(k.in&&t.querySelector("[data-ay-in]")||t)||null;
  }
  const fallback=()=>{const h=document.querySelector("#app h1");if(h&&!h.hasAttribute("tabindex"))h.tabIndex=-1;return h};
  // focus without moving the page, and without a ring when the person is tapping rather than using keys
  function quiet(e){
    if(!e)return;if(!keys){e.setAttribute("data-ay-quiet","");e.addEventListener("blur",()=>e.removeAttribute("data-ay-quiet"),{once:true})}
    try{e.focus({preventScroll:true})}catch(x){}
  }
  // a redraw replaced the focused button: focus the new copy of it
  function keep(){
    if(!last||last.el.isConnected||!free())return;
    const l=last;last=null;if(editable(l.el)&&!keys)return;
    const e=find(l.key,open||document);
    if(e)quiet(e);else if(open)quiet(sheetOf(open));else if(keys)quiet(fallback());
  }
  document.addEventListener("focusin",e=>{const t=e.target;if(!t||t===document.body||!t.matches)return;last={el:t,key:keyOf(t)};if(!open&&!t.matches("h1"))hit=last});
  document.addEventListener("focusout",e=>{const t=e.target;Promise.resolve().then(()=>{if(t.isConnected&&free()&&last&&last.el===t)last=null})});
  document.addEventListener("pointerdown",()=>{keys=false},true);
  document.addEventListener("click",e=>{if(open||!e.target.closest)return;const t=e.target.closest(NATIVE+",[data-ay-in],"+TAP);if(t){const b=t.matches(NATIVE)?t:t.querySelector("[data-ay-in]")||t;hit={el:b,key:keyOf(b)}}},true);

  // ---------- keyboard ----------
  function closeTop(){
    const p=topPop();if(!p)return false;
    const b=p.querySelector('#lbx,.gx,#scx,.fs-top [data-act="close-modal"],[data-act="close-modal"],[data-close]');
    if(b&&!b.disabled){b.click();return true}
    if(p.matches(".overlay")){p.dispatchEvent(new MouseEvent("mousedown",{bubbles:true}));if(p.isConnected)p.dispatchEvent(new MouseEvent("click",{bubbles:true}))}
    return true;
  }
  document.addEventListener("keydown",e=>{
    const t=e.target,typing=editable(t);
    if(e.key==="Tab"||!typing&&/^(Enter| |Arrow|Escape)/.test(e.key))keys=true;
    if(e.defaultPrevented||e.isComposing||e.ctrlKey||e.metaKey||e.altKey)return;
    if(e.key==="Escape"){if(t.type==="search"&&t.value)return;if(closeTop())e.preventDefault();return}
    if((e.key==="Enter"||e.key===" ")&&t.matches("[role=button],[role=checkbox]")&&!t.matches(NATIVE)){e.preventDefault();if(!e.repeat)t.click();return}
    if(/^Arrow(Left|Right)$/.test(e.key)&&t.getAttribute("role")==="tab"){
      const l=$$("[role=tab]",t.closest("[role=tablist]")||document),to=l[(l.indexOf(t)+(e.key==="ArrowRight"?1:l.length-1))%l.length];if(to){e.preventDefault();to.focus();to.click()}return}
    // Tab goes round inside the open pop-up
    if(e.key==="Tab"&&open){
      const l=$$("a[href],button:not(:disabled),input:not(:disabled):not([type=hidden]),select:not(:disabled),textarea:not(:disabled),summary,[tabindex='0']",open).filter(x=>x.getClientRects().length);
      if(!l.length){e.preventDefault();return}
      const a=document.activeElement,out=!open.contains(a)||a===sheetOf(open);
      if(e.shiftKey&&(out||a===l[0])){e.preventDefault();l[l.length-1].focus()}else if(!e.shiftKey&&(a===l[l.length-1]||!open.contains(a))){e.preventDefault();l[0].focus()}
    }
  });

  // ---------- search: say how many are left ----------
  let sT=0;
  document.addEventListener("input",e=>{
    const t=e.target;if(!t.matches||!t.matches("input[type=search]"))return;clearTimeout(sT);
    sT=setTimeout(()=>{const r=t.closest(".sheet")||document.getElementById("app"),c=$$(".row,.slab,.arow,.frow,.wkrow,.dslab,.dcon,.person",r).filter(x=>x.getClientRects().length).length;say(c?c+(c===1?" result":" results"):"No results")},900);
  });

  // ---------- watch what is drawn ----------
  const all=(r,s)=>(r.matches&&r.matches(s)?[r]:[]).concat($$(s,r));
  function dress(r){
    all(r,"label").forEach(label);all(r,TYPED).forEach(box);
    all(r,TAP).forEach(tap);all(r,TOGGLES).forEach(toggles);all(r,"nav button,header .iconb,.wkrow").forEach(state);
    all(r,".toast").forEach(t=>say(txt(t)));
  }
  function seen(list){
    const roots=new Set(),cls=new Set(),sel=list.some(m=>m.type==="attributes"&&m.target===document.body);
    for(const m of list){
      if(m.type==="attributes"){if(m.target!==document.body)cls.add(m.target);continue}
      if(m.target===live||m.target.closest&&m.target.closest("video"))continue;
      m.addedNodes.forEach(x=>{if(x.nodeType===1&&x.isConnected)roots.add(x)});
      // a card that got something to tap inside it, or lost it
      const up=m.target.closest&&m.target.closest(TAP);if(up&&up.isConnected)cls.add(up);
    }
    roots.forEach(dress);
    cls.forEach(e=>{if(!e.isConnected)return;state(e);const t=e.matches(TAP)?e:e.matches(".lot")?e.querySelector(".loth"):null;if(t&&!t.hasAttribute("data-ay-in"))tap(t)});
    if(sel)$$(".arow[data-item]").forEach(tap);
    page();popups();keep();
  }
  function start(){
    document.body.appendChild(live);dress(document.body);page();popups();
    new MutationObserver(seen).observe(document.body,{childList:true,subtree:true,attributes:true,attributeFilter:["class"]});
  }
  window.A11Y={say};
  if(document.body)start();else document.addEventListener("DOMContentLoaded",start);
})();
