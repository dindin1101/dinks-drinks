// Test-only external dependency. No npm/build step for the static website.
const ts=require(process.env.TYPESCRIPT_MODULE || 'typescript');
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
let handler,inserted=0,lastRow,verification;
const env={BOOKING_ORIGIN:'https://dinksndrinks.vercel.app',RECAPTCHA_SECRET_KEY:'test-only',RECAPTCHA_HOSTNAME:'dinksndrinks.vercel.app',SUPABASE_URL:'test',SUPABASE_SERVICE_ROLE_KEY:'test-only'};
const source=fs.readFileSync('supabase/functions/create-booking/index.ts','utf8').replace(/^import .*;$/gm,'');
const js=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.None}}).outputText;
vm.runInNewContext(js,{Deno:{env:{get:n=>env[n]},serve:fn=>{handler=fn;}},Response,URLSearchParams,AbortSignal,TextDecoder,Uint8Array,console:{warn:()=>{}},fetch:async()=>({ok:true,json:async()=>verification}),createClient:()=>({from:()=>({insert:async row=>{inserted++;lastRow=row;return {error:null};}})}),EdgeRuntime:{waitUntil:()=>{}},sendBookingEmails:async()=>{}});
const booking={customer_name:'Private Name',public_nickname:'Team Smash',mobile:'09171234567',booking_ref:'DND-TEST',customer_email:'test@example.com',date:'2026-11-04',booking_type:'court',payment_method:'counter',slots:[{court:1,hour:8}]};
async function call(b=booking,protection={website:'',token:'test-token'},origin=env.BOOKING_ORIGIN){return handler(new Request(env.BOOKING_ORIGIN+'/booking',{method:'POST',headers:{origin},body:JSON.stringify({booking:b,protection})}));}
assert.equal((await call(booking,{website:'spam.example'})).status,400);
assert.equal((await call(booking,null)).status,400);
assert.equal((await call(booking,{website:''},'https://wrong.example')).status,403);
assert.equal(inserted,0);
verification={success:true,hostname:env.RECAPTCHA_HOSTNAME,action:'create_booking',score:0.9,challenge_ts:new Date().toISOString()};
assert.equal((await call(booking,{website:''})).status,400);
for (const invalid of [{score:0.1},{score:undefined},{action:'wrong'},{hostname:'wrong.example'},{success:false},{challenge_ts:'bad'},{challenge_ts:new Date(Date.now()-180000).toISOString()}]) {
  const valid=verification;verification={...valid,...invalid};assert.equal((await call()).status,400);verification=valid;
}
assert.equal(inserted,0);
assert.equal((await call({...booking,public_nickname:''})).status,400);
assert.equal((await call()).status,200);assert.equal(inserted,1);assert.equal(lastRow.public_nickname,'Team Smash');assert.equal(lastRow.status,'pending');
console.log('PASS: v3 token/score/action/hostname/freshness, honeypot, origin, nickname and valid insert');
})().catch(e=>{console.error(e);process.exitCode=1;});
