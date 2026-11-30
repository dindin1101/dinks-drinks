const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const html=fs.readFileSync('index.html','utf8');
const js=fs.readFileSync('assets/js/app.js','utf8');
assert.match(html,/href="\/booking\?paddles=1"[^>]*>Book \+ Paddles/);
const start=js.indexOf('      if (new URLSearchParams(window.location.search).get("paddles")');
const block=js.slice(start,js.indexOf('      refreshAvailability();',start));
for(const search of ['?paddles=1','','?type=openplay']) {
 const state={paddleQty:1,rentPaddle:false};const input={value:1};
 vm.runInNewContext(block,{URLSearchParams,window:{location:{search}},state,$:()=>input,setRentPaddle:yes=>{state.rentPaddle=yes;}});
 assert.equal(state.rentPaddle,search==='?paddles=1');
 assert.equal(state.paddleQty,1);
}
assert.match(fs.readFileSync('assets/css/styles.css','utf8'),/\.rate-card > \.btn\{margin-top:auto\}/);
console.log('PASS: paddle CTA opts in to one editable paddle; other booking links do not; card action alignment rule present');

assert(js.includes("paddleQty: 1"));assert(fs.readFileSync("booking.html","utf8").includes('id="paddleQty" min="1" max="20" value="1"'));
