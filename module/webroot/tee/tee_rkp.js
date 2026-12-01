/* Copyright (C) 2026 wfire06100; SPDX-License-Identifier: Apache-2.0 */
(function(){
'use strict';
const cli='/data/adb/modules/COPG-VD/tee/tee_rkp.sh';
const fr=/^fr/i.test(document.documentElement.lang||navigator.language||'');
const X=fr?{
 title:'Spoof RKP',enable:'Aligner le fabricant sur la keybox active (map[3])',off:'Désactivé.',nokb:'Aucune keybox active.',
 nork:'La keybox n’a pas de fabricant RKP : rien n’est modifié.',on:'Fabricant de la keybox',wl:'Liste blanche',
 help:'Les applications cochées gardent leur fabricant d’origine.',search:'Rechercher',system:'Applications système',more:'Afficher la suite',
 close:'Fermer',save:'Enregistrer',loading:'Chargement…',saved:'Enregistré',err:'Échec'
}:{
 title:'RKP spoof',enable:'Match the manufacturer to the active keybox (map[3])',off:'Disabled.',nokb:'No active keybox.',
 nork:'The keybox has no RKP manufacturer: nothing is changed.',on:'Keybox manufacturer',wl:'Whitelist',
 help:'Checked applications keep their original manufacturer.',search:'Search',system:'System apps',more:'Show more',
 close:'Close',save:'Save',loading:'Loading…',saved:'Saved',err:'Failed'
};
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
function parse(raw){const o={};for(const l of String(raw).split(/\r?\n/)){const i=l.indexOf('=');if(i>0)o[l.slice(0,i)]=l.slice(i+1);}return o;}
function parseList(text){const s=new Set();for(const l of String(text).split(/\r?\n/)){const p=l.trim();if(pkgPattern.test(p))s.add(p);}return s;}
function mount(){
 const panel=get('tee-tab'),field=get('tee-target');
 if(!panel||panel.dataset.layoutReady!=='1'||!field)return false;
 if(get('rkp-card'))return true;
 const anchor=field.closest('section');
 if(!anchor||!panel.contains(anchor))return false;
 const style=document.createElement('style');
 style.textContent='.rkp-switch{display:flex;align-items:center;gap:12px;min-height:44px}.rkp-switch input,.rkp-row input{width:20px;height:20px;flex:none}.rkp-row{display:flex;align-items:center;gap:12px;min-height:44px;padding:4px 0}.rkp-row span{min-width:0;overflow-wrap:anywhere}.rkp-row small{display:block;opacity:.7}.rkp-list{max-height:50vh;overflow:auto}';
 document.head.append(style);
 const card=document.createElement('section');card.id='rkp-card';card.className='card tee-card';
 card.innerHTML='<h2 class="tee-heading"></h2><label class="rkp-switch"><input id="rkp-enable" type="checkbox" disabled><span data-enable></span></label><p id="rkp-status" role="status" aria-live="polite"></p><div class="tee-actions"><button id="rkp-open" type="button" class="action-btn" disabled></button></div>';
 card.querySelector('h2').textContent=X.title;card.querySelector('[data-enable]').textContent=X.enable;
 anchor.after(card);
 const toggle=get('rkp-enable'),statusEl=get('rkp-status'),open=get('rkp-open');
 let whitelist=new Set(),busy=false,ready=false;
 function label(){open.textContent=X.wl+' ('+whitelist.size+')';}
 function describe(s){
  if(s.enabled!=='1')return X.off;
  if(s.keybox!=='present')return X.nokb;
  if(s.rkp!=='1'||!s.manufacturer)return X.nork;
  return X.on+' : '+s.manufacturer+' · ro.product.manufacturer = '+(s.prop_manufacturer||'—');
 }
 async function refresh(){
  const s=parse(await run('status'));
  whitelist=parseList(await run('read-whitelist'));
  toggle.checked=s.enabled==='1';statusEl.textContent=describe(s);ready=true;label();
 }
 function controls(){toggle.disabled=busy||!ready;open.disabled=busy||!ready;}
 async function act(fn){if(busy)return;busy=true;controls();try{await fn();}catch(e){statusEl.textContent=X.err+' : '+String(e.message||e);try{await refresh();}catch(_){}}finally{busy=false;controls();}}
 toggle.addEventListener('change',()=>act(async()=>{const s=parse(await run(toggle.checked?'enable':'disable'));statusEl.textContent=describe(s);}));
 const dialog=document.createElement('dialog');dialog.className='tee-app-dialog';
 dialog.innerHTML='<div class="tee-picker-head"><h2></h2><button type="button" data-close></button></div><div class="tee-picker-tools"><input type="search" data-search><label class="rkp-row"><input type="checkbox" data-system><span data-system-label></span></label><p data-help></p></div><div class="rkp-list" data-list></div><button type="button" data-more></button><p class="tee-picker-status" role="status" data-message></p><div class="tee-picker-footer"><button type="button" data-close2></button><button type="button" data-save></button></div>';
 document.body.append(dialog);
 const q=s=>dialog.querySelector(s);
 q('h2').textContent=X.wl;q('[data-close]').textContent=X.close;q('[data-close2]').textContent=X.close;q('[data-save]').textContent=X.save;
 q('[data-search]').placeholder=X.search;q('[data-system-label]').textContent=X.system;q('[data-help]').textContent=X.help;q('[data-more]').textContent=X.more;
 const state={user:new Set(),system:new Set(),info:new Map(),loaded:false,loading:false,draft:new Set(),limit:100};
 function show(){if(typeof dialog.showModal==='function')dialog.showModal();else dialog.setAttribute('open','');}
 function shut(){if(typeof dialog.close==='function')dialog.close();else dialog.removeAttribute('open');}
 function names(pkgs){
  if(typeof ksu==='undefined'||typeof ksu.getPackagesInfo!=='function')return;
  try{let data=ksu.getPackagesInfo(JSON.stringify(pkgs));if(typeof data==='string')data=JSON.parse(data);
   for(const x of Array.isArray(data)?data:Object.values(data||{}))if(x.packageName&&(x.appLabel||x.label))state.info.set(x.packageName,x.appLabel||x.label);}catch(e){}
 }
 function render(){
  const pool=new Set([...state.user,...state.draft]);if(q('[data-system]').checked)for(const p of state.system)pool.add(p);
  const needle=q('[data-search]').value.toLowerCase();
  const all=[...pool].sort().filter(p=>(p+' '+(state.info.get(p)||'')).toLowerCase().includes(needle));
  const visible=all.slice(0,state.limit);names(visible);
  const list=q('[data-list]');list.replaceChildren();
  for(const p of visible){
   const row=document.createElement('label');row.className='rkp-row';
   const box=document.createElement('input');box.type='checkbox';box.checked=state.draft.has(p);
   box.onchange=()=>{if(box.checked)state.draft.add(p);else state.draft.delete(p);};
   const text=document.createElement('span');const name=state.info.get(p)||p;text.append(document.createTextNode(name));
   if(name!==p){const sub=document.createElement('small');sub.textContent=p;text.append(sub);}
   row.append(box,text);list.append(row);
  }
  q('[data-more]').hidden=visible.length>=all.length;
 }
 async function loadApps(){
  if(state.loaded||state.loading)return;state.loading=true;q('[data-message]').textContent=X.loading;
  try{
   const out=await shell("set -e; printf '__USER__\\n'; pm list packages -3 --user 0; printf '__SYSTEM__\\n'; pm list packages -s --user 0");
   let group=null;
   for(const line of out.split('\n')){
    if(line==='__USER__'){group=state.user;continue;}
    if(line==='__SYSTEM__'){group=state.system;continue;}
    const p=line.replace(/^package:/,'').trim();if(group&&pkgPattern.test(p))group.add(p);
   }
   state.loaded=true;q('[data-message]').textContent='';
  }catch(e){q('[data-message]').textContent=String(e.message||e);}
  finally{state.loading=false;render();}
 }
 open.onclick=()=>act(async()=>{
  whitelist=parseList(await run('read-whitelist'));state.draft=new Set(whitelist);state.limit=100;
  q('[data-search]').value='';q('[data-message]').textContent='';show();render();loadApps();
 });
 for(const b of [q('[data-close]'),q('[data-close2]')])b.onclick=shut;
 dialog.addEventListener('cancel',e=>{e.preventDefault();shut();});
 q('[data-search]').oninput=()=>{state.limit=100;render();};
 q('[data-system]').onchange=()=>{state.limit=100;render();};
 q('[data-more]').onclick=()=>{state.limit+=100;render();};
 q('[data-save]').onclick=()=>act(async()=>{
  const text=[...state.draft].sort().join('\n')+(state.draft.size?'\n':'');
  await run('save-whitelist',enc(text));whitelist=new Set(state.draft);label();shut();statusEl.textContent=X.saved;
 });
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
