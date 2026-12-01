(function(){
 "use strict";
 var D=window.DND,$=function(id){return document.getElementById(id);},id=new URLSearchParams(location.search).get("id"),sb;
 function failure(err){
 var messages={BOOKING_ACCOUNT_REQUIRED:"Use the same Google account used for the booking. You can switch accounts below.",RATE_DIFFERENCE_CONTACT_TEAM:"The replacement has a different rate. Contact our team to arrange this without sending another payment.",SLOT_UNAVAILABLE:"That selection is unavailable. Choose another date or time.",SLOT_TEMPORARILY_HELD:"Another customer temporarily holds that slot. Try another selection.",OPENPLAY_FULL_OR_HELD:"That Open Play session has insufficient spaces. Try another date.",INVALID_SELECTION:"Check the court, opening hours and required rental duration (Thursdays are closed 6:00–8:00 PM).",CHOOSE_DIFFERENT_SCHEDULE:"Choose a schedule different from your original booking."};
 $("rescheduleStatus").textContent=messages[err.message]||"Could not complete request: "+(err.message||"Check your connection.");
}
 function rpc(name,args){return sb.rpc(name,args).then(function(res){if(res.error)throw res.error;return res.data;});}
 function schedule(value){var slots=value.slots||[];return value.date+" · "+(slots.length?slots.map(function(s){return "Court "+s.court+" "+D.hourLabel(s.hour)+"–"+D.hourLabel(Number(s.hour)+1);}).join(", "):D.hourLabel(Number(value.start_hour))+"–"+D.hourLabel(Number(value.end_hour)));}
 function load(){return rpc("my_reschedule",{p_id:id}).then(function(r){
   $("rescheduleStatus").textContent="Account verified.";$("rescheduleDetails").hidden=false;
   $("rescheduleReference").textContent=r.ref;$("rescheduleReason").textContent="Venue reason: "+r.reason;$("rescheduleOriginal").textContent="Original schedule: "+schedule(r.original);$("rescheduleState").textContent="Request status: "+r.state;
   $("rescheduleWater").textContent=r.water_offer?(r.water_given?"Complimentary water: claimed (1 bottle for this booking).":"As a small gesture of apology, one complimentary bottle of water is available for this booking when you attend your approved replacement session. Show your booking reference to our staff."):"";
   $("rescheduleForm").hidden=r.state!=="invited"||r.current_status!=="confirmed";
   $("replacementCourtField").hidden=r.type!=="court";$("replacementStartField").hidden=r.type!=="court";
   $("replacementResult").textContent=r.state==="approved"?"Replacement approved: "+schedule(r.proposal):r.proposal?"Requested: "+schedule(r.proposal)+". "+(r.state==='declined'?"Not approved. "+(r.decision_reason||""):"Pending team review; no replacement slot is reserved yet."):"";
 });}
 if(!id||!/^[a-f0-9-]{36}$/.test(id)){failure(new Error("Invalid invitation link. Contact the venue."));return;}
 $("replacementDate").min=D.manilaDate();
 for(var h=0;h<24;h++){var opt=document.createElement("option");opt.value=h;opt.textContent=D.hourLabel(h);$("replacementStart").appendChild(opt);}
 function syncStartHours(){
   var thu=D.isThursday&&D.isThursday($("replacementDate").value);
   Array.prototype.forEach.call($("replacementStart").options,function(o){
     var hr=Number(o.value),closed=thu&&(hr===18||hr===19);
     o.disabled=closed;o.textContent=D.hourLabel(hr)+(closed?" (Closed Thu)":"");
   });
   if($("replacementStart").selectedOptions&&$("replacementStart").selectedOptions[0]&&$("replacementStart").selectedOptions[0].disabled)$("replacementStart").value="20";
 }
 $("replacementDate").addEventListener("change",syncStartHours);
 D.getSupabase().then(function(client){if(!client)throw new Error("Live connection required.");sb=client;
   function login(){return sb.auth.signInWithOAuth({provider:"google",options:{redirectTo:location.origin+"/booking?reschedule="+encodeURIComponent(id),queryParams:{prompt:"select_account"}}}).then(function(res){if(res.error)throw res.error;}).catch(failure);}
   $("rescheduleSignIn").onclick=login;$("rescheduleSwitch").onclick=function(){sb.auth.signOut({scope:"local"}).then(function(res){if(res.error)throw res.error;return login();}).catch(failure);};
   return sb.auth.getUser();
 }).then(function(res){if(!res.data||!res.data.user||res.error){$("rescheduleSignIn").hidden=false;$("rescheduleStatus").textContent="Sign in using the Google account associated with this booking.";return;}$("rescheduleSwitch").hidden=false;return load();}).catch(failure);
 $("rescheduleForm").addEventListener("submit",function(event){event.preventDefault();if(!$("replacementConsent").checked)return;var button=$("proposeReschedule");button.disabled=true;
 rpc("propose_reschedule",{p_id:id,p_date:$("replacementDate").value,p_court:Number($("replacementCourt").value),p_start:Number($("replacementStart").value)}).then(load).catch(failure).finally(function(){button.disabled=false;});
 });
})();
