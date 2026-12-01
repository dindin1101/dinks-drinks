const fs = require('node:fs');
const vm = require('node:vm');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');
const values = {BOOKING_EMAIL_SECRET:'test-only-not-a-real-secret'};
let sent = 0, quota = 100, fail = false, lastMail;
const props = {getProperty:k=>values[k],setProperty:(k,v)=>{values[k]=v;},getProperties:()=>({...values}),deleteProperty:k=>{delete values[k];}};
const context = {
  PropertiesService:{getScriptProperties:()=>props},
  Utilities:{Charset:{UTF_8:'utf8'},computeHmacSha256Signature:(text,key)=>Array.from(crypto.createHmac('sha256',key).update(text).digest())},
  LockService:{getScriptLock:()=>({tryLock:()=>true,releaseLock:()=>{}})},
  ContentService:{MimeType:{JSON:'json'},createTextOutput:s=>({setMimeType:()=>JSON.parse(s)})},
  MailApp:{getRemainingDailyQuota:()=>quota,sendEmail:mail=>{if(fail)throw Error('uncertain');assert(!mail.body.includes('payment_proof'));lastMail=mail;sent++;}}
};
vm.createContext(context);
vm.runInContext(fs.readFileSync('integrations/google-apps-script/Code.gs','utf8'),context);
function envelope(job, timestamp=Date.now()) {
  const payload=JSON.stringify(job);
  return {timestamp,payload,signature:crypto.createHmac('sha256',values.BOOKING_EMAIL_SECRET).update(timestamp+'.'+payload).digest('hex')};
}
const job={id:crypto.randomUUID(),to:'test@example.com',ref:'DND-TEST',status:'pending',date:'2026-12-01',type:'court',start_hour:8,end_hour:9,slots:[{court:1,hour:8}],total:250,payment:'counter'};
const call=body=>context.doPost({postData:{contents:JSON.stringify(body)}});
assert.equal(call({}).ok,false);
let env=envelope(job);env.signature='bad';assert.equal(call(env).ok,false);assert.equal(sent,0);
assert.equal(call(envelope(job,Date.now()-600000)).ok,false);
assert.equal(call(envelope(job)).ok,true);assert.equal(sent,1);
assert.equal(call(envelope(job)).duplicate,true);assert.equal(sent,1);
const next={...job,id:crypto.randomUUID()};
quota=0;assert.equal(call(envelope(next)).error,'quota');assert.equal(sent,1);
quota=100;assert.equal(call(envelope(next)).ok,true);assert.equal(sent,2);
const uncertain={...job,id:crypto.randomUUID()};fail=true;
assert.equal(call(envelope(uncertain)).error,'send_failed');fail=false;
assert.equal(call(envelope(uncertain)).error,'uncertain');assert.equal(sent,2);
assert.equal(call(envelope({...job,id:crypto.randomUUID(),to:'one@example.com,two@example.com'})).error,'invalid');
console.log('PASS: signed requests, invalid signature, expired request, duplicate suppression, quota recovery, uncertain-send suppression, single recipient');

const custom={...job,id:crypto.randomUUID(),email_message:'Custom welcome <text> & instructions.',email_footer:'Contact our team.'};
assert.equal(call(envelope(custom)).ok,true);
assert(lastMail.body.includes(custom.email_message));
assert(lastMail.body.includes(custom.email_footer));
assert(lastMail.body.includes('Reference: DND-TEST'));
assert(lastMail.body.includes('This email is not proof of verified payment'));
assert(!lastMail.body.includes('non-refundable'));
assert.equal(call(envelope({...job,id:crypto.randomUUID(),email_message:'x'.repeat(1601)})).error,'invalid');
console.log('PASS: editable plain-text messages, bounded length, fixed booking/payment details preserved');

assert(lastMail.htmlBody.includes('Custom welcome &lt;text&gt; &amp; instructions.'));
assert(!lastMail.htmlBody.includes('Custom welcome <text>'));
assert(lastMail.htmlBody.includes('Philippine time (UTC+8)'));
assert(lastMail.htmlBody.includes('PHP 250.00'));
assert(lastMail.htmlBody.includes('Dec. 01, 2026'));
assert(lastMail.body.includes('Dec. 01, 2026'));
assert(!lastMail.htmlBody.includes('non-refundable'));
for (const status of ['pending','confirmed','cancelled']) {
  assert.equal(call(envelope({...job,id:crypto.randomUUID(),status})).ok,true);
  assert(lastMail.htmlBody.includes('DND-TEST'));
  assert(lastMail.body.includes('DND-TEST'));
  if(status==='cancelled') assert(!lastMail.htmlBody.includes('Cancellation does not mean a refund'));
  if(status==='pending' && process.env.EMAIL_PREVIEW_PATH) fs.writeFileSync(process.env.EMAIL_PREVIEW_PATH,lastMail.htmlBody);
}
console.log('PASS: branded HTML for all statuses, plain-text fallback, escaped editable text, fixed safety notices');

assert.equal(call(envelope({...job,id:crypto.randomUUID(),type:'openplay',start_hour:18,end_hour:23,slots:[]})).ok,true);
assert(lastMail.body.includes('6:00 PM–11:00 PM'));
assert(lastMail.htmlBody.includes('6:00 PM–11:00 PM'));
console.log('PASS: Open Play23:00 whole-hour end in HTML/plain-text email');

assert(lastMail.htmlBody.includes('https://dinksndrinks.vercel.app/assets/img/logo.png'));
assert(lastMail.htmlBody.includes('alt="Dinks &amp; Drinks logo"'));
assert(lastMail.htmlBody.includes('Need help? Message us on'));
assert(lastMail.htmlBody.includes('href="https://www.facebook.com/dinksNdrinks"'));
assert(lastMail.body.includes('Need help? Message us on Facebook: https://www.facebook.com/dinksNdrinks'));
assert(lastMail.htmlBody.includes('This is an automated booking update'));
console.log('PASS: centered logo header, explicit Facebook help in HTML/plain text, automated-message footer');

const invitation={...job,id:crypto.randomUUID(),status:'confirmed',kind:'reschedule_invitation',reschedule_url:'https://dinksndrinks.vercel.app/reschedule?id=11111111-1111-4111-8111-111111111111',email_message:'Venue maintenance. Your schedule has NOT changed. Sign in using the booking account.'};
assert.equal(call(envelope(invitation)).ok,true);assert(lastMail.subject.includes('reschedule invitation'));assert(lastMail.htmlBody.includes(invitation.reschedule_url));assert(lastMail.body.includes('NOT changed'));assert.equal(call(envelope(invitation)).duplicate,true);
assert.equal(call(envelope({...invitation,id:crypto.randomUUID(),kind:'reschedule_decision'})).ok,true);assert(lastMail.subject.includes('reschedule decision'));
console.log('PASS: signed reschedule invitation/decision branding, same-account link and duplicate suppression');
