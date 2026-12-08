const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const context={window:{DND_CONFIG:{}},console};
vm.runInNewContext(fs.readFileSync('assets/js/common.js','utf8'),context);
const D=context.window.DND;
assert.equal(D.peso(200),'₱200.00');assert.equal(D.peso(80),'₱80.00');
assert.equal(D.friendlyDate('2026-11-03'),'Nov. 03, 2026');
assert.equal(D.properName("  mARY-jANE   o'NEIL "),"Mary-Jane O'Neil");
assert.equal(D.DEFAULT_SETTINGS.court_open_hour,5);assert.equal(D.DEFAULT_SETTINGS.court_close_hour,24);
assert.equal(D.DEFAULT_SETTINGS.openplay_rate,150);assert.equal(D.DEFAULT_SETTINGS.paddle_rate,80);assert.equal(D.DEFAULT_SETTINGS.ball_rate,120);
assert.equal(D.hourLabel(24),'12:00 AM');
console.log('PASS: requested rates, two-decimal prices, local Nov. 03, 2026 format, proper case and midnight label');

for(const date of ['2026-12-01','2026-12-07']) {
 const s=D.settingsForDate(D.DEFAULT_SETTINGS,date);
 assert.equal(s.court_rate,150);assert.equal(s.openplay_rate,100);
 assert.equal(s.court_open_hour,16);assert.equal(s.court_close_hour,24);
 assert.equal(s.openplay_sessions[0].start_hour,18);
}
for(const date of ['2026-11-30','2026-12-08']) assert.equal(D.settingsForDate(D.DEFAULT_SETTINGS,date).court_rate,200);
assert.equal(D.hourLabel(23),'11:00 PM');
assert.equal(D.DEFAULT_SETTINGS.court_rate,200);
console.log('PASS: date-aware promo settings, inclusive boundaries, regular-rate restoration and 11:00 PM label');

const promo=D.settingsForDate(D.DEFAULT_SETTINGS,'2026-12-01');
assert.equal(promo.courts,2);assert(!D.openPlayCourt(promo,1));assert(D.openPlayCourt(promo,2));
assert(!D.rentalBlocked(promo,1,18));assert(D.rentalBlocked(promo,2,16));assert(D.rentalBlocked(promo,2,22));assert(!D.rentalBlocked(promo,1,22));assert(!D.rentalBlocked(promo,1,16));
assert.equal(D.settingsForDate(D.DEFAULT_SETTINGS,'2026-12-08').courts,3);
assert(D.safeQrUrl('/assets/img/gcash-payment-qr.jpg'));assert(D.safeQrUrl('https://example.com/qr.png'));
assert(!D.safeQrUrl('javascript:alert(1)'));assert(!D.safeQrUrl('//evil.example/qr.png'));
console.log('PASS: two promo courts, distinct allocation, Dec8 three ready courts and safe QR paths');

assert.equal(D.DEFAULT_SETTINGS.openplay_sessions[0].end_hour,24);
assert.equal(D.settingsForDate(D.DEFAULT_SETTINGS,'2026-12-01').close_hour,24);
console.log('PASS: Court2 Open Play closing 12:00 AM retained on promo and regular dates');

const ready=D.settingsForDate(D.DEFAULT_SETTINGS,'2026-12-08');assert(!D.openPlayCourt(ready,3));assert(D.openPlayCourt(ready,2));assert(!D.rentalBlocked(ready,3,20));assert(!D.rentalBlocked(ready,2,5));assert(!D.rentalBlocked(ready,2,17));assert(D.rentalBlocked(ready,2,18));

assert.equal(D.hourLabel(24),"12:00 AM");
