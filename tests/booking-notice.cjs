const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const s=fs.readFileSync('assets/js/app.js','utf8');
const functionSource=s.slice(s.indexOf('  function showError(msg)'),s.indexOf('  function submitBooking()'));
let opens=0,closed=0;
const elements={formError:{scrollIntoView(){},setAttribute(){}}};
const button={addEventListener:(event,fn)=>{button.click=fn;}};
const document={body:{appendChild:n=>{elements[n.id]=n;elements.bookingNoticeMessage={};}},createElement:()=>({open:false,setAttribute(){},querySelector:()=>button,showModal(){this.open=true;opens++;},close(){this.open=false;closed++;}})};
vm.runInNewContext(functionSource+';showError("Choose a court");showError("<img onerror=alert(1)>");',{document,$:id=>elements[id]});
assert.equal(opens,1);assert.equal(elements.bookingNoticeMessage.textContent,'<img onerror=alert(1)>');
button.click();assert.equal(closed,1);
assert(s.includes('aria-describedby'));
console.log('PASS: centered notice opens once, uses safe text, and closes via action');
// Without native dialog support, still show a centered dismissible overlay, never the bottom banner.
const fallbackNodes={formError:{}},fallbackButton={focus(){this.focused=true;},addEventListener(_event,fn){this.click=fn;}};
const fallbackDocument={body:{appendChild(node){fallbackNodes[node.id]=node;if(node.id==='bookingNotice')fallbackNodes.bookingNoticeMessage={};}},createElement(){return {setAttribute(k,v){this[k]=v;},removeAttribute(k){delete this[k];},remove(){delete fallbackNodes[this.id];},querySelector(){return fallbackButton;}};}};
vm.runInNewContext(functionSource+';showError("Complete your details");',{document:fallbackDocument,$:id=>fallbackNodes[id]});
assert.equal(fallbackNodes.formError.hidden,true);assert(fallbackNodes.bookingNoticeBackdrop);assert.equal(fallbackNodes.bookingNotice['aria-modal'],'true');assert.equal(fallbackNodes.bookingNoticeMessage.textContent,'Complete your details');assert(fallbackButton.focused);fallbackButton.click();assert(!fallbackNodes.bookingNoticeBackdrop);
console.log('PASS: unsupported-dialog fallback is modal, focused, dismissible and hides inline validation banner');
