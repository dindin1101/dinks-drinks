const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
 let sessionReady=false,target=null,resolveSession;
 const id='11111111-1111-4111-8111-111111111111';
 const source=fs.readFileSync('assets/js/app.js','utf8');
 vm.runInNewContext(source,{window:{DND:{getSupabase:async()=>({auth:{getSession:()=>new Promise(resolve=>{resolveSession=()=>{sessionReady=true;resolve({data:{session:{}},error:null});};})}})}},URLSearchParams,encodeURIComponent,location:{search:'?reschedule='+id,replace:url=>{assert(sessionReady);target=url;}},document:{getElementById:()=>({})},Error});
 await new Promise(r=>setImmediate(r));assert.equal(target,null);resolveSession();await new Promise(r=>setImmediate(r));assert.equal(target,'/reschedule?id='+id);
 console.log('PASS: reschedule OAuth callback waits for persisted session before dropping auth fragment');
})().catch(e=>{console.error(e);process.exitCode=1;});
