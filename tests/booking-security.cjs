const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
let field={value:''};
const context={window:{},Promise,document:{getElementById:()=>field,head:{appendChild:()=>{throw Error('No script should load');}}}};
vm.runInNewContext(fs.readFileSync('assets/js/booking-security.js','utf8'),context);
const security=context.window.DND_SECURITY;
assert.equal(security.read().website,'');assert.equal((await security.protect()).website,'');assert.equal((await security.protect()).token,undefined);
field.value='bot';assert.throws(()=>security.read());await assert.rejects(()=>security.protect());
field=null;assert.throws(()=>security.read());await assert.rejects(()=>security.protect());
security.reset();
for(const file of ['assets/js/booking-security.js','supabase/functions/create-booking/index.ts']) {
 const source=fs.readFileSync(file,'utf8');assert(!source.includes('google.com/recaptcha'));assert(!source.includes('RECAPTCHA_SECRET_KEY'));
}
assert(!fs.readFileSync('booking.html','utf8').includes('bookingCaptcha'));
assert(!fs.readFileSync('assets/js/config.js','utf8').includes('RECAPTCHA_SITE_KEY'));
console.log('PASS: honeypot only, no keys/token/scripts, filled or missing trap rejected in read and submission');
})().catch(e=>{console.error(e);process.exitCode=1;});
