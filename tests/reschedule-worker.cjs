const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),ts=require(process.env.TYPESCRIPT_MODULE||'typescript'),crypto=require('node:crypto');
(async()=>{
 let handler,allowed=true,signedIn=true,claimed=0,sends=0,states=[],pending=true;
 const env={BOOKING_ORIGIN:'https://dinksndrinks.vercel.app',BOOKING_EMAIL_URL:'https://script.google.com/macros/s/test/exec',BOOKING_EMAIL_SECRET:'test-only-secret',SUPABASE_URL:'test',SUPABASE_ANON_KEY:'test-anon',SUPABASE_SERVICE_ROLE_KEY:'test-service'};
 const jobs=[{id:crypto.randomUUID(),payload:{to:'player@example.com',total:250,kind:'reschedule_invitation'}}];
 const source=fs.readFileSync('supabase/functions/send-reschedule-emails/index.ts','utf8').replace(/^import .*;$/gm,'');
 const client={auth:{getUser:async()=>({data:{user:signedIn?{id:'test'}:null},error:null})},rpc:async name=>({data:name==='is_dnd_admin'?allowed:(claimed++,pending?(pending=false,jobs):[]),error:null}),from:()=>({update:row=>({eq:async()=>{states.push(row.state);return {error:null};}})})};
 vm.runInNewContext(ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.None}}).outputText,{Deno:{env:{get:n=>env[n]},serve:fn=>{handler=fn;}},createClient:()=>client,Response,Request,TextEncoder,Uint8Array,Date,Array,Number,JSON,Error,AbortSignal,crypto:crypto.webcrypto,fetch:async(_url,options)=>{sends++;const e=JSON.parse(options.body);assert.equal(e.signature,crypto.createHmac('sha256',env.BOOKING_EMAIL_SECRET).update(e.timestamp+'.'+e.payload).digest('hex'));assert.equal(JSON.parse(e.payload).to,'player@example.com');return Response.json({ok:true});}});
 const call=(origin=env.BOOKING_ORIGIN)=>handler(new Request(env.BOOKING_ORIGIN,{method:'POST',headers:{origin,authorization:'Bearer test'},body:JSON.stringify({to:'attacker@example.com'})}));
 assert.equal((await call('https://other.example')).status,403);assert.equal(claimed,0);
 signedIn=false;assert.equal((await call()).status,401);signedIn=true;allowed=false;assert.equal((await call()).status,403);assert.equal(claimed,0);
 allowed=true;assert.equal((await call()).status,200);assert.equal(sends,1);assert.deepEqual(states,['sent']);assert.equal((await call()).status,200);assert.equal(sends,1);
 console.log('PASS: reschedule worker origin/user/admin checks, server-only recipient, HMAC transport, processed once');
})().catch(e=>{console.error(e);process.exitCode=1;});
