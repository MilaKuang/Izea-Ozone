// Izea + Ozone shared look: draws the " | " separators in on-screen text as a thin rule,
// so they never read as a capital I. The pipe stays in the text for copy and paste.
(function(){
  "use strict";
  const SKIP=/^(SCRIPT|STYLE|TEXTAREA|OPTION|SELECT|INPUT|TITLE|svg)$/i,RE=/ \| /;
  function fix(root){
    if(!root||root.nodeType!==1&&root.nodeType!==11)return;
    const w=document.createTreeWalker(root,NodeFilter.SHOW_TEXT,{acceptNode(n){
      if(!RE.test(n.nodeValue))return NodeFilter.FILTER_SKIP;
      for(let p=n.parentNode;p&&p!==document.body;p=p.parentNode){if(SKIP.test(p.nodeName)||(p.classList&&p.classList.contains("sep")))return NodeFilter.FILTER_REJECT}
      return NodeFilter.FILTER_ACCEPT}});
    const hits=[];while(w.nextNode())hits.push(w.currentNode);
    for(const n of hits){
      const parts=n.nodeValue.split(" | "),f=document.createDocumentFragment();
      parts.forEach((t,i)=>{if(i){const s=document.createElement("span");s.className="sep";s.textContent=" | ";f.appendChild(s)}if(t)f.appendChild(document.createTextNode(t))});
      n.parentNode.replaceChild(f,n);
    }
  }
  function start(){
    fix(document.body);
    new MutationObserver(list=>{for(const m of list){if(m.type==="characterData"){if(RE.test(m.target.nodeValue))fix(m.target.parentNode)}else m.addedNodes.forEach(n=>{if(n.nodeType===3){if(RE.test(n.nodeValue))fix(n.parentNode)}else fix(n)})}})
      .observe(document.body,{childList:true,subtree:true,characterData:true});
  }
  if(document.body)start();else document.addEventListener("DOMContentLoaded",start);
})();
