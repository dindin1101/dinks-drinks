const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const shared={window:{DND_CONFIG:{}},console};vm.runInNewContext(fs.readFileSync('assets/js/common.js','utf8'),shared);
const D=shared.window.DND,source=fs.readFileSync('assets/js/app.js','utf8');
const snippet=source.slice(source.indexOf('  function renderSlotGrid()'),source.indexOf('  /* ---------- open play sessions'));
function render(date) {
 const grid={style:{},querySelectorAll:()=>[]},msg={};
 const ctx={D,state:{settings:D.settingsForDate(D.DEFAULT_SETTINGS,date),selected:{},type:'court'},$:id=>id==='slotGrid'?grid:msg,bookedSlotSet:()=>({}),isPastSlot:()=>false};
 vm.runInNewContext(snippet+';renderSlotGrid();',ctx);return grid.innerHTML;
}
function cell(html,key){return html.match(new RegExp('<button[^>]*data-key="'+key+'"[^>]*>[^<]*</button>'))[0];}
let html=render('2026-12-01');assert(html.includes('Court 3<small>Coming soon</small>'));
assert(cell(html,'1-16').includes('₱150.00'));assert(!cell(html,'1-18').includes(' disabled'));
assert(cell(html,'2-16').includes('Open Play court'));assert(cell(html,'2-18').includes(' disabled'));
for(let h=16;h<=22;h++){assert(cell(html,'3-'+h).includes(' disabled'));assert(cell(html,'3-'+h).includes('Coming soon'));}
assert(!cell(html,'1-23').includes(' disabled'));assert(!html.includes('data-key="1-24"'));
html=render('2026-12-07');assert(cell(html,'1-16').includes('₱150.00'));
html=render('2026-12-08');assert(cell(html,'1-5').includes('₱200.00'));assert(!cell(html,'3-5').includes(' disabled'));
console.log('PASS: Dec1–7 promo grid150, Dec8 regular200, Court2 Open Play, visible disabled Court3 Coming soon, no slot crosses closing');

assert(!html.includes('Coming soon'));assert(!cell(html,'3-20').includes(' disabled'));assert(!cell(html,'1-20').includes(' disabled'));assert(cell(html,'2-20').includes(' disabled'));assert(!cell(html,'2-5').includes(' disabled'));assert(!cell(html,'2-17').includes(' disabled'));assert(cell(html,'2-18').includes(' disabled'));

assert(!cell(html,'1-23').includes(' disabled'));assert(!html.includes('data-key="1-24"'));assert(!cell(html,'3-23').includes(' disabled'));assert(!html.includes('data-key="3-24"'));
