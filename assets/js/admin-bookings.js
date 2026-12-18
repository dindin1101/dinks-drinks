/* Dinks & Drinks — bookings dashboard (list, filters, status updates) */
(function () {
  "use strict";
  var D = window.DND, ADMIN = window.ADMIN;
  var $ = function (id) { return document.getElementById(id); };
  var allBookings = [], attendanceEvents = [], scheduleEdits = [], walkinsMap = {}, attendanceAvailable = false;
  function syncQueueTabs() {
    var selected = $("fStatus").value;
    document.querySelectorAll("[data-queue-status]").forEach(function (button) {
      var active = button.getAttribute("data-queue-status") === selected;
      button.setAttribute("aria-pressed", String(active));
      button.className = "btn btn-sm " + (active ? "btn-dark" : "btn-ghost");
    });
    $("queueStatusNotice").textContent = "Showing " + (selected || "all") + " bookings. Confirmed and cancelled bookings move to their matching tabs.";
  }
  function markAttendance(booking, status) {
    var reason = window.prompt("Attendance: " + status.replace(/_/g, " ") + ". Enter an observation or correction reason (5–380 characters). No slot will be released.");
    if (reason === null) return;
    if (reason.trim().length < 5 || reason.trim().length > 380) return ADMIN.toast("Enter a reason of 5–380 characters.");
    D.getSupabase().then(function (sb) {
      if (!sb) throw new Error("Live admin connection required.");
      return sb.rpc("admin_mark_attendance", { p_booking_id: booking.id, p_attendance: status, p_reason: reason.trim() });
    }).then(function (res) {
      if (res.error) throw res.error;
      return load();
    }).then(function () { ADMIN.toast("Attendance saved. Booking and payment status unchanged."); }).catch(function (err) { ADMIN.toast("Attendance not saved: " + (err.message || "Check connection and permissions.")); });
  }


  function slotText(b) {
    if (b.booking_type === "openplay") {
      return "Open Play " + D.hourShort(Number(b.start_hour)) + "–" + D.hourShort(Number(b.end_hour)) +
        " · " + (b.pax || "?") + " pax";
    }
    var byCourt = {};
    (b.slots || []).forEach(function (sl) {
      (byCourt[sl.court] = byCourt[sl.court] || []).push(Number(sl.hour));
    });
    var parts = [];
    Object.keys(byCourt).sort().forEach(function (c) {
      var hrs = byCourt[c].sort(function (a, bb) { return a - bb; });
      var ranges = [], start = hrs[0], prev = hrs[0];
      for (var i = 1; i <= hrs.length; i++) {
        if (hrs[i] === prev + 1) { prev = hrs[i]; continue; }
        ranges.push(D.hourShort(start) + "–" + D.hourShort(prev + 1));
        start = hrs[i]; prev = hrs[i];
      }
      parts.push("Court " + c + " " + ranges.join(", "));
    });
    return parts.length ? parts.join(" · ") :
      "Court " + (b.court_number || "?") + " " + D.hourShort(Number(b.start_hour)) + "–" + D.hourShort(Number(b.end_hour));
  }

  function applyFilters(list) {
    var fd = $("fDate").value, fs = $("fStatus").value, ft = $("fType").value,
      q = $("fSearch").value.trim().toLowerCase();
    return list.filter(function (b) {
      if (fd && b.date !== fd) return false;
      if (fs && b.status !== fs) return false;
      if (ft && b.booking_type !== ft) return false;
      if (q) {
        var hay = ((b.customer_name || "") + " " + (b.mobile || "") + " " + (b.booking_ref || "")).toLowerCase();
        if (hay.indexOf(q) === -1) return false;
      }
      return true;
    });
  }

  function renderStats() {
    var today = D.manilaDate(new Date());
    var active = allBookings.filter(function (b) { return b.status !== "cancelled"; });
    $("statToday").textContent = active.filter(function (b) { return b.date === today; }).length;
    $("statPending").textContent = active.filter(function (b) { return b.status === "pending" && b.date >= today; }).length;
    $("statUpcoming").textContent = active.filter(function (b) { return b.date >= today; }).length;
    var rev = allBookings
      .filter(function (b) { return b.status === "confirmed" && b.date === today; })
      .reduce(function (sum, b) { return sum + Number(b.total_amount || 0); }, 0);
    $("statRevenue").textContent = D.peso(rev);
  }

  function activeWalkinDate(today) {
    if ($("walkinDateInput") && $("walkinDateInput").value) return $("walkinDateInput").value;
    if ($("fDate") && $("fDate").value) return $("fDate").value;
    return today || D.manilaDate(new Date());
  }

  function renderOpenPlayBanner(today) {
    var banner = $("openPlayThresholdBanner");
    if (!banner) return;
    var targetDate = activeWalkinDate(today);
    var base = D.DEFAULT_SETTINGS || {};
    var cfg = D.settingsForDate ? D.settingsForDate(base, targetDate) : base;
    var minP = Number(cfg.openplay_min_players == null ? 6 : cfg.openplay_min_players);
    var cap = Number(cfg.openplay_capacity == null ? 24 : cfg.openplay_capacity);
    var openSpan = D.hourShort(cfg.open_hour == null ? 18 : cfg.open_hour) + "–" + D.hourShort(cfg.close_hour == null ? 24 : cfg.close_hour);
    var opRows = allBookings.filter(function (b) { return b.date === targetDate && b.booking_type === "openplay" && b.status !== "cancelled"; });
    var confirmedPax = opRows.filter(function (b) { return b.status === "confirmed"; }).reduce(function (s, b) { return s + Number(b.pax || 0); }, 0);
    var pendingPax = opRows.filter(function (b) { return b.status === "pending"; }).reduce(function (s, b) { return s + Number(b.pax || 0); }, 0);
    var walkinPax = Math.max(0, Number(walkinsMap[targetDate] || 0));
    var totalPax = confirmedPax + pendingPax + walkinPax;
    if (totalPax >= minP) {
      banner.textContent = "✅ Open Play (" + D.friendlyDate(targetDate) + " · " + openSpan + "): " + totalPax + "/" + cap + " total players (" + confirmedPax + " online confirmed, " + pendingPax + " pending + " + walkinPax + " walk-ins) — Minimum " + minP + " met!";
    } else {
      banner.textContent = "👥 Open Play (" + D.friendlyDate(targetDate) + " · " + openSpan + "): " + totalPax + "/" + minP + " min players (" + confirmedPax + " online confirmed, " + pendingPax + " pending + " + walkinPax + " walk-ins · ⏳ " + (minP - totalPax) + " more needed)";
    }
  }

  function renderList() {
    syncQueueTabs();
    var list = applyFilters(allBookings).sort(function (a, b) {
      if (a.date !== b.date) return a.date < b.date ? -1 : 1;
      return Number(a.start_hour) - Number(b.start_hour);
    });
    var box = $("bkList");
    box.innerHTML = "";
    $("bkEmpty").hidden = list.length > 0;
    var today = D.manilaDate(new Date());
    renderOpenPlayBanner(today);

    list.forEach(function (b) {
      var card = document.createElement("div");
      card.className = "bk-card" + (b.date === today ? " is-today" : "") + (b.status === "cancelled" ? " is-dead" : "");
      var payTxt = b.payment_method === "gcash"
        ? "📱 GCash" + (b.gcash_ref ? " · Ref: <strong>" + D.esc(b.gcash_ref) + "</strong>" : "")
        : "🧾 Over the Counter";
      var dayTag = b.date === today ? ' <span class="day-tag">TODAY</span>' : "";
      card.innerHTML =
        '<div class="bk-row-overview">' +
          '<div class="bk-overview-field"><span class="bk-field-label">Booking reference / Status</span><div><span class="bk-ref">' + D.esc(b.booking_ref) + '</span> <span class="status-pill st-' + D.esc(b.status) + '">' + D.esc(b.status) + '</span>' + dayTag + '</div></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Customer name</span><strong>' + D.esc(D.properName(b.customer_name)) + '</strong></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Play date</span><span>' + D.friendlyDate(b.date) + '</span></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Court &amp; time</span><span>' + D.esc(slotText(b)) + '</span></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Booking amount</span><strong>' + D.peso(b.total_amount) + '</strong>' + (b.status === 'pending' ? '<small>Payment awaiting review</small>' : '') + '</div></div>' +
        '<details class="bk-manage"><summary aria-label="Manage booking and view details">Click to manage booking</summary><div class="bk-main">' +
          '<span class="bk-ref">' + D.esc(b.booking_ref) + "</span> " +
          '<span class="status-pill st-' + D.esc(b.status) + '">' + D.esc(b.status) + "</span>" + dayTag + "<br>" +
          (b.public_nickname ? "Public nickname: " + D.esc(D.properName(b.public_nickname)) + "<br>" : "") +
          "<strong>" + D.esc(D.properName(b.customer_name)) + "</strong>" + (b.mobile ? " · 📱 " + D.esc(b.mobile) : "") + "<br>" +
          (b.booking_type === "court" ? "🏟️ " : "👥 ") + D.esc(slotText(b)) + "<br>" +
          "📅 " + D.friendlyDate(b.date) + "<br>" +
          "🏓 Paddles: " + (b.rent_paddle ? "Yes ×" + b.paddle_qty + " (" + D.peso(b.paddle_amount) + ")" : "No") + "<br>" +
          (b.with_breakfast ? "🍳 Breakfast (5–8 AM): Yes ×" + b.breakfast_qty + " (" + D.peso(b.breakfast_amount) + ")<br>" : "") +
          payTxt + " · 💰 <strong>" + D.peso(b.total_amount) + "</strong>" +
          (b.payment_reported_at ? "<br>🕒 Payment time (customer-entered): " + D.esc(new Date(b.payment_reported_at).toLocaleString("en-PH", { timeZone: "Asia/Manila" })) + " PHT · Verify against receipt" : "") +
          (b.cancellation_reason ? "<br>Reason: " + D.esc(b.cancellation_reason) : "") +
          (b.notes ? "<br>📝 " + D.esc(b.notes) : "") +
        "</div>" +
        '<div class="bk-actions"></div></details>';
      var act = card.querySelector(".bk-actions");
      function addBtn(label, cls, fn) {
        var btn = document.createElement("button");
        btn.type = "button";
        btn.className = "btn btn-sm " + cls;
        btn.textContent = label;
        btn.addEventListener("click", fn);
        act.appendChild(btn);
      }
      var events = attendanceEvents.filter(function (event) { return event.booking_id === b.id; });
      var attendance = document.createElement("p");
      attendance.className = "hint";
      attendance.textContent = attendanceAvailable ? "Attendance: " + (events.length ? events[0].attendance.replace(/_/g, " ") : "Not checked") : "Attendance unavailable—refresh or contact the administrator. Do not assume absent.";
      act.appendChild(attendance);
      if (b.status === "confirmed" && attendanceAvailable) {
        addBtn("Mark checked in", "btn-lime", function () { markAttendance(b, "checked_in"); });
        addBtn("Mark no-show", "btn-dark", function () { markAttendance(b, "no_show"); });
        if (events.length) addBtn("Correct attendance", "btn-ghost", function () { markAttendance(b, "not_checked"); });
      }
      if (events.length) {
        var history = document.createElement("details"), heading = document.createElement("summary");
        heading.textContent = "Attendance history (" + events.length + ")"; history.appendChild(heading);
        events.forEach(function (event) {
          var entry = document.createElement("p");
          entry.textContent = new Date(event.marked_at).toLocaleString("en-PH", { timeZone: "Asia/Manila" }) + " PHT · " + event.attendance.replace(/_/g, " ") + " · Staff ID: " + event.marked_by + " · " + event.reason;
          history.appendChild(entry);
        });
        act.appendChild(history);
      }
      var edits = scheduleEdits.filter(function (ed) { return ed.booking_id === b.id; });
      if (edits.length) {
        var edHist = document.createElement("details"), edHead = document.createElement("summary");
        edHead.textContent = "Schedule edit history (" + edits.length + ")"; edHist.appendChild(edHead);
        edits.forEach(function (ed) {
          var entry = document.createElement("p");
          var prev = ed.previous_schedule || {}, nxt = ed.new_schedule || {};
          entry.textContent = new Date(ed.edited_at).toLocaleString("en-PH", { timeZone: "Asia/Manila" }) + " PHT · " +
            (ed.edited_email || ed.edited_by) + " · " + (prev.date || "") + " (" + D.hourShort(Number(prev.start_hour || 0)) + "–" + D.hourShort(Number(prev.end_hour || 0)) + ") → " +
            (nxt.date || "") + " (" + D.hourShort(Number(nxt.start_hour || 0)) + "–" + D.hourShort(Number(nxt.end_hour || 0)) + ") · " + ed.reason;
          edHist.appendChild(entry);
        });
        act.appendChild(edHist);
      }
      if (b.status === "cancelled") {
        var cancelledNote = document.createElement("p"); cancelledNote.className = "hint";
        cancelledNote.textContent = "Cancelled booking—original record retained. Do not reconfirm without checking availability.";
        act.appendChild(cancelledNote);
      }
      if (b.status === "confirmed") {
        addBtn("✏️ Edit schedule / time", "btn-lime", function () { openScheduleEditor(b); });
      }
      if ((b.status === "confirmed" || b.status === "cancelled") && b.booker_id && window.DND_RESCHEDULES) addBtn("Reschedule due to unforeseen event / history", "btn-dark", function () { window.DND_RESCHEDULES.open(b); });
      if (b.status === "pending") addBtn("✅ Confirm", "btn-lime", function () { if (window.confirm(b.payment_method === "counter" ? "Confirm this Over-the-Counter (Cash) booking? Confirming counts this amount in Cash Revenue." : "Confirm only after checking actual payment received in GCash, the amount and reference—not just the uploaded image. Continue?")) setStatus(b.id, "confirmed"); });
      if (b.payment_method === "counter" && b.status !== "cancelled") {
        addBtn("🚫 OTC No-Show (Release Slot)", "btn-dark", function () {
          if (!window.confirm("Mark this OTC (Over the Counter) booking as No-Show / Unpaid and release the slot?\n\n• Removes unpaid amount from Confirmed Revenue\n• Reopens the court / Open Play slot\n• Keeps record in Cancelled history")) return;
          var reason = "OTC / Over-the-Counter No-Show — Player did not arrive or pay at the counter. Slot released.";
          D.getSupabase().then(function (sb) {
            if (sb && b.status === "confirmed") {
              return sb.rpc("admin_mark_attendance", { p_booking_id: b.id, p_attendance: "no_show", p_reason: "OTC player did not arrive" }).catch(function () {});
            }
          }).then(function () {
            setStatus(b.id, "cancelled", reason);
          });
        });
      }
      if (b.status !== "cancelled") addBtn(b.status === "pending" ? "❌ Reject" : "❌ Cancel", "btn-dark", function () {
        openRejection(b);
      });
      if (b.payment_proof_path) addBtn("🧾 View receipt", "btn-dark", function () {
        D.getSupabase().then(function (sb) {
          if (!sb) throw new Error("Receipt unavailable in demo mode.");
          return sb.storage.from("payment-proofs").createSignedUrl(b.payment_proof_path, 60);
        }).then(function (res) {
          if (res.error || !res.data) throw new Error("Could not open receipt.");
          // Show a private preview and link; delayed popups are often blocked on phones.
          var link = document.createElement("a");
          link.href = res.data.signedUrl; link.target = "_blank"; link.rel = "noopener noreferrer";
          link.textContent = "Open receipt in a new tab";
          var old = act.querySelector(".receipt-preview");
          if (old) old.remove();
          var preview = document.createElement("div");
          preview.className = "receipt-preview";
          var image = document.createElement("img");
          image.alt = "Private payment receipt";
          image.src = res.data.signedUrl;
          image.onerror = function () { image.hidden = true; ADMIN.toast("Receipt image could not load or the link expired. Tap View receipt again. If it still fails, check Storage → payment-proofs."); };
          preview.appendChild(image);
          preview.appendChild(link);
          act.appendChild(preview);
        }).catch(function () { ADMIN.toast("Could not load receipt. Sign in with an approved Google admin; check Storage → payment-proofs and the booking payment_proof_path."); });
      });
      box.appendChild(card);
    });
    renderStats();
  }

  function openScheduleEditor(booking) {
    var existing = $("adminEditScheduleDialog");
    if (existing) existing.remove();
    var requiredHours = booking.booking_type === "court" ? Math.max(1, (booking.slots && booking.slots.length) || (Number(booking.end_hour) - Number(booking.start_hour))) : 0;
    var today = D.manilaDate(new Date());
    var chosenDate = booking.date >= today ? booking.date : today;
    var selectedMap = {};
    if (booking.booking_type === "court" && chosenDate === booking.date && Array.isArray(booking.slots)) {
      booking.slots.forEach(function (sl) { selectedMap[sl.court + "-" + sl.hour] = true; });
    }
    var modal = document.createElement("dialog");
    modal.id = "adminEditScheduleDialog";
    modal.className = "booking-notice";
    modal.style.maxWidth = "680px";
    modal.style.width = "min(94vw, 680px)";
    modal.setAttribute("aria-labelledby", "editSchedTitle");
    modal.innerHTML =
      '<h2 id="editSchedTitle">✏️ Edit confirmed booking schedule</h2>' +
      '<p class="hint"><strong>' + D.esc(booking.booking_ref) + '</strong> · ' + D.esc(D.properName(booking.customer_name)) + '<br>' +
      'Current: <strong>' + D.friendlyDate(booking.date) + ' · ' + D.esc(slotText(booking)) + '</strong> (' + D.peso(booking.total_amount) + ')</p>' +
      (booking.booking_type === "court"
        ? '<p class="hint">Select <strong>' + requiredHours + ' hour-slot' + (requiredHours > 1 ? 's' : '') + '</strong> on the target date so the verified paid duration stays matched.</p>'
        : '<p class="hint">Move this Open Play booking (' + Number(booking.pax || 1) + ' pax) to another available Open Play date.</p>') +
      '<div class="field"><label for="editSchedDate">Target play date</label><input type="date" id="editSchedDate"></div>' +
      '<div id="editSchedPicker" style="max-height:300px;overflow:auto;margin:10px 0"></div>' +
      '<p id="editSchedCounter" class="hint"></p>' +
      '<div class="field"><label for="editSchedReason">Admin reason / note (required, 3–380 chars)</label>' +
      '<input type="text" id="editSchedReason" maxlength="380" placeholder="e.g. Player requested later evening time"></div>' +
      '<p id="editSchedError" class="form-error" hidden></p>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:12px">' +
      '<button type="button" id="editSchedSave" class="btn btn-lime">💾 Save new schedule</button>' +
      '<button type="button" id="editSchedCancel" class="btn btn-ghost">Cancel</button></div>';
    document.body.appendChild(modal);
    var dateInp = $("editSchedDate"), picker = $("editSchedPicker"), counter = $("editSchedCounter"), errBox = $("editSchedError");
    dateInp.min = today;
    dateInp.value = chosenDate;
    var baseSettings = D.DEFAULT_SETTINGS;
    var activeOpenSession = null;

    function renderEditorSlots() {
      errBox.hidden = true;
      picker.innerHTML = '<p class="hint">⏳ Loading date availability…</p>';
      var d = dateInp.value;
      var s = D.settingsForDate(baseSettings, d);
      return Promise.all([
        D.fetchAvailability(d, s),
        D.fetchBlocks ? D.fetchBlocks(d) : Promise.resolve([])
      ]).then(function (res) {
        var dayRows = res[0] || [], blocks = res[1] || [];
        if (booking.booking_type === "openplay") {
          var sessions = D.adjustSessionsForBlocks ? D.adjustSessionsForBlocks(s.openplay_sessions, blocks) : s.openplay_sessions;
          if (!sessions.length) {
            activeOpenSession = null;
            picker.innerHTML = '<p class="form-error">Open Play is closed / blocked on ' + D.friendlyDate(d) + '.</p>';
            counter.textContent = "";
            return;
          }
          var sess = sessions[0];
          var taken = 0;
          dayRows.forEach(function (r) {
            if (r.booking_type === "openplay" && Number(r.start_hour) === Number(sess.start_hour)) taken += Number(r.pax || 0);
          });
          if (d === booking.date && Number(booking.start_hour) === Number(sess.start_hour)) taken = Math.max(0, taken - Number(booking.pax || 0));
          var left = Math.max(0, Number(s.openplay_capacity) - taken);
          activeOpenSession = left >= Number(booking.pax || 1) ? sess : null;
          picker.innerHTML = '<div class="panel" style="padding:12px"><strong>Open Play · ' + D.hourLabel(sess.start_hour) + ' – ' + D.hourLabel(sess.end_hour) + '</strong><br>' +
            '<span class="hint">' + left + ' slot(s) available · Moving ' + Number(booking.pax || 1) + ' pax</span></div>';
          counter.textContent = activeOpenSession ? "✅ Capacity available on " + D.friendlyDate(d) + "." : "⚠️ Not enough Open Play capacity on this date.";
          return;
        }

        var bookedSet = {};
        var ownSet = {};
        if (d === booking.date && Array.isArray(booking.slots)) {
          booking.slots.forEach(function (sl) { ownSet[sl.court + "-" + sl.hour] = true; });
        }
        dayRows.forEach(function (r) {
          if (r.booking_type !== "court") return;
          (r.slots || []).forEach(function (sl) {
            var k = sl.court + "-" + sl.hour;
            if (!ownSet[k]) bookedSet[k] = true;
          });
        });

        var displayCourts = Math.max(3, Number(s.courts));
        var grid = document.createElement("div");
        grid.className = "slot-grid";
        grid.style.gridTemplateColumns = "82px repeat(" + displayCourts + ", minmax(0, 1fr))";
        var html = "<div></div>";
        for (var c = 1; c <= displayCourts; c++) html += '<div class="slot-head">Court ' + c + (c > s.courts ? "<small>Unavailable</small>" : "") + "</div>";
        for (var h = s.court_open_hour; h + 1 <= s.court_close_hour; h++) {
          html += '<div class="slot-time">' + D.hourShort(h) + "–" + D.hourShort(h + 1) + "</div>";
          for (var cc = 1; cc <= displayCourts; cc++) {
            var key = cc + "-" + h;
            var blk = D.slotBlockLabel && D.slotBlockLabel(blocks, "court", cc, h);
            var cls = "slot-btn", label = "Open", dis = "";
            if (cc > s.courts) { cls += " is-coming-soon"; label = "Unavailable"; dis = " disabled"; }
            else if (blk) { cls += " is-closed"; label = D.esc(blk); dis = " disabled"; }
            else if (D.rentalBlocked(s, cc, h)) { cls += " is-openplay"; label = "Open Play"; dis = " disabled"; }
            else if (bookedSet[key]) { cls += " is-booked"; label = "Booked"; dis = " disabled"; }
            else if (selectedMap[key]) { cls += " is-selected"; label = "✓ Selected"; }
            else if (ownSet[key]) { label = "Current"; }
            html += '<button type="button" class="' + cls + '" data-key="' + key + '"' + dis + ">" + label + "</button>";
          }
        }
        grid.innerHTML = html;
        picker.innerHTML = "";
        picker.appendChild(grid);
        function updateCount() {
          var cnt = Object.keys(selectedMap).length;
          counter.textContent = "Selected " + cnt + " of " + requiredHours + " required hour-slot(s).";
        }
        updateCount();
        grid.querySelectorAll(".slot-btn:not(:disabled)").forEach(function (btn) {
          btn.addEventListener("click", function () {
            var k = btn.dataset.key;
            if (selectedMap[k]) {
              delete selectedMap[k];
            } else {
              if (requiredHours === 1) selectedMap = {};
              else if (Object.keys(selectedMap).length >= requiredHours) {
                ADMIN.toast("Unselect a slot first (" + requiredHours + " hour-slots required).");
                return;
              }
              selectedMap[k] = true;
            }
            renderEditorSlots();
          });
        });
      }).catch(function (e) {
        picker.textContent = "Could not load availability: " + (e.message || "Error");
      });
    }

    dateInp.addEventListener("change", function () {
      selectedMap = {};
      if (booking.booking_type === "court" && dateInp.value === booking.date && Array.isArray(booking.slots)) {
        booking.slots.forEach(function (sl) { selectedMap[sl.court + "-" + sl.hour] = true; });
      }
      renderEditorSlots();
    });
    $("editSchedCancel").addEventListener("click", function () { modal.close(); });
    $("editSchedSave").addEventListener("click", function () {
      errBox.hidden = true;
      var targetDate = dateInp.value;
      var reason = $("editSchedReason").value.trim();
      if (reason.length < 3 || reason.length > 380) {
        errBox.hidden = false; errBox.textContent = "Enter a reason / note (3–380 characters)."; return;
      }
      var slotsPayload = [], pStart = 0, pEnd = 0;
      if (booking.booking_type === "court") {
        slotsPayload = Object.keys(selectedMap).map(function (k) {
          var p = k.split("-"); return { court: Number(p[0]), hour: Number(p[1]) };
        }).sort(function (a, b) { return a.court - b.court || a.hour - b.hour; });
        if (slotsPayload.length !== requiredHours) {
          errBox.hidden = false; errBox.textContent = "Select exactly " + requiredHours + " hour-slot(s) before saving."; return;
        }
        pStart = Math.min.apply(null, slotsPayload.map(function (x) { return x.hour; }));
        pEnd = Math.max.apply(null, slotsPayload.map(function (x) { return x.hour; })) + 1;
      } else {
        if (!activeOpenSession) {
          errBox.hidden = false; errBox.textContent = "Open Play is unavailable or full on that date."; return;
        }
        pStart = activeOpenSession.start_hour;
        pEnd = activeOpenSession.end_hour;
      }
      var saveBtn = $("editSchedSave");
      saveBtn.disabled = true;
      D.getSupabase().then(function (sb) {
        if (!sb) throw new Error("Live Supabase connection required.");
        return sb.rpc("admin_edit_booking_schedule", {
          p_booking_id: booking.id,
          p_date: targetDate,
          p_slots: slotsPayload,
          p_start: pStart,
          p_end: pEnd,
          p_reason: reason
        });
      }).then(function (res) {
        if (res.error) throw res.error;
        modal.close();
        ADMIN.toast("✅ Schedule updated for " + booking.booking_ref + "!");
        return load();
      }).catch(function (err) {
        saveBtn.disabled = false;
        errBox.hidden = false;
        errBox.textContent = "Could not update schedule: " + (err.message || "Check slot availability and blocks.");
      });
    });

    if (typeof modal.showModal === "function") modal.showModal();
    else modal.setAttribute("open", "");
    D.loadSettings().then(function (st) { baseSettings = st; return renderEditorSlots(); });
  }

  function openRejection(booking) {
    var existing = $("rejectionDialog");
    if (existing) existing.remove();
    var modal = document.createElement("dialog");
    modal.id = "rejectionDialog"; modal.className = "booking-notice";
    modal.setAttribute("aria-labelledby", "rejectionTitle");
    modal.innerHTML = '<h2 id="rejectionTitle">Reject / cancel booking</h2><p id="rejectionReference"></p>' +
      '<div class="field"><label for="rejectionChoice">Rejection reason</label><select id="rejectionChoice"><option value="proof">Missing / unreadable proof of payment</option><option value="noshow">OTC / Cash No-Show — Player did not arrive (unpaid)</option><option value="taken">Time slot unavailable</option><option value="other">Other reason</option></select></div>' +
      '<div class="field"><label for="rejectionText">Customer-visible explanation</label><textarea id="rejectionText" rows="5" maxlength="380"></textarea></div>' +
      '<p class="hint">If you have already paid, please contact our team before making another payment.</p>' +
      '<p class="hint">Releases this booking. At most 2 email jobs per reference; if the limit is used, contact the customer directly.</p>' +
      '<button type="button" id="rejectionSave" class="btn btn-dark">Save rejection / cancellation</button><button type="button" id="rejectionBack" class="btn btn-ghost">Go back</button>';
    document.body.appendChild(modal);
    $("rejectionReference").textContent = booking.booking_ref;
    var reasons = {
      proof: "We could not verify your proof of payment. Please contact our team with a clear GCash receipt showing the amount and reference number.",
      noshow: "OTC / Over-the-Counter No-Show — Player did not arrive or pay at the counter. Slot released.",
      taken: "Your requested time slot is unavailable. Please contact our team if you have already paid before choosing or paying for another slot.", other: ""
    };
    if (booking.payment_method === "counter") $("rejectionChoice").value = "noshow";
    function fill() { $("rejectionText").value = reasons[$("rejectionChoice").value]; }
    fill(); $("rejectionChoice").addEventListener("change", fill);
    $("rejectionBack").addEventListener("click", function () { modal.close(); });
    $("rejectionSave").addEventListener("click", function () {
      var reason = $("rejectionText").value.trim();
      if (reason.length < 5 || reason.length > 380) { ADMIN.toast("Enter an explanation of 5–380 characters."); return; }
      reason += "\n\nIf you have already paid, please contact our team before making another payment.";
      modal.close(); setStatus(booking.id, "cancelled", reason);
    });
    modal.showModal();
  }

  function setStatus(id, status, reason) {
    D.adminUpdateStatus(id, status, reason).then(function (res) {
      if (!res.ok) { ADMIN.toast("⚠️ Failed to update. Check connection / login."); return; }
      allBookings = allBookings.map(function (b) {
        if (b.id === id) { b.status = status; if (status === "cancelled") b.cancellation_reason = reason; }
        return b;
      });
      renderList();
      ADMIN.toast("✅ Booking marked " + status + ".");
    });
  }

  function load() {
    $("bkList").innerHTML = '<p class="hint">⏳ Loading bookings…</p>';
    // Demo mode: make sure the sample bookings exist so the dashboard isn't empty.
    var ready = Promise.resolve();
    if (!D.HAS_SUPABASE) {
      var st = D.DEFAULT_SETTINGS;
      ready = Promise.all([-21, -14, -7, -1, 0, 1, 2, 3].map(function (i) {
        var d = new Date(); d.setDate(d.getDate() + i);
        return D.fetchAvailability(D.isoDate(d), st);
      }));
    }
    return ready.then(function () { return D.adminListBookings(); }).then(function (list) {
      allBookings = list || [];
      return D.getSupabase().then(function (sb) {
        if (!sb) {
          attendanceAvailable = false;
          scheduleEdits = [];
          try { walkinsMap = JSON.parse(localStorage.getItem("dnd_demo_walkins_v1") || "{}"); } catch (e) { walkinsMap = {}; }
          return;
        }
        return Promise.all([
          sb.from("booking_attendance_events").select("*").order("marked_at", { ascending: false }).limit(5000),
          sb.from("booking_schedule_edits").select("*").order("edited_at", { ascending: false }).limit(2000),
          sb.from("openplay_walkins").select("*").limit(500)
        ]).then(function (results) {
          var res = results[0];
          attendanceAvailable = !res.error;
          attendanceEvents = res.error ? [] : (res.data || []);
          scheduleEdits = results[1] && !results[1].error ? (results[1].data || []) : [];
          walkinsMap = {};
          if (results[2] && !results[2].error && Array.isArray(results[2].data)) {
            results[2].data.forEach(function (w) { walkinsMap[w.date] = Number(w.walkin_pax || 0); });
          }
          if ($("walkinPaxInput")) $("walkinPaxInput").value = String(Math.max(0, Number(walkinsMap[activeWalkinDate()] || 0)));
        });
      }).catch(function () { attendanceAvailable = false; attendanceEvents = []; scheduleEdits = []; walkinsMap = {}; }).then(renderList);
    }).catch(function (err) {
      console.error(err);
      $("bkEmpty").hidden = true;
      var errorBox = document.createElement("p");
      errorBox.className = "form-error";
      errorBox.setAttribute("role", "alert");
      errorBox.textContent = "Could not display bookings. Refresh and check your admin sign-in/connection. Do not rerun the complete database schema. Details: " + (err.message || "Unknown display error");
      $("bkList").innerHTML = "";
      $("bkList").appendChild(errorBox);
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    ADMIN.requireLogin(function (user) {
      ADMIN.initShell({ active: "dashboard" }, user);
      $("dashView").hidden = false;
      var todayInit = D.manilaDate(new Date());
      if ($("walkinDateInput")) $("walkinDateInput").value = todayInit;
      function syncWalkinInput() {
        var d = activeWalkinDate();
        if ($("walkinPaxInput")) $("walkinPaxInput").value = String(Math.max(0, Number(walkinsMap[d] || 0)));
        renderOpenPlayBanner(D.manilaDate(new Date()));
      }
      if ($("walkinDateInput")) $("walkinDateInput").addEventListener("change", syncWalkinInput);
      if ($("walkinMinus")) $("walkinMinus").addEventListener("click", function () {
        var v = Math.max(0, (Number($("walkinPaxInput").value) || 0) - 1);
        $("walkinPaxInput").value = String(v);
      });
      if ($("walkinPlus")) $("walkinPlus").addEventListener("click", function () {
        var v = Math.min(24, (Number($("walkinPaxInput").value) || 0) + 1);
        $("walkinPaxInput").value = String(v);
      });
      if ($("saveWalkinBtn")) $("saveWalkinBtn").addEventListener("click", function () {
        var btn = $("saveWalkinBtn");
        var d = activeWalkinDate();
        var n = Math.max(0, Math.min(24, Math.floor(Number($("walkinPaxInput").value) || 0)));
        $("walkinPaxInput").value = String(n);
        btn.disabled = true;
        D.getSupabase().then(function (sb) {
          if (!sb) {
            walkinsMap[d] = n;
            localStorage.setItem("dnd_demo_walkins_v1", JSON.stringify(walkinsMap));
            renderOpenPlayBanner(D.manilaDate(new Date()));
            ADMIN.toast("🚶 Walk-in count updated!");
            return;
          }
          return sb.rpc("admin_set_openplay_walkins", { p_date: d, p_walkin_pax: n, p_note: "" }).then(function (res) {
            if (res.error) throw res.error;
            walkinsMap[d] = n;
            renderOpenPlayBanner(D.manilaDate(new Date()));
            var info = res.data || {};
            ADMIN.toast("🚶 Walk-ins saved: " + (info.total_pax != null ? info.total_pax : n) + "/" + (info.min_players || 6) + " min players!");
          });
        }).catch(function (err) {
          var m = String((err && err.message) || "");
          if (m.indexOf("EXCEEDS_OPENPLAY_CAPACITY") >= 0) ADMIN.toast("⚠️ Walk-ins + online bookings exceed max Open Play capacity (24).");
          else ADMIN.toast("⚠️ Could not save walk-ins: " + (m || "Check connection."));
        }).finally(function () { btn.disabled = false; });
      });
      ["fDate", "fStatus", "fType"].forEach(function (id) { $(id).addEventListener("change", function () {
        if (id === "fDate" && $("fDate").value && $("walkinDateInput")) {
          $("walkinDateInput").value = $("fDate").value;
          syncWalkinInput();
        }
        renderList();
      }); });
      document.querySelectorAll("[data-queue-status]").forEach(function (button) {
        button.addEventListener("click", function () { $("fStatus").value = button.getAttribute("data-queue-status"); renderList(); });
      });
      $("fSearch").addEventListener("input", renderList);
      $("clearFilters").addEventListener("click", function () {
        $("fDate").value = ""; $("fStatus").value = ""; $("fType").value = ""; $("fSearch").value = "";
        renderList();
      });
      $("refreshBtn").addEventListener("click", function () {
        load().then(function () { ADMIN.toast("🔄 Bookings refreshed."); });
      });
      $("retryEmails").addEventListener("click", function () {
        var btn = this;
        if (!user.sb) return ADMIN.toast("Email sending is disabled in demo mode.");
        btn.disabled = true;
        user.sb.functions.invoke("send-booking-emails").then(function (res) {
          ADMIN.toast(res.error ? "Could not process queue. Check email setup." : "Queue check finished; this does not guarantee inbox delivery.");
        }).catch(function () { ADMIN.toast("Could not connect to email service."); }).finally(function () { btn.disabled = false; });
      });
      load();
    });
  });
})();
