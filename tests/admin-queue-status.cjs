const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const source=fs.readFileSync('assets/js/admin-bookings.js','utf8');
const nodes={fDate:{value:''},fStatus:{value:'pending'},fType:{value:''},fSearch:{value:''}};
const snippet=source.slice(source.indexOf('  function applyFilters('),source.indexOf('  function renderStats('));
const ctx={$:id=>nodes[id]};vm.runInNewContext(snippet+';this.filter=applyFilters',ctx);
const list=['pending','confirmed','cancelled'].map((status,i)=>({status,date:'2026-12-08',customer_name:'Player '+i,mobile:'09171234567',booking_ref:'DND-'+i,booking_type:'court'}));
for(const status of ['pending','confirmed','cancelled']){nodes.fStatus.value=status;assert.equal(ctx.filter(list).length,1);assert.equal(ctx.filter(list)[0].status,status);}
list[0].status='confirmed';nodes.fStatus.value='pending';assert.equal(ctx.filter(list).length,0);nodes.fStatus.value='confirmed';assert.equal(ctx.filter(list).length,2);
nodes.fStatus.value='';assert.equal(ctx.filter(list).length,3);nodes.fSearch.value='DND-2';assert.equal(ctx.filter(list)[0].status,'cancelled');
assert(source.includes('b.status === "confirmed" && b.date === today'));
console.log('PASS: pending/confirmed/cancelled/all filters, status transitions, combined search and today revenue scope');
