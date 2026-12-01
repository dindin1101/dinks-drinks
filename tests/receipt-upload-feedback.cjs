const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const source=fs.readFileSync('assets/js/app.js','utf8');
const start=source.indexOf('      $("gcashProof").addEventListener("change", function () {');
const end=source.indexOf('      $("confirmBtn").addEventListener',start);
let change,reads=0;const nodes={gcashProof:{value:'selected',files:[],addEventListener(_e,fn){change=fn;}},proofStatus:{textContent:'',className:'hint',setAttribute(k,v){this[k]=v;}},proofPreview:{hidden:false,removeAttribute(){}}};
vm.runInNewContext(source.slice(start,end),{$:id=>nodes[id],FileReader:function(){this.readAsDataURL=()=>{reads++;};}});
function select(file){nodes.gcashProof.value='selected';nodes.gcashProof.files=[file];change.call(nodes.gcashProof);}
select({name:'large.jpg',type:'image/jpeg',size:2097152});assert.match(nodes.proofStatus.textContent,/File too big \(2.00 MB\)/);assert.equal(nodes.proofStatus.role,'alert');assert.equal(nodes.gcashProof.value,'');assert(nodes.proofPreview.hidden);assert.equal(reads,0);
select({name:'iphone.heic',type:'image/heic',size:1000});assert.match(nodes.proofStatus.textContent,/Unsupported file type/);assert.equal(reads,0);
select({name:'empty.png',type:'image/png',size:0});assert.match(nodes.proofStatus.textContent,/empty/);assert.equal(reads,0);
select({name:'receipt.png',type:'image/png',size:1048576});assert.match(nodes.proofStatus.textContent,/Not uploaded yet/);assert.equal(nodes.proofStatus.role,'status');assert.equal(reads,1);
assert(!source.includes('$("paymentTime")'));assert(!source.includes('$("paymentDate")'));
console.log('PASS: immediate oversize/HEIC/empty warnings, invalid selection cleared, exact 1MB accepted and no payment date/time controls');
