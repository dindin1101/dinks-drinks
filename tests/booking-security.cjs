const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
const field={value:''};let scripts=0,tokens=0;
const context={window:{DND_CONFIG:{SUPABASE_ANON_KEY:'public-test',RECAPTCHA_SITE_KEY:'v3-public-test'}},Promise,setTimeout,clearTimeout,encodeURIComponent,document:{getElementById:()=>field,createElement:()=>({}),head:{appendChild:script=>{scripts++;assert(script.src.includes('render=v3-public-test'));script.onload();}}}};
context.window.grecaptcha={ready:fn=>fn(),execute:async(key,options)=>{assert.equal(options.action,'create_booking');return 'fresh-'+(++tokens);}};
vm.runInNewContext(fs.readFileSync('assets/js/booking-security.js','utf8'),context);
assert.equal((await context.window.DND_SECURITY.protect()).token,'fresh-1');
assert.equal((await context.window.DND_SECURITY.protect()).token,'fresh-2');assert.equal(scripts,1);
field.value='bot';assert.throws(()=>context.window.DND_SECURITY.read());await assert.rejects(()=>context.window.DND_SECURITY.protect());
context.window.DND_SECURITY.reset();
const noKey={window:{DND_CONFIG:{SUPABASE_ANON_KEY:'test'}},Promise,setTimeout,clearTimeout,encodeURIComponent,document:context.document};
field.value='';vm.runInNewContext(fs.readFileSync('assets/js/booking-security.js','utf8'),noKey);
await assert.rejects(()=>noKey.window.DND_SECURITY.protect(),/awaiting setup/);
assert(!fs.readFileSync('booking.html','utf8').includes('bookingCaptcha'));
console.log('PASS: v3 no checkbox, fresh action token every submission, reused script, honeypot, fail-closed missing keys');
})().catch(e=>{console.error(e);process.exitCode=1;});
