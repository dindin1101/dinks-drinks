const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),crypto=require('node:crypto');
const ts=require(process.env.TYPESCRIPT_MODULE||'typescript');
(async()=>{
const source=fs.readFileSync('supabase/functions/_shared/booking-email.ts','utf8').replace(/^import .*;$/gm,'').replace('export async function','async function');
const js=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.None}}).outputText;
async function run(response,broken=false) {
 let updated,posted;const logs=[];
 const env={BOOKING_EMAIL_SECRET:'test-only-secret',BOOKING_EMAIL_URL:'https://script.google.com/macros/s/test/exec'};
 const context={Deno:{env:{get:key=>env[key]}},crypto:crypto.webcrypto,TextEncoder,AbortSignal,console:{info:(...x)=>logs.push(x),warn:(...x)=>logs.push(x)},fetch:async(url,opt)=>{posted=JSON.parse(opt.body);if(broken)throw Error('network');return {ok:true,json:async()=>response};}};
 vm.createContext(context);vm.runInContext(js,context);
 const db={rpc:async()=>({data:[{id:'a-valid-test-job',attempts:1,payload:{to:'private@example.com',ref:'DND-TEST',total:'150.00'}}]}),from:()=>({update:row=>({eq:async()=>{updated=row;return {error:null};}})})};
 await context.sendBookingEmails(db,null);
 const signature=crypto.createHmac('sha256',env.BOOKING_EMAIL_SECRET).update(posted.timestamp+'.'+posted.payload).digest('hex');
 assert.equal(posted.signature,signature);assert.equal(JSON.parse(posted.payload).total,150);
 assert(!JSON.stringify(logs).includes('private@example.com'));assert(!JSON.stringify(logs).includes(env.BOOKING_EMAIL_SECRET));
 return updated.state;
}
assert.equal(await run({ok:true}),'sent');
assert.equal(await run({ok:false,error:'unauthorized'}),'failed');
assert.equal(await run({ok:false,error:'quota'}),'pending');
assert.equal(await run(null,true),'pending');
console.log('PASS: email worker signed payload, sent/failed/retry transitions and privacy-safe logs (mock transport, not live delivery)');
})().catch(e=>{console.error(e);process.exitCode=1;});
