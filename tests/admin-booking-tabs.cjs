const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const nodes={};
for(const name of ['Queue','Summary'])for(const type of ['Tab','Panel'])nodes['booking'+name+type]={events:{},attrs:{},hidden:name==='Summary',addEventListener(k,fn){this.events[k]=fn;},setAttribute(k,v){this.attrs[k]=v;},focus(){this.focused=true;}};
vm.runInNewContext(fs.readFileSync('assets/js/admin-booking-tabs.js','utf8'),{document:{getElementById:id=>nodes[id]}});
nodes.bookingSummaryTab.events.click();assert(nodes.bookingQueuePanel.hidden);assert(!nodes.bookingSummaryPanel.hidden);assert.equal(nodes.bookingSummaryTab.attrs['aria-selected'],'true');
nodes.bookingSummaryTab.events.keydown({key:'Home',preventDefault(){}});assert(!nodes.bookingQueuePanel.hidden);assert(nodes.bookingSummaryPanel.hidden);assert(nodes.bookingQueueTab.focused);
const html=fs.readFileSync('dinteams/dashboard.html','utf8');assert(html.indexOf('id="bookingSummaryPanel"')<html.indexOf('id="statToday"'));assert(html.indexOf('id="bookingQueuePanel"')<html.indexOf('id="fDate"'));assert(html.includes('id="bkList"'));
console.log('PASS: queue/summary switch, keyboard navigation and existing booking controls retained');
