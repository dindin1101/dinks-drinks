const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
 let clock=Date.now(),intervals=[],refreshes=0,rpcCalls=[];
 const nodes={};const $=id=>nodes[id]||(nodes[id]={hidden:true,disabled:false,dataset:{},textContent:'',events:{},addEventListener(n,fn){this.events[n]=fn;}});
 const controls=[{disabled:false,dataset:{}}];
 let chosen={p_date:'2026-12-08',p_type:'court',p_slots:[{court:3,hour:20}],p_start:20,p_end:21,p_pax:0,total:250,paddle:0};
 const hold={id:'11111111-1111-4111-8111-111111111111',server_now:new Date(clock).toISOString(),expires_at:new Date(clock+180000).toISOString()};
 const window={DND:{HAS_SUPABASE:true,getSupabase:async()=>({rpc:async(name,args)=>{rpcCalls.push(name);return {data:hold};}})},confirm:()=>true};
 vm.runInNewContext(fs.readFileSync('assets/js/booking-holds.js','utf8'),{window,document:{hidden:false,getElementById:$,querySelectorAll:()=>controls,addEventListener(){}},Date:{now:()=>clock,parse:Date.parse},setInterval:fn=>{intervals.push(fn);return intervals.length;},clearInterval(){},Promise,Error,Object,String,Math,Number});
 const H=window.DND_HOLDS;H.init(()=>chosen,()=>{refreshes++;return Promise.resolve();},()=>true);
 assert.equal(H.valid(),false);nodes.reservePaymentBtn.events.click();await new Promise(r=>setImmediate(r));
 assert.equal(H.valid(),true);assert.equal(nodes.gcashBox.hidden,false);assert.equal(controls[0].disabled,true);assert.match(nodes.paymentHoldClock.textContent,/3:00/);assert.equal(H.id(),hold.id);
 clock+=151000;intervals.forEach(fn=>fn());assert.match(nodes.paymentHoldStatus.textContent,/about to expire/);
 clock+=30000;intervals.forEach(fn=>fn());assert.equal(H.valid(),false);assert.equal(nodes.gcashBox.hidden,true);assert.match(nodes.paymentHoldStatus.textContent,/do not pay again/);assert(refreshes>0);
 assert.equal(rpcCalls.filter(n=>n==='reserve_payment_hold').length,1);
 const html=fs.readFileSync('booking.html','utf8');assert(html.includes('id="gcashBox" class="gcash-box" hidden'));assert(html.includes('3️⃣ Time of payment'));assert(html.includes('4️⃣ Date of payment'));assert(html.includes('5️⃣ Upload proof of payment'));
 const admin=fs.readFileSync('assets/js/admin-bookings.js','utf8');assert(admin.includes('id="rejectionChoice"'));assert(admin.includes('If you have already paid, please contact our team before making another payment.'));
 console.log('PASS: server hold gates GCash, 3-minute clock, warning, expiry hides payment and refreshes, rejection dropdown/reminder');
})().catch(e=>{console.error(e);process.exitCode=1;});
