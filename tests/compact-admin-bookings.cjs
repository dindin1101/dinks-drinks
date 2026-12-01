const fs=require('node:fs'),assert=require('node:assert/strict');
const source=fs.readFileSync('assets/js/admin-bookings.js','utf8'),css=fs.readFileSync('assets/css/styles.css','utf8');
assert(source.includes('class="bk-row-overview"'));assert(source.includes('<details class="bk-manage"><summary aria-label="Manage booking and view details">Click to manage booking</summary>'));
for(const label of ['Mark checked in','Mark no-show','Correct attendance','View receipt','Reschedule due to unforeseen event / history','✅ Confirm','❌ Reject'])assert(source.includes(label));
assert(source.includes('D.esc(D.properName(b.customer_name))'));
for(const label of ['Booking reference / Status','Customer name','Play date','Court &amp; time','Booking amount','Payment awaiting review'])assert(source.includes(label));assert(css.includes('.bk-manage:not([open])'));assert(css.includes('@media(max-width:760px)'));assert(css.includes('.bk-manage{display:block'));assert(css.includes('summary:focus-visible'));assert(css.includes('min-height:48px'));assert(!css.includes('.bk-manage{display:contents}'));
const water=fs.readFileSync('assets/js/admin-reschedules.js','utf8');assert(water.includes('Water status unavailable'));assert(water.includes('1 bottle per booking'));assert(water.includes('Mark water given'));assert(water.includes('Correct water record'));assert(water.includes('admin_mark_reschedule_water'));
console.log('PASS: compact details structure, escaped overview, retained actions, mobile styles and explicit water claim controls');

assert(!source.includes("private viewing link expires"));assert(source.includes("createSignedUrl(b.payment_proof_path, 60)"));assert(source.includes("Open receipt in a new tab"));
