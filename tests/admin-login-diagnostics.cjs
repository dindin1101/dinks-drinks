const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
async function run(status,networkError=false,oauthError=false) {
 let init,calls=0;
 const els={loginView:{},loginError:{},loginBtn:{addEventListener:(event,fn)=>{els.loginBtn.click=fn;}}};
 const sb={auth:{getSession:async()=>({data:{session:null}}),signInWithOAuth:async()=>{calls++;return {error:oauthError?{}:null};}}};
 const context={window:{DND:{HAS_SUPABASE:true,getSupabase:async()=>sb},DND_CONFIG:{SUPABASE_URL:'https://test.supabase.co',SUPABASE_ANON_KEY:'public-test'}},document:{getElementById:id=>els[id],addEventListener:(event,fn)=>{init=fn;}},sessionStorage:{removeItem(){}},URLSearchParams,AbortSignal,location:{search:'',hash:'',origin:'https://site.example',pathname:'/dinteams/login'},history:{replaceState(){}},fetch:async()=>{if(networkError)throw new TypeError('Failed to fetch');return {ok:status===200,status};}};
 vm.runInNewContext(fs.readFileSync('assets/js/admin-login.js','utf8'),context);
 init();await new Promise(setImmediate);els.loginBtn.click();await new Promise(setImmediate);
 return {message:els.loginError.textContent||'',calls,disabled:els.loginBtn.disabled};
}
let r=await run(401);assert(r.message.includes('API key'));assert.equal(r.calls,0);assert.equal(r.disabled,false);
r=await run(503);assert(r.message.includes('HTTP 503'));assert(r.message.includes('paused'));assert.equal(r.calls,0);
r=await run(0,true);assert(r.message.includes('not a Google account rejection'));assert.equal(r.calls,0);
r=await run(200,false,true);assert(r.message.includes('provider setup'));assert.equal(r.calls,1);
r=await run(200);assert.equal(r.calls,1);assert.equal(r.message,'');
console.log('PASS: login key/HTTP/network/OAuth diagnostics, no failed-preflight OAuth, healthy connection starts Google');
})().catch(e=>{console.error(e);process.exitCode=1;});
