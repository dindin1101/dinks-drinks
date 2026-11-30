const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const context={window:{DND_CONFIG:{}},console};
vm.runInNewContext(fs.readFileSync('assets/js/common.js','utf8'),context);
const D=context.window.DND;
const source=fs.readFileSync('assets/js/app.js','utf8');
const fn=source.slice(source.indexOf('  function applyHomeRates()'),source.indexOf('  /* ---------- static texts'));
const ids=['heroCourts','homePromoNotice','homeCourtRegular','homeOpenRegular','rateCourt','rateOpen','chipCourtRate','chipOpenRate','homeCourtAllocation','homeCourtHours','homeOpenHours','chipCourtHours','chipOpenHours','promoBanner'];
const nodes=Object.fromEntries(ids.map(id=>[id,{textContent:'',hidden:false,querySelector(){return this;}}]));
let today='2026-11-30';
const api=Object.assign({},D,{isoDate:()=>today});
const state={baseSettings:Object.assign({},D.DEFAULT_SETTINGS)};
const run=vm.runInNewContext(fn+';applyHomeRates;',{D:api,state,$:id=>nodes[id],Date});
for (const day of ['2026-11-30','2026-12-01','2026-12-07']) {
 today=day;run();assert.equal(nodes.rateCourt.textContent,'₱150.00');assert.equal(nodes.rateOpen.textContent,'₱100.00');assert.equal(nodes.homePromoNotice.hidden,false);assert.match(nodes.homeCourtRegular.textContent,/₱250.00/);assert.match(nodes.homeOpenRegular.textContent,/₱150.00/);assert.match(nodes.homeOpenHours.textContent,/11:00 PM/);
}
today='2026-12-08';run();assert.equal(nodes.rateCourt.textContent,'₱250.00');assert.equal(nodes.rateOpen.textContent,'₱150.00');assert.equal(nodes.homePromoNotice.hidden,true);
today='2026-12-01';state.baseSettings.promo_enabled=false;run();assert.equal(nodes.rateCourt.textContent,'₱250.00');assert.equal(nodes.promoBanner.hidden,true);
state.baseSettings.promo_enabled=true;state.baseSettings.promo_court_rate=175;run();assert.equal(nodes.rateCourt.textContent,'₱175.00');
console.log('PASS: homepage upcoming/current promo, regular price comparison, settings edits, disable and expiry');
