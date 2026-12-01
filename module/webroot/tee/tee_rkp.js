/* Copyright (C) 2026 wfire06100; SPDX-License-Identifier: Apache-2.0 */
(function(){
'use strict';
const cli='/data/adb/modules/COPG-VD/tee/tee_rkp.sh';
const cliModule='/data/adb/modules/COPG-VD/tee/tee_rkp_module.sh';
const fr=/^fr/i.test(document.documentElement.lang||navigator.language||'');
const X=fr?{
 title:'Spoof RKP',enable:'Spoof RKP',hint:'Fabricant aligné sur la keybox dans les applications choisies (map[3])',off:'Désactivé.',nokb:'Aucune keybox active.',
 nork:'La keybox n’a pas de fabricant RKP : rien n’est modifié.',on:'Fabricant de la keybox',wl:'Applications ciblées',
 filter:'Filtrer',close:'Fermer',save:'Enregistrer',saved:'Enregistré',err:'Échec',
 nozygisk:'Zygisk introuvable',reboot:'Redémarrage requis'
}:{
 title:'RKP spoof',enable:'RKP spoof',hint:'Manufacturer matched to the active keybox in the chosen apps (map[3])',off:'Disabled.',nokb:'No active keybox.',
 nork:'The keybox has no RKP manufacturer: nothing is changed.',on:'Keybox manufacturer',wl:'Target apps',
 filter:'Filter',close:'Close',save:'Save',saved:'Saved',err:'Failed',
 nozygisk:'Zygisk not found',reboot:'Reboot required'
};
const tr=(key,fallback)=>typeof t==='function'?t(key):fallback;
const get=id=>document.getElementById(id);
const pkgPattern=/^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$/;
const quote=s=>"'"+String(s).replace(/'/g,"'\\''")+"'";
const enc=s=>{let x='';for(const c of new TextEncoder().encode(s))x+=String.fromCharCode(c);return btoa(x);};
let seq=0,queue=Promise.resolve();
function shell(command){
 const task=queue.then(()=>new Promise((resolve,reject)=>{
  const cb='topg_rkp_'+Date.now()+'_'+(++seq);
  window[cb]=(code,out,err)=>{delete window[cb];if(String(code)==='0')resolve(out||'');else reject(new Error(err||out||X.err));};
  try{if(typeof ksu==='undefined'||typeof ksu.exec!=='function')throw new Error('Root bridge unavailable');ksu.exec(command,'{}',cb);}
  catch(e){delete window[cb];reject(e);}
 }));
 queue=task.catch(()=>undefined);return task;
}
const run=(action,...args)=>shell('sh '+quote(cli)+' '+[action,...args].map(quote).join(' '));
const runModule=action=>shell('sh '+quote(cliModule)+' '+quote(action));
function parse(raw){const o={};for(const l of String(raw).split(/\r?\n/)){const i=l.indexOf('=');if(i>0)o[l.slice(0,i)]=l.slice(i+1);}return o;}
function parseList(text){const s=new Set();for(const l of String(text).split(/\r?\n/)){const p=l.trim();if(pkgPattern.test(p))s.add(p);}return s;}
function themedToggle(){
 const source=get('grp-identity');
 const row=source&&(source.closest('.toggle-group')||source.closest('label')||source.parentElement);
 if(!row)return null;
 const node=row.cloneNode(true);
 const input=node.querySelector('input[type="checkbox"]');
 if(!input)return null;
 for(const el of node.querySelectorAll('[id]'))el.removeAttribute('id');
 for(const b of node.querySelectorAll('.info-btn-item'))b.remove();
 for(const el of node.querySelectorAll('[data-i18n]'))el.removeAttribute('data-i18n');
 input.id='rkp-enable';input.checked=false;input.removeAttribute('checked');input.disabled=true;
 const label=node.querySelector('.toggle-label');
 if(label)label.textContent=X.enable;
 const notes=Array.from(node.querySelectorAll('small,[class*="hint"],[class*="desc"],[class*="sub"]')).filter(el=>!el.contains(input)&&!el.contains(label));
 notes.forEach((el,i)=>{if(i===0)el.textContent=X.hint;else el.remove();});
 return {node,input};
}
function mount(){
 const panel=get('tee-tab'),field=get('tee-target');
 if(!panel||panel.dataset.layoutReady!=='1'||!field)return false;
 if(get('rkp-card'))return true;
 const anchor=field.closest('section');
 if(!anchor||!panel.contains(anchor))return false;
 const card=document.createElement('section');card.id='rkp-card';card.className='card tee-card';
 card.innerHTML='<h2 class="tee-heading"></h2><p id="rkp-status" role="status" aria-live="polite"></p><div class="tee-actions"><button id="rkp-open" type="button" class="action-btn" disabled></button></div>';
 card.querySelector('h2').textContent=X.title;
 let toggle;
 const themed=themedToggle();
 if(themed){card.querySelector('h2').after(themed.node);toggle=themed.input;}
 else{const l=document.createElement('label');toggle=document.createElement('input');toggle.type='checkbox';toggle.id='rkp-enable';toggle.disabled=true;l.append(toggle,document.createTextNode(' '+X.enable));card.querySelector('h2').after(l);}
 anchor.after(card);
 const statusEl=get('rkp-status'),open=get('rkp-open');
 let targets=new Set(),busy=false,ready=false;
 function label(){open.textContent=X.wl+' ('+targets.size+')';}
 function describe(s,m){
  if(s.enabled!=='1')return X.off;
  if(s.keybox!=='present')return X.nokb;
  if(s.rkp!=='1'||!s.manufacturer)return X.nork;
  let text=X.on+' : '+s.manufacturer+' · ro.product.manufacturer = '+(s.prop_manufacturer||'—');
  if(!m.zygisk)text+=' · '+X.nozygisk;
  if(m.reboot==='1')text+=' · '+X.reboot;
  return text;
 }
 async function moduleStatus(){try{return parse(await runModule('status'));}catch(e){return {};}}
 async function refresh(){
  const s=parse(await run('status'));
  targets=parseList(await run('read-targets'));
  toggle.checked=s.enabled==='1';statusEl.textContent=describe(s,await moduleStatus());ready=true;label();
 }
 function controls(){toggle.disabled=busy||!ready;open.disabled=busy||!ready;}
 async function act(fn){if(busy)return;busy=true;controls();try{await fn();}catch(e){statusEl.textContent=X.err+' : '+String(e.message||e);try{await refresh();}catch(_){}}finally{busy=false;controls();}}
 toggle.addEventListener('change',()=>act(async()=>{
  const s=parse(await run(toggle.checked?'enable':'disable'));
  try{await runModule('sync');}catch(e){}
  statusEl.textContent=describe(s,await moduleStatus());
 }));
 async function openTargets(){
  targets=parseList(await run('read-targets'));
  const draft=new Set(targets);
  let pkgs=[];
  try{const out=await shell("pm list packages 2>/dev/null | sed 's/package://' | sort");pkgs=out.split('\n').map(s=>s.trim()).filter(p=>pkgPattern.test(p));}catch(e){}
  for(const p of draft)if(!pkgs.includes(p))pkgs.unshift(p);
  const overlay=document.createElement('div');overlay.className='popup scope-apps-popup';overlay.style.display='flex';
  overlay.innerHTML='<div class="popup-content"><div class="modal-header"><h3></h3></div><input type="text" class="scope-app-filter"><div class="popup-body scope-app-list"></div><div class="popup-footer"><button class="action-btn scope-apps-save"></button><button class="cancel-btn scope-apps-cancel"></button></div></div>';
  overlay.querySelector('h3').textContent=X.wl;
  overlay.querySelector('.scope-app-filter').placeholder=X.filter;
  overlay.querySelector('.scope-apps-save').textContent=tr('ui_029',X.save);
  overlay.querySelector('.scope-apps-cancel').textContent=tr('ui_006',X.close);
  const list=overlay.querySelector('.scope-app-list');
  for(const p of pkgs){
   const row=document.createElement('label');row.className='scope-app-row';
   const cb=document.createElement('input');cb.type='checkbox';cb.dataset.pkg=p;cb.checked=draft.has(p);
   cb.addEventListener('change',()=>{if(cb.checked)draft.add(p);else draft.delete(p);});
   row.append(cb,document.createTextNode(p));list.append(row);
  }
  overlay.querySelector('.scope-app-filter').addEventListener('input',e=>{
   const needle=e.target.value.toLowerCase();
   list.querySelectorAll('.scope-app-row').forEach(r=>{r.style.display=r.textContent.toLowerCase().includes(needle)?'':'none';});
  });
  overlay.querySelector('.scope-apps-cancel').addEventListener('click',()=>overlay.remove());
  overlay.querySelector('.scope-apps-save').addEventListener('click',()=>act(async()=>{
   const text=[...draft].sort().join('\n')+(draft.size?'\n':'');
   await run('save-targets',enc(text));targets=new Set(draft);label();overlay.remove();statusEl.textContent=X.saved;
  }));
  document.body.append(overlay);
 }
 open.onclick=()=>act(openTargets);
 new MutationObserver(()=>{if(panel.classList.contains('active')&&!busy)act(refresh);}).observe(panel,{attributes:true,attributeFilter:['class']});
 label();controls();
 if(panel.classList.contains('active'))act(refresh);
 return true;
}
function start(){
 if(mount())return;
 const observer=new MutationObserver(()=>{if(mount())observer.disconnect();});
 observer.observe(document.body,{childList:true,subtree:true,attributes:true,attributeFilter:['data-layout-ready']});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
})();
