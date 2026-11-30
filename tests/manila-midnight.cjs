const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
 const common={window:{DND_CONFIG:{}},console};vm.runInNewContext(fs.readFileSync('assets/js/common.js','utf8'),common);
 const D=common.window.DND;
 assert.equal(D.manilaDate(new Date('2026-12-07T15:59:59.999Z')),'2026-12-07');
 assert.equal(D.manilaDate(new Date('2026-12-07T16:00:00.000Z')),'2026-12-08');
 let day='2026-12-07',ticks=[],updates=0;
 const app=fs.readFileSync('assets/js/app.js','utf8');
 const watch=app.slice(app.indexOf('  function watchHomeDay()'),app.indexOf('  /* ---------- static texts'));
 const document={hidden:false,addEventListener(){}};
 vm.runInNewContext(watch+';watchHomeDay();',{D:{manilaDate:()=>day,loadSettings:async()=>({})},Date,document,setInterval:fn=>ticks.push(fn),applyHomeRates:()=>updates++,state:{}});
 ticks[0]();assert.equal(updates,0);day='2026-12-08';ticks[0]();await new Promise(r=>setImmediate(r));assert.equal(updates,2);
 // Test real board day-watcher wiring while avoiding network/render code.
 let boardDay='2026-12-07',refreshes=0,init;
 const nodes={};const $=id=>nodes[id]||(nodes[id]={value:'',events:{},addEventListener(n,fn){this.events[n]=fn;}});
 const source=fs.readFileSync('assets/js/court-board.js','utf8');
 const onReady=source.slice(source.indexOf('  document.addEventListener("DOMContentLoaded"'),source.lastIndexOf('})();'));
 ticks=[];
 vm.runInNewContext(onReady,{document:{hidden:false,addEventListener:(n,fn)=>{if(n==='DOMContentLoaded')init=fn;}},manilaNow:()=>({date:boardDay}),$,refresh:()=>refreshes++,setInterval:fn=>ticks.push(fn)});
 init();assert.equal(nodes.boardDate.value,'2026-12-07');
 boardDay='2026-12-08';ticks[0]();assert.equal(nodes.boardDate.value,'2026-12-08');assert.equal(refreshes,2);
 nodes.boardDate.value='2026-12-01';nodes.boardDate.events.change();boardDay='2026-12-09';ticks[0]();assert.equal(nodes.boardDate.value,'2026-12-01');
 console.log('PASS: Philippine midnight boundary, open homepage refresh, Today board rolls over, explicitly selected historical date preserved');
})().catch(e=>{console.error(e);process.exitCode=1;});
