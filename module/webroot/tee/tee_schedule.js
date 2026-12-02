/* Copyright (C) 2026 wfire06100; SPDX-License-Identifier: Apache-2.0 */
(function(){
'use strict';
const cli='/data/adb/modules/COPG-VD/tee/tee_scheduler.sh';
const common=window.TOPGTeeCommon;
if(!common)throw new Error('TEE shared helpers failed to load');
const run=(action,value)=>common.run(cli,action,...(value===undefined?[]:[value]));
function mount(){
 const get=id=>document.getElementById(id);
 const input=get('tee-interval'),save=get('tee-schedule-save'),refresh=get('tee-schedule-status'),output=get('tee-schedule-output'),panel=get('tee-tab');
 if(!input||!save||!refresh||!output||!panel)return false;
 if(input.dataset.scheduleReady)return true;
 input.dataset.scheduleReady='1';input.value='';input.disabled=true;
 let loaded=false,dirty=false,writing=false,generation=0;
 function controls(){input.disabled=writing||!loaded;save.setAttribute('aria-busy',String(writing));}
 function report(e){common.notify(output,common.message(e),'error');}
 async function read(force=false){
  if(!force&&(dirty||writing))return;
  const ticket=++generation;
  try{
   const raw=await run('status');
   if(ticket!==generation)return;
   const match=raw.match(/^interval_minutes=(\d+)\r?$/m),n=match?Number(match[1]):NaN;
   if(!Number.isInteger(n)||n<1||n>10080)throw new Error('Invalid saved schedule interval');
   loaded=true;common.notify(output,raw,'success');
   if(force||!dirty){input.value=String(n);dirty=false;}
  }catch(e){if(ticket===generation)report(e);}
  finally{controls();}
 }
 input.addEventListener('input',()=>{dirty=true;});
 refresh.onclick=()=>{if(!writing)return read(true);};
 save.onclick=async()=>{
  if(writing)return;
  const n=Number(input.value);
  if(!loaded||!Number.isInteger(n)||n<1||n>10080){report(new Error('Schedule must be loaded and contain 1–10080 minutes'));return;}
  writing=true;++generation;controls();
  try{await common.withLoading([save,refresh],()=>run('configure',n));await read(true);common.notify(output,t('tee_done'),'success');}
  catch(e){report(e);}
  finally{writing=false;controls();}
 };
 new MutationObserver(()=>{if(panel.classList.contains('active'))read();}).observe(panel,{attributes:true,attributeFilter:['class']});
 read();return true;
}
function start(){
 if(mount())return;
 const observer=new MutationObserver(()=>{if(mount())observer.disconnect();});
 observer.observe(document.body,{childList:true,subtree:true});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
})();
