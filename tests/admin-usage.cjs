const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
 const source=fs.readFileSync('assets/js/admin-usage.js','utf8');
 async function run(data,error){
  const nodes={};const $=id=>nodes[id]||(nodes[id]={hidden:false,textContent:'',addEventListener(){}});
  vm.runInNewContext(source,{window:{DND:{getSupabase:()=>Promise.resolve({rpc:()=>Promise.resolve({data,error})})},ADMIN:{requireLogin:fn=>fn()}},document:{getElementById:$,addEventListener:(_,fn)=>fn()},console});
  await new Promise(r=>setImmediate(r));return nodes;
 }
 let nodes=await run({storage_bytes:100000000,database_bytes:10000000});assert.match(nodes.usageStatus.textContent,/below 80%/);
 nodes=await run({storage_bytes:810000000,database_bytes:0});assert.match(nodes.usageStatus.textContent,/Warning:/);assert.equal(nodes.storageUsage.className,'usage-warning');
 nodes=await run({storage_bytes:910000000,database_bytes:0});assert.match(nodes.usageStatus.textContent,/Urgent:/);
 nodes=await run({storage_bytes:1200000000,database_bytes:0,storage_missing_sizes:1});assert.equal(nodes.storageUsage.value,100);assert.match(nodes.usageStatus.textContent,/underestimated/);
 nodes=await run(null,{message:'not configured'});assert.equal(nodes.usageMeters.hidden,true);assert.match(nodes.usageStatus.textContent,/unavailable—not zero/);
 const {PGlite}=require(process.env.PGLITE_MODULE||'@electric-sql/pglite');const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create schema storage;create table storage.objects(metadata jsonb);create function public.is_dnd_admin() returns boolean language sql as $$select coalesce(current_setting('test.admin',true),'false')='true'$$;`);
 await db.exec(fs.readFileSync('supabase/updates/20261103_admin_usage.sql','utf8'));
 await assert.rejects(()=>db.query('select public.admin_usage_estimate()'),e=>e.message.includes('Admin access required'));
 await db.exec(`set test.admin='true';insert into storage.objects values ('{"size":100}'),('{}'),('{"size":"20"}');`);
 const result=(await db.query('select public.admin_usage_estimate() as usage')).rows[0].usage;
 assert.equal(result.storage_bytes,120);assert.equal(result.storage_missing_sizes,1);assert(result.database_bytes>0);
 await db.exec('set role anon');await assert.rejects(()=>db.query('select public.admin_usage_estimate()'));
 await db.close();console.log('PASS: usage thresholds, over-limit, unavailable state, missing sizes, SQL totals and admin/anon restrictions');
})().catch(e=>{console.error(e);process.exitCode=1;});
