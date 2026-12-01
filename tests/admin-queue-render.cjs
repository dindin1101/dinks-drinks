const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const shared={window:{DND_CONFIG:{}},console};vm.runInNewContext(fs.readFileSync('assets/js/common.js','utf8'),shared);
const D=shared.window.DND;assert.match(D.manilaDate(),/^\d{4}-\d{2}-\d{2}$/);
const nodes={};const $=id=>nodes[id]||(nodes[id]={value:'',textContent:'',innerHTML:'',hidden:false});
const context={window:{DND:D,ADMIN:{}},document:{getElementById:$,querySelectorAll:()=>[],addEventListener(){}},console,Date};
const source=fs.readFileSync('assets/js/admin-bookings.js','utf8').replace(/\}\)\(\);\s*$/,'window.testRender=renderList;})();');
vm.runInNewContext(source,context);context.window.testRender();assert.equal(nodes.bkEmpty.hidden,false);assert.equal(nodes.statRevenue.textContent,'₱0.00');assert.equal(nodes.statToday.textContent,0);
assert(!source.includes('make sure you ran the SQL'));assert(source.includes('$("bkEmpty").hidden = true'));
console.log('PASS: real Manila helper renders empty admin queue and summary without getTime crash; stale SQL advice removed');
