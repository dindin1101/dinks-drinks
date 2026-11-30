const fs = require('fs');
const vm = require('vm');
const assert = require('assert/strict');
const source = fs.readFileSync('assets/js/admin-settings.js', 'utf8');
const html = fs.readFileSync('dinteams/settings.html', 'utf8');
const values = {setPromoEnabled:'true',setPromoStart:'2026-12-01',setPromoEnd:'2026-12-07',setPromoCourtRate:'150',setPromoOpenRate:'100',setPromoOpenHour:'16',setPromoCloseHour:'23.5'};
Object.keys(values).forEach(id => assert.ok(html.includes('id="'+id+'"'), id));
const context = {window:{DND:{},ADMIN:{toast:()=>{}}},document:{getElementById:id=>({value:values[id]}),addEventListener:()=>{}}};
vm.createContext(context);
vm.runInContext(source.replace('  function fillForm(s) {', '  window.readPromo = readPromo;\n  function fillForm(s) {'),context);
const read = () => context.window.readPromo(18,23.5);
assert.equal(read().promo_court_rate,150);
assert.equal(read().promo_end,'2026-12-07');
assert.equal(read().promo_enabled,true);
values.setPromoEnabled='false'; assert.equal(read().promo_enabled,false); values.setPromoEnabled='true';
for (const [id,bad] of [['setPromoStart','2026-02-30'],['setPromoEnd','2026-11-30'],['setPromoCourtRate',''],['setPromoOpenRate','-1'],['setPromoOpenHour','18.5'],['setPromoCloseHour','23.25'],['setPromoCloseHour','23']]) {
 const old=values[id]; values[id]=bad; assert.equal(read(),null,id); values[id]=old;
}
assert.ok(source.includes('Object.assign({}, settings, texts, promo, {'));
console.log('PASS: promo controls, typed values, enable/disable, dates, prices and session/hour validation');
