import Foundation

/// What runs inside a page an agent uses. The page is written out the way a person reads it: only what can be seen, in order,
/// with a number on everything that can be used. Numbers stay the same while the page lives, so what changed can be told apart.
enum AgentPage {
  /// Evaluated in Yeti's own world, in every frame. Leaves `yeti` behind for the calls below.
  static let kit = #"""
  if(!globalThis.yeti){globalThis.yeti=(()=>{
    let last=0;const ids=new WeakMap,els=new Map,W=/\s+/g,cut=(s,n)=>s.length>n?s.slice(0,n-1)+'…':s,clean=s=>(s||'').replace(W,' ').trim();
    const id=e=>{let n=ids.get(e);if(!n){ids.set(e,n=++last);els.set(n,new WeakRef(e))}return n},get=n=>{const e=els.get(+n)?.deref();return e?.isConnected?e:null};
    const seen=e=>e.checkVisibility?e.checkVisibility({checkOpacity:true,checkVisibilityCSS:true}):true;
    const secret=e=>e.type=='password'||/one-time-code|cc-|password/.test(e.autocomplete||'');
    const ROLE={A:'link',BUTTON:'button',SELECT:'select',TEXTAREA:'textbox',SUMMARY:'toggle'},CAN=/^(button|link|checkbox|radio|switch|tab|menuitem|menuitemcheckbox|menuitemradio|option|combobox|textbox|searchbox|slider|spinbutton|treeitem)$/;
    const role=e=>{const r=e.getAttribute('role');if(r&&CAN.test(r))return r;if(e.tagName=='INPUT'){const t=e.type;return t=='hidden'?null:/^(button|submit|reset|image)$/.test(t)?'button':/^(checkbox|radio|file)$/.test(t)?t:t=='range'?'slider':'textbox'}
      if(e.tagName=='A')return e.href?'link':null;if(ROLE[e.tagName])return ROLE[e.tagName];if(e.isContentEditable&&!e.parentElement?.isContentEditable)return 'textbox';
      return e.hasAttribute('onclick')||e.tabIndex>=0&&e.hasAttribute('tabindex')&&getComputedStyle(e).cursor=='pointer'?'button':null};
    const name=e=>{const by=e.getAttribute('aria-labelledby');let s=clean(e.getAttribute('aria-label'))||(by?clean(by.split(' ').map(i=>e.getRootNode().getElementById?.(i)?.innerText||'').join(' ')):'');
      if(!s&&e.labels?.length)s=clean([...e.labels].map(l=>l.innerText).join(' '));if(!s&&/^(button|submit|reset)$/.test(e.type)&&e.tagName=='INPUT')s=e.value;
      if(!s&&!/^(INPUT|SELECT|TEXTAREA)$/.test(e.tagName)&&!e.isContentEditable)s=clean(e.innerText)||clean(e.querySelector('img[alt]')?.alt)||clean(e.querySelector('svg title')?.textContent)||clean(e.title)||clean(e.querySelector('[title]')?.title)||(e.tagName=='A'?cut(e.pathname+e.search,50):'');
      return cut(s||clean(e.title)||clean(e.placeholder)||clean(e.name)||'',90)};
    const say=(e,r)=>{let s='['+id(e)+(r=='link'?'':' '+r)+(name(e)?': '+name(e):'');
      if(e.checked===true||e.getAttribute('aria-checked')=='true')s+=' (on)';if(e.getAttribute('aria-expanded'))s+=e.getAttribute('aria-expanded')=='true'?' (open)':' (closed)';if(e.getAttribute('aria-selected')=='true'||e.getAttribute('aria-current')&&e.getAttribute('aria-current')!='false')s+=' (current)';
      if(r=='select'||r=='combobox'&&e.options)s+=' = '+JSON.stringify(cut(clean(e.selectedOptions[0]?.text),60))+' of '+cut([...e.options].map(o=>clean(o.text)).join(' | '),200);
      else if(r=='textbox'||r=='searchbox'||r=='spinbutton'||r=='slider'){const v=e.value??e.innerText;if(v)s+=' = '+(secret(e)?'(filled)':JSON.stringify(cut(clean(v),120)))}
      if(e.disabled||e.getAttribute('aria-disabled')=='true')s+=' (disabled)';return s+']'};
    const INLINE=/^(inline|contents|inline-block|inline-flex|ruby)/;
    const lines=(root,only)=>{const out=[];let b='';const flush=()=>{const s=clean(b);b='';if(s)out.push(s)};
      const walk=(n,q)=>{if(out.length>6000)return;
        if(n.nodeType==3){if(!only)b+=n.data;return}if(n.nodeType!=1&&n.nodeType!=11)return;
        if(n.nodeType==1){const t=n.tagName;if(/^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|HEAD|svg|CANVAS|VIDEO|AUDIO|OBJECT)$/.test(t))return;if(n.getAttribute('aria-hidden')=='true'||!seen(n)&&getComputedStyle(n).display!='contents')return;
          if(parseFloat(getComputedStyle(n).fontSize)<3)return;if(t=='IFRAME'){flush();if(n.offsetWidth>30&&n.offsetHeight>20)out.push('(frame '+cut(n.title||n.name||n.src.replace(/^https?:\/\//,''),80)+')');return}
          const r=role(n);if(r){if(only)flush();b+=' '+say(n,r)+' ';if(only)flush();if(r=='link'||r=='button'||/^(INPUT|SELECT|TEXTAREA)$/.test(t)||r=='textbox')return;}
          if(t=='IMG'){if(!only&&n.alt&&n.offsetWidth>40)b+=' (image: '+cut(clean(n.alt),90)+') ';return}if(t=='BR'){flush();return}
          const h=/^H([1-6])$/.exec(t),d=getComputedStyle(n).display,block=!INLINE.test(d);
          if(block&&d!='table-cell')flush();if(h){const s=clean(n.innerText);if(only){if(s)out.push('#'.repeat(h[1])+' '+cut(s,120))}else b='#'.repeat(h[1])+' '}else if(t=='LI'&&!only)b='- ';else if(d=='table-cell'&&b.trim())b+=' | ';
          for(const k of n.shadowRoot?[n.shadowRoot]:n.tagName=='SLOT'&&n.assignedNodes().length?n.assignedNodes():n.childNodes)walk(k,q);
          if(block&&d!='table-cell')flush();return}
        for(const k of n.childNodes)walk(k,q)};
      walk(root);flush();return out.filter((s,i)=>s!='-'&&s!==out[i-1])};
    let quiet=0;new MutationObserver(()=>quiet=performance.now()).observe(document,{subtree:true,childList:true,attributes:true,characterData:true});
    return {get,id,name,role,say,secret,seen,clean,
      read:(only,ref)=>{const r=ref?get(ref):document.body;return r?lines(r,only):null},
      settle:async(max)=>{const t0=performance.now();quiet=Math.max(quiet,t0-150);while(performance.now()-t0<max&&(performance.now()-quiet<350||document.readyState=='loading'))await new Promise(r=>setTimeout(r,50))},
      /* where to press, or why not */
      aim:n=>{const e=get(n);if(!e)return {no:'nothing on the page has the number '+n+' any more: read it again'};if(e.disabled)return {no:say(e,role(e)||'element')+' is disabled'};
        const box=()=>{const l=[...e.getClientRects()].filter(r=>r.width>1&&r.height>1);return l[0]};let r=box();if(!r)return {no:n+' cannot be seen'};
        if(r.top<0||r.left<0||r.bottom>innerHeight||r.right>innerWidth){e.scrollIntoView({block:'center',inline:'center',behavior:'instant'});r=box()}
        const x=Math.min(Math.max(r.left+r.width/2,1),innerWidth-2),y=Math.min(Math.max(r.top+r.height/2,1),innerHeight-2);let t=document.elementFromPoint(x,y);while(t?.shadowRoot?.elementFromPoint(x,y)&&t.shadowRoot.elementFromPoint(x,y)!=t)t=t.shadowRoot.elementFromPoint(x,y);
        const on=t&&(e.contains(t)||t.contains(e)||[...e.labels||[]].some(l=>l.contains(t))||e.getRootNode().host?.contains(t));
        if(!on&&t){let c=t;while(c&&!role(c))c=c.parentElement;return {no:n+' is covered by '+(c?say(c,role(c)):'<'+t.tagName.toLowerCase()+'> '+cut(clean(t.innerText),80))}}
        return {x,y,name:name(e),role:role(e)||'element',submit:e.type=='submit'||e.tagName=='BUTTON'&&!!e.form&&e.type!='button'}},
      fill:(n,text,keep)=>{const e=get(n);if(!e)return 'nothing on the page has the number '+n+' any more: read it again';if(e.disabled||e.readOnly)return n+' cannot be edited';
        if(e.tagName=='SELECT'){const o=[...e.options].find(o=>clean(o.text).toLowerCase()==text.toLowerCase()||o.value==text)||[...e.options].find(o=>clean(o.text).toLowerCase().includes(text.toLowerCase()));if(!o)return 'no such choice: '+text;e.value=o.value;e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));return ''}
        e.scrollIntoView({block:'nearest',behavior:'instant'});e.focus();
        if(/^(date|time|month|week|datetime-local|color|range|number)$/.test(e.type)){Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(e,text);e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));return e.value||!text?'':'the field did not accept '+text}
        if(!keep){if(e.select)e.select();else getSelection().selectAllChildren(e)}else if(e.setSelectionRange)try{e.setSelectionRange(1e9,1e9)}catch{}
        if(!document.execCommand(text?'insertText':'delete',false,text)&&text&&(e.value??e.innerText)!=text)return n+' did not take the text';return ''},
      scroll:(n,by)=>{let e=n?get(n):null;while(e&&!(e.scrollHeight>e.clientHeight+4&&/auto|scroll/.test(getComputedStyle(e).overflowY)))e=e.parentElement;(e||document.scrollingElement).scrollBy({top:by*(e?e.clientHeight:innerHeight)*.85,behavior:'instant'})},
      box:n=>{const e=get(n);if(!e)return null;e.scrollIntoView({block:'center',behavior:'instant'});const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]},
      links:()=>[...document.links].filter(seen).slice(0,400).map(a=>'['+id(a)+': '+name(a)+'] '+a.href)}})()}
  """#

  /// In the page's own world, before it runs: what the console said, and tools a site offers to agents. That last idea (WebMCP)
  /// is still a draft that changes its name, so every name it has had is answered.
  static let early = #"""
  (()=>{const log=[],tools=new Map,put=(k,a)=>{log.push(k+': '+[...a].map(x=>{try{return typeof x=='string'?x:x instanceof Error?x.stack||String(x):JSON.stringify(x)}catch{return String(x)}}).join(' ').slice(0,500));if(log.length>100)log.shift()};
  for(const k of ['error','warn','log']){const f=console[k];console[k]=function(...a){put(k,a);return f.apply(this,a)}}
  addEventListener('error',e=>put('uncaught',[e.message?e.message+' ('+(e.filename||'')+':'+e.lineno+')':'could not load '+(e.target?.src||e.target?.href||'')]),true);addEventListener('unhandledrejection',e=>put('unhandled',[e.reason]));
  const m={async registerTool(t){tools.set(t.name,t);return undefined},unregisterTool(n){tools.delete(n)},provideContext(c){tools.clear();(c?.tools||[]).forEach(t=>tools.set(t.name,t))},clearContext(){tools.clear()},waitForToolsUntil(){}};
  const about=t=>t.description||t.naturalLanguage?.description||Object.values(t).find(v=>v&&typeof v=='object'&&v.description)?.description||'',shape=t=>t.inputSchema||Object.values(t).find(v=>v&&typeof v=='object'&&v.inputSchema)?.inputSchema||{};
  for(const [o,k] of [[Navigator.prototype,'modelContext'],[Document.prototype,'modelContext'],[window,'toolManager']])if(!(k in o))try{Object.defineProperty(o,k,{value:m,configurable:true})}catch{}
  Object.defineProperty(window,Symbol.for('yeti'),{value:{log,list:()=>[...tools.values()].map(t=>t.name+'('+Object.keys(shape(t).properties||{}).join(', ')+'): '+about(t).slice(0,300)),call:async(n,a)=>{const t=tools.get(n);if(!t)throw new Error('the site offers no tool named '+n);const r=await t.execute(a||{},{signal:new AbortController().signal});return typeof r=='string'?r:JSON.stringify(r?.content?.map?.(c=>c.text).join('\n')||r)}}})})()
  """#
}
