const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
 const source=fs.readFileSync('assets/js/booking-auth.js','utf8');
 async function setup(user){
  const nodes={};const $=id=>nodes[id]||(nodes[id]={hidden:id==='customerContinueBtn'||id==='bookingApp',textContent:'',classList:{add(){}},events:{},addEventListener(n,fn){this.events[n]=fn;}});
  let oauth;
  const sb={auth:{getUser:async()=>({data:{user}}),signInWithOAuth:async options=>{oauth=options;return {};},signOut:async()=>({})}};
  const window={DND:{HAS_SUPABASE:true,getSupabase:()=>Promise.resolve(sb)}};
  vm.runInNewContext(source,{window,document:{getElementById:$},location:{origin:'https://venue.example',search:'?paddles=1'},Promise});
  const result=window.DND_CUSTOMER_AUTH.requireCustomer();await new Promise(r=>setImmediate(r));return {nodes,$,result,oauth:()=>oauth};
 }
 let state=await setup(null);assert.match(state.nodes.customerAuthStatus.textContent,/Use your Google account to continue/);assert.equal(state.nodes.customerContinueBtn.hidden,true);
 await state.nodes.customerGoogleBtn.events.click();assert.equal(state.oauth().options.redirectTo,'https://venue.example/booking?paddles=1');
 state=await setup({email:'customer@example.com',email_confirmed_at:'2026-01-01',app_metadata:{provider:'google'}});
 assert.equal(state.nodes.customerContinueBtn.hidden,false);state.nodes.customerContinueBtn.events.click();assert.equal((await state.result).email,'customer@example.com');assert.equal(state.nodes.bookingApp.hidden,false);
 const html=fs.readFileSync('booking.html','utf8');assert(html.includes('id="bookingApp" class="booking-layout" hidden'));assert(html.includes('maxlength="11" pattern="09[0-9]{9}"'));
 assert(!html.includes('id="paymentTime"'));assert(!html.includes('id="paymentDate"'));assert(html.includes('3️⃣ Upload proof of payment'));
 console.log('PASS: signed-out gate, Google callback preserves paddle intent, verified continue, hidden form and reference/receipt-only payment fields');
})().catch(e=>{console.error(e);process.exitCode=1;});
