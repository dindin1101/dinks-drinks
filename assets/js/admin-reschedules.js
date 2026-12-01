/* Venue-only invitation, customer consent and explicit admin decision. */
(function () {
  "use strict";
  var D=window.DND, A=window.ADMIN;
  function send(sb, status) {
    status.textContent="Saved. Checking reschedule notification queue…";
    return sb.functions.invoke("send-reschedule-emails").then(function (res) {
      status.textContent=res.error ? "Request saved, but notification dispatch could not be checked. Do not assume an email was sent. Use the invitation link to contact the player directly." : "Notification queue processed. This is not proof of inbox delivery. Failed/uncertain notifications require manual review; no automatic resend.";
    }).catch(function () { status.textContent="Saved, but email transport unavailable. Contact the player directly using the invitation link."; });
  }
  window.DND_RESCHEDULES={open:function (booking) {
    var old=document.getElementById("adminRescheduleDialog");if(old) old.remove();
    var modal=document.createElement("dialog");modal.id="adminRescheduleDialog";modal.className="booking-notice";
    modal.setAttribute("aria-labelledby","adminRescheduleTitle");
    modal.innerHTML='<h2 id="adminRescheduleTitle">Venue reschedule</h2><p class="hint">Admin-initiated for venue-side unforeseen events only. No additional payment. One cycle per booking. Player consent and final admin approval are required. Creating an invitation does not move or cancel the original booking, and does not block a damaged court.</p><div id="rescheduleContent"></div><p id="rescheduleFeedback" role="status"></p><button type="button" class="btn btn-ghost" id="closeReschedule">Close</button>';
    document.body.appendChild(modal);document.getElementById("closeReschedule").onclick=function(){modal.close();};modal.showModal();
    var content=document.getElementById("rescheduleContent"),feedback=document.getElementById("rescheduleFeedback"),sb;
    function rpc(name,params){return sb.rpc(name,params).then(function(res){if(res.error)throw res.error;return res.data;});}
    function failure(err){feedback.textContent="Not completed: "+(err.message||"Check connection and rollout configuration.");}
    function draw() {
      return sb.from("booking_reschedules").select("*").eq("booking_id",booking.id).maybeSingle().then(function(res){
        if(res.error)throw res.error;content.textContent="";
        var r=res.data;
        if(!r){
          if(booking.status!=="confirmed") { content.textContent="No reschedule history. Only confirmed bookings can receive an invitation; cancelled bookings cannot be restored through this action."; return; }
          var label=document.createElement("label"),reason=document.createElement("textarea"),button=document.createElement("button");
          reason.id="rescheduleInviteReason";reason.maxLength=380;reason.rows=4;label.htmlFor=reason.id;label.textContent="Venue reason (visible to the customer)";
          button.className="btn btn-dark";button.type="button";button.textContent="Create invitation & queue email";
          content.appendChild(label);content.appendChild(reason);content.appendChild(button);
          button.onclick=function(){if(reason.value.trim().length<5)return failure(new Error("Enter a reason of 5–380 characters."));button.disabled=true;
            rpc("admin_invite_reschedule",{p_booking_id:booking.id,p_reason:reason.value.trim()}).then(function(){return draw();}).then(function(){return send(sb,feedback);}).catch(failure).finally(function(){button.disabled=false;});};
          return;
        }
        var text=document.createElement("p");text.textContent="Status: "+r.state+" · Venue reason: "+r.reason;content.appendChild(text);
        var history=document.createElement("pre");history.className="reschedule-history";history.textContent="Original schedule: "+JSON.stringify(r.original,null,2)+"\nInvited: "+r.invited_at+" · Staff: "+r.invited_by+(r.proposal?"\nPlayer proposal: "+JSON.stringify(r.proposal,null,2)+"\nPlayer confirmed: "+r.player_confirmed_at:"")+(r.decided_at?"\nDecision: "+r.decided_at+" · Staff: "+r.decided_by+"\nReason: "+r.decision_reason:"");content.appendChild(history);
        var link=document.createElement("a");link.href=location.origin+"/reschedule?id="+encodeURIComponent(r.id);link.textContent="Customer invitation link (same booking account required)";link.target="_blank";link.rel="noopener";content.appendChild(link);
        var emailStatus=document.createElement("p");emailStatus.className="hint";emailStatus.textContent="Loading notification states…";content.appendChild(emailStatus);
        sb.from("reschedule_email_outbox").select("event,state").eq("reschedule_id",r.id).then(function(result){emailStatus.textContent=result.error?"Notification states unavailable.":"Notification states: "+(result.data||[]).map(function(job){return job.event+": "+job.state;}).join(" · ")+". Sent means transport accepted, not guaranteed inbox delivery. Failed/sending needs manual review; do not blindly resend.";});
        var process=document.createElement("button");process.type="button";process.className="btn btn-ghost";process.textContent="Process pending reschedule emails";content.appendChild(process);process.onclick=function(){process.disabled=true;send(sb,feedback).then(draw).catch(failure).finally(function(){process.disabled=false;});};
        if(r.state==='approved') {
          var water=document.createElement("section");water.className="water-claim-panel";
          var waterStatus=document.createElement("p");waterStatus.textContent="Loading complimentary water status…";water.appendChild(waterStatus);content.appendChild(water);
          sb.from("reschedule_water_events").select("*").eq("reschedule_id",r.id).order("marked_at",{ascending:false}).then(function(result){
            if(result.error){waterStatus.textContent="Water status unavailable—do not assume unclaimed. Refresh or contact the administrator.";return;}
            var events=result.data||[],given=events.length&&events[0].given;
            waterStatus.textContent="Complimentary water: "+(given?"Claimed":"Unclaimed")+" · 1 bottle per booking (not per player). Check in first, then record only after handing over the bottle at the replacement session.";
            var button=document.createElement("button");button.type="button";button.className="btn btn-dark";button.textContent=given?"Correct water record":"Mark water given";water.appendChild(button);
            button.onclick=function(){var reason=window.prompt(given?"Correction reason (5–380 characters). This records a correction; it does not delete the original claim. Only reset if the bottle was not actually given.":"Confirm you handed over one bottle. Enter a staff note (5–380 characters).");if(reason===null)return;if(reason.trim().length<5||reason.trim().length>380)return failure(new Error("Enter a reason of 5–380 characters."));button.disabled=true;
              rpc("admin_mark_reschedule_water",{p_id:r.id,p_given:!given,p_reason:reason.trim()}).then(function(){feedback.textContent="Water record saved. No payment, booking status or email was changed.";return draw();}).catch(function(err){failure(err);button.disabled=false;});};
            if(events.length){var log=document.createElement("details"),heading=document.createElement("summary");heading.textContent="Water claim history";log.appendChild(heading);events.forEach(function(event){var entry=document.createElement("p");entry.textContent=new Date(event.marked_at).toLocaleString("en-PH",{timeZone:"Asia/Manila"})+" PHT · "+(event.given?"Given":"Corrected to unclaimed")+" · Staff ID: "+event.marked_by+" · "+event.reason;log.appendChild(entry);});water.appendChild(log);}
          }).catch(function(){waterStatus.textContent="Water status unavailable. Do not assume unclaimed.";});
        }
        if(r.state==='proposed') {
          [true,false].forEach(function(approve){var button=document.createElement("button");button.type="button";button.className="btn "+(approve?"btn-lime":"btn-dark");button.textContent=approve?"Approve replacement schedule":"Decline proposal";content.appendChild(button);
            button.onclick=function(){var reason=window.prompt("Decision reason (5–380 characters). Approval moves the booking only if the slot is still available. The customer is not charged again.");if(reason===null)return;if(reason.trim().length<5||reason.trim().length>380)return failure(new Error("Enter a reason of 5–380 characters."));
              content.querySelectorAll("button").forEach(function(b){b.disabled=true;});
              rpc("admin_decide_reschedule",{p_id:r.id,p_approve:approve,p_reason:reason.trim()}).then(function(){return draw();}).then(function(){return send(sb,feedback);}).then(function(){document.getElementById("refreshBtn").click();}).catch(function(err){failure(err);draw().catch(failure);});};
          });
        }
      });
    }
    D.getSupabase().then(function(client){if(!client)throw new Error("Live admin connection required.");sb=client;return draw();}).catch(failure);
  }};
})();
