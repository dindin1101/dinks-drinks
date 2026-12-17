/* Dinks & Drinks — Admin Booking Override: Book a Player + Schedule & Court Blocks */
(function () {
  "use strict";
  var D = window.DND, ADMIN = window.ADMIN;
  var $ = function (id) { return document.getElementById(id); };
  var allBlocks = [];
  var baseSettings = null;
  var dayBookings = [];
  var dayWalkins = 0;
  var modalConfirmHandler = null;
  var fallbackBackdrop = null;

  var scopeNames = {
    all: "🏟️ All Courts & Open Play (Entire Venue)",
    court_1: "🏟️ Court 1 only",
    court_2: "👥 Court 2 / Open Play",
    openplay: "👥 Court 2 / Open Play",
    court_3: "🏟️ Court 3 only"
  };

  function hourEndLabel(eh) {
    return Number(eh) === 24 ? "12:00 AM (Midnight)" : D.hourLabel(Number(eh));
  }

  function closeOverrideModal() {
    var dlg = $("overrideModal");
    modalConfirmHandler = null;
    if (!dlg) return;
    if (typeof dlg.close === "function" && dlg.open) {
      dlg.close();
    } else {
      dlg.removeAttribute("open");
      dlg.hidden = true;
    }
    if (fallbackBackdrop && fallbackBackdrop.parentNode) {
      fallbackBackdrop.parentNode.removeChild(fallbackBackdrop);
      fallbackBackdrop = null;
    }
  }

  function openOverrideModal(opts) {
    var dlg = $("overrideModal");
    if (!dlg) return;
    $("overrideModalTitle").textContent = opts.title || "";
    $("overrideModalDesc").textContent = opts.message || "";

    var details = $("overrideModalDetails");
    details.innerHTML = "";
    if (opts.lines && opts.lines.length > 0) {
      details.hidden = false;
      opts.lines.forEach(function (line) {
        var row = document.createElement("div");
        row.style.marginBottom = "6px";
        if (line.label) {
          var b = document.createElement("strong");
          b.textContent = line.label + ": ";
          row.appendChild(b);
          var sp = document.createElement("span");
          sp.textContent = line.value || "";
          row.appendChild(sp);
        } else {
          row.textContent = line.text || "";
        }
        details.appendChild(row);
      });
    } else {
      details.hidden = true;
    }

    var hint = $("overrideModalHint");
    if (opts.hint) {
      hint.hidden = false;
      hint.textContent = opts.hint;
    } else {
      hint.hidden = true;
      hint.textContent = "";
    }

    var confirmBtn = $("overrideModalConfirm");
    var cancelBtn = $("overrideModalCancel");
    if (opts.onConfirm) {
      modalConfirmHandler = opts.onConfirm;
      confirmBtn.hidden = false;
      confirmBtn.disabled = false;
      confirmBtn.textContent = opts.confirmLabel || "Yes, Confirm";
      confirmBtn.className = opts.confirmClass || "btn btn-lime";
      cancelBtn.textContent = opts.cancelLabel || "Cancel";
      cancelBtn.className = "btn btn-ghost";
    } else {
      modalConfirmHandler = null;
      confirmBtn.hidden = true;
      cancelBtn.textContent = opts.cancelLabel || "OK, Got It";
      cancelBtn.className = "btn btn-dark";
    }

    dlg.hidden = false;
    if (typeof dlg.showModal === "function") {
      if (!dlg.open) dlg.showModal();
    } else {
      dlg.setAttribute("open", "");
      if (!fallbackBackdrop) {
        fallbackBackdrop = document.createElement("div");
        fallbackBackdrop.className = "booking-notice-backdrop";
        fallbackBackdrop.addEventListener("click", closeOverrideModal);
        document.body.appendChild(fallbackBackdrop);
      }
      dlg.style.zIndex = "10001";
    }
    (opts.onConfirm ? confirmBtn : cancelBtn).focus();
  }

  /* ======================================================================
     MODE SWITCHER: TAB A (Book a Player) vs TAB B (Block Court / Venue)
     ====================================================================== */
  function setOverrideMode(mode) {
    var isPlayer = mode === "player";
    if ($("tabModePlayer")) {
      $("tabModePlayer").classList.toggle("is-active", isPlayer);
      $("tabModePlayer").setAttribute("aria-selected", isPlayer ? "true" : "false");
    }
    if ($("tabModeBlock")) {
      $("tabModeBlock").classList.toggle("is-active", !isPlayer);
      $("tabModeBlock").setAttribute("aria-selected", !isPlayer ? "true" : "false");
    }
    if ($("playerOverridePanel")) $("playerOverridePanel").hidden = !isPlayer;
    if ($("blockOverridePanel")) $("blockOverridePanel").hidden = isPlayer;
  }

  /* ======================================================================
     PANEL A: ADMIN BOOK A PLAYER
     ====================================================================== */
  function getDateCfg() {
    var d = ($("admBookDate") && $("admBookDate").value) || D.manilaDate(new Date());
    return D.settingsForDate(baseSettings || D.DEFAULT_SETTINGS, d);
  }

  function populatePlayerHours() {
    var s = getDateCfg();
    var court = Number(($("admCourtNum") && $("admCourtNum").value) || 1);
    var openH = Number(s.court_open_hour == null ? 5 : s.court_open_hour);
    var closeH = Number(s.court_close_hour == null ? 24 : s.court_close_hour);
    if (court === 2 && !s.promo_active) {
      closeH = Number(s.open_hour == null ? 18 : s.open_hour);
    }
    var startSel = $("admStartHour"), endSel = $("admEndHour");
    if (!startSel || !endSel) return;
    var prevS = Number(startSel.value);
    var prevE = Number(endSel.value);
    startSel.innerHTML = "";
    endSel.innerHTML = "";
    for (var h = openH; h < closeH; h++) {
      var o1 = document.createElement("option");
      o1.value = String(h);
      o1.textContent = D.hourLabel(h);
      startSel.appendChild(o1);
    }
    for (var eh = openH + 1; eh <= closeH; eh++) {
      var o2 = document.createElement("option");
      o2.value = String(eh);
      o2.textContent = hourEndLabel(eh);
      endSel.appendChild(o2);
    }
    var defS = (prevS >= openH && prevS < closeH) ? prevS : Math.min(Math.max(openH, 17), closeH - 1);
    var defE = (prevE > defS && prevE <= closeH) ? prevE : Math.min(defS + 1, closeH);
    startSel.value = String(defS);
    endSel.value = String(defE);
  }

  function refreshPlayerDayAvailability() {
    var d = ($("admBookDate") && $("admBookDate").value) || D.manilaDate(new Date());
    var s = getDateCfg();
    return Promise.all([
      D.fetchAvailability(d, s),
      D.fetchWalkins ? D.fetchWalkins(d) : Promise.resolve(0)
    ]).then(function (res) {
      dayBookings = res[0] || [];
      dayWalkins = Math.max(0, Number(res[1] || 0));
      updatePlayerPreview();
    }).catch(function () {
      dayBookings = [];
      dayWalkins = 0;
      updatePlayerPreview();
    });
  }

  function computeAdminBookingPreview() {
    var s = getDateCfg();
    var bType = ($("admBookType") && $("admBookType").value) || "court";
    var court = Number(($("admCourtNum") && $("admCourtNum").value) || 1);
    var sh = Number(($("admStartHour") && $("admStartHour").value) || 17);
    var eh = Number(($("admEndHour") && $("admEndHour").value) || 18);
    var openPax = Math.max(1, Math.floor(Number(($("admOpenPax") && $("admOpenPax").value) || 1)));
    var paddleQty = Math.max(0, Math.floor(Number(($("admPaddleQty") && $("admPaddleQty").value) || 0)));
    var breakfastQty = Math.max(0, Math.floor(Number(($("admBreakfastQty") && $("admBreakfastQty").value) || 0)));
    var payMode = ($("admPayMode") && $("admPayMode").value) || "counter";
    var bRate = Number(s.breakfast_rate == null ? 150 : s.breakfast_rate);

    var slots = [];
    var units = 0;
    var baseAmt = 0;
    if (bType === "court") {
      for (var h = sh; h < eh; h++) slots.push({ court: court, hour: h });
      units = slots.length;
      baseAmt = units * Number(s.court_rate);
    } else {
      var sess = (s.openplay_sessions && s.openplay_sessions[0]) || { start_hour: 18, end_hour: 24 };
      sh = sess.start_hour;
      eh = sess.end_hour;
      units = eh - sh;
      baseAmt = openPax * Number(s.openplay_rate);
    }
    var paddleAmt = paddleQty > 0
      ? paddleQty * Number(s.paddle_rate) * (s.paddle_per === "hour" ? Math.max(1, units) : 1)
      : 0;
    var breakfastAmt = breakfastQty > 0 ? breakfastQty * bRate : 0;
    var total = payMode === "free" ? 0 : (baseAmt + paddleAmt + breakfastAmt);

    return {
      s: s,
      bType: bType,
      court: court,
      sh: sh,
      eh: eh,
      slots: slots,
      openPax: openPax,
      paddleQty: paddleQty,
      breakfastQty: breakfastQty,
      payMode: payMode,
      baseAmt: payMode === "free" ? 0 : baseAmt,
      paddleAmt: payMode === "free" ? 0 : paddleAmt,
      breakfastAmt: payMode === "free" ? 0 : breakfastAmt,
      total: total
    };
  }

  function updatePlayerPreview() {
    if (!$("admBookType")) return;
    var p = computeAdminBookingPreview();
    var d = $("admBookDate").value || D.manilaDate(new Date());
    $("admCourtFields").hidden = p.bType !== "court";
    $("admOpenPlayFields").hidden = p.bType !== "openplay";
    $("admGcashRefWrap").hidden = p.payMode !== "gcash";

    var minP = Number(p.s.openplay_min_players == null ? 6 : p.s.openplay_min_players);
    var cap = Number(p.s.openplay_capacity || 24);
    var onlineOp = 0;
    var bookedMap = {};
    dayBookings.forEach(function (b) {
      if (b.booking_type === "openplay") onlineOp += Number(b.pax || 0);
      if (b.booking_type === "court") {
        (b.slots || []).forEach(function (sl) { bookedMap[sl.court + "-" + sl.hour] = true; });
      }
    });
    var opTotal = onlineOp + dayWalkins;
    if ($("admOpenPlayStatus")) {
      $("admOpenPlayStatus").textContent = "Joined on " + D.friendlyDate(d) + ": " + opTotal + "/" + minP + " min players (" + onlineOp + " booked + " + dayWalkins + " walk-ins) · " + Math.max(0, cap - opTotal) + " of " + cap + " slots left";
    }

    var dayBlocksForDate = allBlocks.filter(function (blk) { return blk.active && blk.date === d; });
    var hintEl = $("admDayAvailHint");
    if (hintEl) {
      if (p.bType === "court") {
        if (p.eh <= p.sh) {
          hintEl.textContent = "⚠️ End time must be later than start time.";
        } else {
          var conflicts = p.slots.filter(function (sl) {
            var blocked = D.slotBlockLabel && D.slotBlockLabel(dayBlocksForDate, "court", sl.court, sl.hour);
            return bookedMap[sl.court + "-" + sl.hour] || Boolean(blocked);
          });
          if (conflicts.length > 0) {
            hintEl.textContent = "⛔ Conflict on Court " + p.court + ": " + conflicts.map(function (sl) { return D.hourShort(sl.hour) + "–" + D.hourShort(sl.hour + 1); }).join(", ") + " is already booked or blocked.";
          } else {
            hintEl.textContent = "✅ Court " + p.court + " · " + D.hourLabel(p.sh) + " – " + hourEndLabel(p.eh) + " (" + p.slots.length + " hr × " + D.peso(p.s.court_rate) + ") is AVAILABLE on " + D.friendlyDate(d) + ".";
          }
        }
      } else {
        var left = Math.max(0, cap - opTotal);
        if (p.openPax > left) {
          hintEl.textContent = "⛔ Only " + left + " Open Play slot(s) left on " + D.friendlyDate(d) + ".";
        } else {
          hintEl.textContent = "✅ Open Play (" + D.hourLabel(p.sh) + " – " + hourEndLabel(p.eh) + ") has " + left + " slot(s) available · With this booking: " + (opTotal + p.openPax) + "/" + minP + " min players.";
        }
      }
    }

    $("admTotalPreview").textContent = "Total: " + D.peso(p.total) + (p.payMode === "free" ? " (Free / Complimentary Override)" : " · " + (p.payMode === "gcash" ? "GCash" : "Cash / Counter"));
  }

  function submitPlayerBooking() {
    var name = D.properName($("admCustName").value || "");
    $("admCustName").value = name;
    var mobile = ($("admCustMobile").value || "").replace(/[\s\-()]/g, "");
    var d = $("admBookDate").value;
    var status = $("admBookStatus").value || "confirmed";
    var gcashRef = ($("admGcashRef").value || "").trim();
    var notes = ($("admBookNotes").value || "").trim();
    var courtPax = Number($("admCourtPax").value) || 0;
    var p = computeAdminBookingPreview();

    if (name.length < 2) {
      openOverrideModal({ title: "👤 Player Name Required", message: "Please enter the player or team name (at least 2 characters)." });
      $("admCustName").focus();
      return;
    }
    if (mobile !== "" && !/^09\d{9}$/.test(mobile)) {
      openOverrideModal({ title: "📱 Check Mobile Number", message: "Mobile number is optional — leave it blank, or enter 11 digits starting with 09." });
      $("admCustMobile").focus();
      return;
    }
    if (!d) {
      openOverrideModal({ title: "📅 Choose Play Date", message: "Please select a valid play date." });
      return;
    }
    if (p.bType === "court" && p.eh <= p.sh) {
      openOverrideModal({ title: "🕐 Check Selected Hours", message: "End time must be later than start time." });
      return;
    }
    if (p.bType === "court" && p.court === 2 && !p.s.promo_active && p.eh > Number(p.s.open_hour || 18)) {
      openOverrideModal({ title: "👥 Court 2 Evening is Open Play", message: "Court 2 is Court Rental from 5:00 AM–6:00 PM and Open Play from 6:00 PM–12:00 AM. Switch Booking Type to Open Play for evening players, or pick Court 1 / Court 3." });
      return;
    }

    var schedLabel = p.bType === "court"
      ? "Court " + p.court + " · " + D.hourLabel(p.sh) + " – " + hourEndLabel(p.eh) + " (" + p.slots.length + " hr)"
      : "Open Play (Court 2) · " + D.hourLabel(p.sh) + " – " + hourEndLabel(p.eh) + " · " + p.openPax + " pax";
    var payLabel = p.payMode === "free"
      ? "🎁 Free / Complimentary Override (₱0.00)"
      : p.payMode === "gcash"
      ? "📱 GCash" + (gcashRef ? " (Ref: " + gcashRef + ")" : " (Verified by Admin)")
      : "🧾 Cash / Counter";

    var lines = [
      { label: "Name", value: name + (mobile ? " · " + mobile : "") },
      { label: "Play Date", value: D.friendlyDate(d) },
      { label: "Schedule", value: schedLabel },
      { label: "Add-ons", value: "Paddles: " + (p.paddleQty > 0 ? p.paddleQty : "None") + " · Breakfast: " + (p.breakfastQty > 0 ? p.breakfastQty : "None") },
      { label: "Payment", value: payLabel },
      { label: "Total Amount", value: D.peso(p.total) },
      { label: "Status", value: status.toUpperCase() }
    ];
    if (notes) lines.push({ label: "Admin Note", value: notes });

    openOverrideModal({
      title: "🎾 Are You Sure You Want to Book This Player?",
      message: "Sigurado ka bang gusto mong i-save ang Admin Override booking na ito?",
      lines: lines,
      hint: "This will immediately reserve the schedule and add the booking to Bookings, Court View, and Reports.",
      confirmLabel: "Yes, Book Player",
      confirmClass: "btn btn-lime",
      cancelLabel: "Cancel",
      onConfirm: function () {
        var btn = $("savePlayerBookBtn");
        btn.disabled = true;
        btn.textContent = "⏳ Booking player…";
        closeOverrideModal();

        D.getSupabase().then(function (sb) {
          if (!sb) throw new Error("Live admin connection required.");
          return sb.rpc("admin_create_player_booking", {
            p_customer_name: name,
            p_mobile: mobile,
            p_date: d,
            p_booking_type: p.bType,
            p_slots: p.bType === "court" ? p.slots : [],
            p_pax: p.bType === "openplay" ? p.openPax : courtPax,
            p_rent_paddle: p.paddleQty > 0,
            p_paddle_qty: p.paddleQty,
            p_with_breakfast: p.breakfastQty > 0,
            p_breakfast_qty: p.breakfastQty,
            p_payment_mode: p.payMode,
            p_gcash_ref: p.payMode === "gcash" ? gcashRef : null,
            p_status: status,
            p_notes: notes
          });
        }).then(function (res) {
          btn.disabled = false;
          btn.textContent = "🎾 Book Player Now";
          if (res.error) throw res.error;
          var created = res.data || {};
          $("admCustName").value = "";
          $("admCustMobile").value = "";
          $("admGcashRef").value = "";
          $("admBookNotes").value = "";
          $("admPaddleQty").value = "0";
          $("admBreakfastQty").value = "0";
          ADMIN.toast("🎾 Booked " + name + " (" + (created.booking_ref || "") + ")!");
          refreshPlayerDayAvailability();
          openOverrideModal({
            title: "✅ Player Booked Successfully!",
            message: "Na-book na si " + name + "! Makikita na ito sa Bookings, Court View, at Reports.",
            lines: [
              { label: "Booking Ref", value: created.booking_ref || "—" },
              { label: "Player", value: name + (mobile ? " · " + mobile : "") },
              { label: "Schedule", value: D.friendlyDate(d) + " · " + schedLabel },
              { label: "Total & Status", value: D.peso(p.total) + " · " + status.toUpperCase() }
            ],
            cancelLabel: "Done"
          });
        }).catch(function (err) {
          btn.disabled = false;
          btn.textContent = "🎾 Book Player Now";
          var msg = String((err && err.message) || "");
          var friendly = /SLOT_UNAVAILABLE/.test(msg)
            ? "May naka-book na sa court/oras na ito. Pumili ng ibang oras o court."
            : /BLOCK_CONFLICT/.test(msg)
            ? "Naka-block (Booking Override) ang schedule na ito. I-unblock muna kung gustong pag-bookan."
            : /HOLD_CONFLICT/.test(msg)
            ? "May customer na kasalukuyang nasa 3-minute payment hold sa slot na ito."
            : /OPENPLAY_FULL/.test(msg)
            ? "Puno na ang Open Play capacity (online + walk-ins) sa petsang ito."
            : (msg || "Could not create booking. Check your inputs and connection.");
          openOverrideModal({
            title: "⛔ Could Not Book Player",
            message: friendly
          });
          refreshPlayerDayAvailability();
        });
      }
    });
  }

  /* ======================================================================
     PANEL B: SCHEDULE & COURT BLOCKS
     ====================================================================== */
  function showConflictModal(conflicts) {
    var existingBookings = (conflicts && conflicts.existing_bookings) || [];
    var existingBlocks = (conflicts && conflicts.existing_blocks) || [];
    var activeHolds = (conflicts && conflicts.active_holds) || [];
    var lines = [];

    existingBookings.forEach(function (bk) {
      var courtText = bk.booking_type === "openplay"
        ? "Court 2 / Open Play"
        : (Array.isArray(bk.slots) && bk.slots.length
          ? "Court " + Array.from(new Set(bk.slots.map(function (s) { return s.court; }))).join(", ")
          : "Court " + (bk.court_number || "—"));
      lines.push({
        label: "📋 Existing Booking (" + String(bk.status || "").toUpperCase() + ")",
        value: bk.booking_ref + " · " + bk.customer_name + " · " + D.friendlyDate(bk.date) + " · " + courtText + " · " + D.hourLabel(Number(bk.start_hour)) + " – " + hourEndLabel(bk.end_hour)
      });
    });

    existingBlocks.forEach(function (blk) {
      lines.push({
        label: "🚫 Already Blocked",
        value: D.friendlyDate(blk.date) + " · " + D.hourLabel(Number(blk.start_hour)) + " – " + hourEndLabel(blk.end_hour) + " · " + (scopeNames[blk.scope] || blk.scope) + " (" + (blk.public_label || "Closed / Reserved") + " — " + (blk.reason || "") + ")"
      });
    });

    activeHolds.forEach(function (ph) {
      lines.push({
        label: "⏳ Active 3-Min Payment Hold",
        value: D.friendlyDate(ph.date) + " · " + (ph.booking_type === "openplay" ? "Open Play" : "Court Rental") + " · " + D.hourLabel(Number(ph.start_hour)) + " – " + hourEndLabel(ph.end_hour) + " (customer currently paying)"
      });
    });

    openOverrideModal({
      title: "⛔ Cannot Block — Schedule Already Taken",
      message: "May naka-schedule na sa ganitong petsa at oras kaya hindi na ito pwedeng i-block. (This date and time already has an active booking or block.)",
      lines: lines,
      hint: "Please choose an available date/time, or move/cancel the conflicting booking in Bookings (or unblock the existing override) first.",
      cancelLabel: "OK, Got It"
    });
  }

  function populateHours() {
    var startSel = $("blkStartHour"), endSel = $("blkEndHour");
    startSel.innerHTML = "";
    endSel.innerHTML = "";
    for (var h = 0; h <= 23; h++) {
      var o1 = document.createElement("option");
      o1.value = String(h);
      o1.textContent = D.hourLabel(h);
      startSel.appendChild(o1);
    }
    for (var eh = 1; eh <= 24; eh++) {
      var o2 = document.createElement("option");
      o2.value = String(eh);
      o2.textContent = hourEndLabel(eh);
      endSel.appendChild(o2);
    }
    startSel.value = "18";
    endSel.value = "20";
  }

  function renderBlocks() {
    var today = D.manilaDate(new Date());
    var filterDate = $("filterBlockDate").value;
    var active = allBlocks.filter(function (b) {
      if (!b.active) return false;
      if (filterDate) return b.date === filterDate;
      return b.date >= today;
    }).sort(function (a, b) {
      if (a.date !== b.date) return a.date < b.date ? -1 : 1;
      return Number(a.start_hour) - Number(b.start_hour);
    });

    var history = allBlocks.filter(function (b) {
      return !b.active || b.date < today;
    }).slice(0, 50);

    var box = $("activeBlocksList");
    box.innerHTML = "";
    $("activeBlocksEmpty").hidden = active.length > 0;

    active.forEach(function (b) {
      var card = document.createElement("div");
      card.className = "bk-card" + (b.date === today ? " is-today" : "");
      var timeSpan = D.hourLabel(Number(b.start_hour)) + " – " + hourEndLabel(b.end_hour);
      card.innerHTML =
        '<div class="bk-row-overview">' +
          '<div class="bk-overview-field"><span class="bk-field-label">Blocked date</span><strong>' + D.friendlyDate(b.date) + (b.date === today ? ' <span class="day-tag">TODAY</span>' : '') + '</strong></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Blocked hours</span><span>' + D.esc(timeSpan) + '</span></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Target scope</span><strong>' + D.esc(scopeNames[b.scope] || b.scope) + '</strong></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Public label / Reason</span><span><strong>' + D.esc(b.public_label || "Closed / Reserved") + '</strong><small style="display:block">' + D.esc(b.reason || "") + '</small></span></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Action</span><div class="blk-act"></div></div>' +
        '</div>';
      var act = card.querySelector(".blk-act");
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "btn btn-sm btn-dark";
      btn.textContent = "🔓 Unblock";
      btn.addEventListener("click", function () {
        openOverrideModal({
          title: "🔓 Are You Sure You Want to Unblock?",
          message: "Sigurado ka bang gusto mong i-unblock ang schedule na ito? Customers will immediately be able to book this date and time again.",
          lines: [
            { label: "Date", value: D.friendlyDate(b.date) },
            { label: "Time", value: timeSpan },
            { label: "Target", value: scopeNames[b.scope] || b.scope },
            { label: "Reason", value: (b.public_label || "Closed / Reserved") + " — " + (b.reason || "") }
          ],
          confirmLabel: "Yes, Unblock Schedule",
          confirmClass: "btn btn-lime",
          cancelLabel: "Cancel",
          onConfirm: function () {
            btn.disabled = true;
            closeOverrideModal();
            D.getSupabase().then(function (sb) {
              if (!sb) throw new Error("Live admin connection required.");
              return sb.rpc("admin_remove_booking_block", { p_block_id: b.id });
            }).then(function (res) {
              if (res.error) throw res.error;
              ADMIN.toast("🔓 Schedule unblocked!");
              return loadBlocks();
            }).catch(function (err) {
              btn.disabled = false;
              openOverrideModal({
                title: "⚠️ Could Not Unblock",
                message: err.message || "Check connection and try again."
              });
            });
          }
        });
      });
      act.appendChild(btn);
      box.appendChild(card);
    });

    var histPanel = $("removedBlocksPanel"), histList = $("removedBlocksList");
    histPanel.hidden = history.length === 0;
    histList.innerHTML = "";
    history.forEach(function (b) {
      var row = document.createElement("div");
      row.className = "bk-card is-dead";
      var timeSpan = D.hourShort(Number(b.start_hour)) + "–" + D.hourShort(Number(b.end_hour));
      row.innerHTML =
        '<div class="bk-row-overview">' +
          '<div class="bk-overview-field"><span class="bk-field-label">Date &amp; time</span><span>' + D.friendlyDate(b.date) + " · " + D.esc(timeSpan) + '</span></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Scope</span><span>' + D.esc(scopeNames[b.scope] || b.scope) + '</span></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Reason</span><span>' + D.esc(b.reason || "") + '</span></div>' +
          '<div class="bk-overview-field"><span class="bk-field-label">Status</span><span>' + (b.active ? "Past block" : "Unblocked") + '</span></div>' +
        '</div>';
      histList.appendChild(row);
    });
  }

  function loadBlocks() {
    return D.getSupabase().then(function (sb) {
      if (!sb) { allBlocks = []; renderBlocks(); updatePlayerPreview(); return; }
      return sb.from("booking_blocks").select("*").order("date", { ascending: false }).order("created_at", { ascending: false }).limit(500).then(function (res) {
        if (res.error) throw res.error;
        allBlocks = res.data || [];
        renderBlocks();
        updatePlayerPreview();
      });
    }).catch(function (err) {
      ADMIN.toast("Could not load blocks: " + (err.message || "Check connection."));
    });
  }

  function submitConfirmedBlock(params) {
    var saveBtn = $("saveBlockBtn");
    saveBtn.disabled = true;
    saveBtn.textContent = "Saving block…";
    D.getSupabase().then(function (sb) {
      if (!sb) throw new Error("Live admin connection required.");
      return sb.rpc("admin_create_booking_block", {
        p_start_date: params.startDate,
        p_end_date: params.endDate,
        p_start_hour: params.startHour,
        p_end_hour: params.endHour,
        p_scope: params.scope,
        p_reason: params.reason,
        p_public_label: params.publicLabel
      }).then(function (res) {
        if (res.error) {
          var msg = String(res.error.message || "");
          if (msg.indexOf("BOOKING_CONFLICT") >= 0 || msg.indexOf("BLOCK_CONFLICT") >= 0 || msg.indexOf("HOLD_CONFLICT") >= 0) {
            return sb.rpc("admin_check_booking_block_conflicts", {
              p_start_date: params.startDate,
              p_end_date: params.endDate,
              p_start_hour: params.startHour,
              p_end_hour: params.endHour,
              p_scope: params.scope
            }).then(function (chk) {
              saveBtn.disabled = false;
              saveBtn.textContent = "🚫 Apply Block Override";
              showConflictModal(chk.data || {});
              return null;
            });
          }
          throw res.error;
        }
        saveBtn.disabled = false;
        saveBtn.textContent = "🚫 Apply Block Override";
        var data = res.data || {};
        $("blkReason").value = "";
        ADMIN.toast("🚫 Schedule blocked (" + (data.created_count || 1) + " day(s))!");
        return loadBlocks();
      });
    }).catch(function (err) {
      saveBtn.disabled = false;
      saveBtn.textContent = "🚫 Apply Block Override";
      openOverrideModal({
        title: "⚠️ Could Not Save Block",
        message: err.message || "Check your connection and inputs, then try again."
      });
    });
  }

  function createBlock() {
    var errBox = $("blkFormError");
    errBox.hidden = true;

    var startDate = $("blkStartDate").value;
    var endDate = $("blkEndDate").value || startDate;
    var startHour = Number($("blkStartHour").value);
    var endHour = Number($("blkEndHour").value);
    var scope = $("blkScope").value;
    var publicLabel = $("blkPublicLabel").value;
    var reason = $("blkReason").value.trim();

    if (!startDate || !endDate || endDate < startDate) {
      openOverrideModal({
        title: "⚠️ Check Selected Dates",
        message: "Choose a valid start date and end date (end date must be on or after start date)."
      });
      return;
    }
    if (!(startHour >= 0 && endHour > startHour && endHour <= 24)) {
      openOverrideModal({
        title: "⚠️ Check Selected Time",
        message: "End time must be later than start time."
      });
      return;
    }
    if (reason.length < 2 || reason.length > 200) {
      openOverrideModal({
        title: "📝 Reason Required",
        message: "Please enter a brief admin note / reason (2–200 characters) before blocking this schedule."
      });
      $("blkReason").focus();
      return;
    }

    var saveBtn = $("saveBlockBtn");
    saveBtn.disabled = true;
    saveBtn.textContent = "Checking schedule…";

    D.getSupabase().then(function (sb) {
      if (!sb) throw new Error("Live admin connection required.");
      return sb.rpc("admin_check_booking_block_conflicts", {
        p_start_date: startDate,
        p_end_date: endDate,
        p_start_hour: startHour,
        p_end_hour: endHour,
        p_scope: scope
      });
    }).then(function (res) {
      saveBtn.disabled = false;
      saveBtn.textContent = "🚫 Apply Block Override";
      if (res.error) throw res.error;
      var conflicts = res.data || {};

      if (conflicts.has_conflict) {
        showConflictModal(conflicts);
        return;
      }

      var dateText = startDate === endDate
        ? D.friendlyDate(startDate)
        : D.friendlyDate(startDate) + " – " + D.friendlyDate(endDate);
      var timeText = D.hourLabel(startHour) + " – " + hourEndLabel(endHour);

      openOverrideModal({
        title: "🚫 Are You Sure You Want to Block This Schedule?",
        message: "Walang existing booking o block sa oras na ito. Sigurado ka bang gusto mong i-block ang schedule sa ibaba?",
        lines: [
          { label: "Target", value: scopeNames[scope] || scope },
          { label: "Date(s)", value: dateText },
          { label: "Time", value: timeText },
          { label: "Public Label", value: publicLabel },
          { label: "Reason", value: reason }
        ],
        hint: "Once confirmed, this schedule will immediately close on the Booking page and Public Court View.",
        confirmLabel: "Yes, Block Schedule",
        confirmClass: "btn btn-lime",
        cancelLabel: "Cancel",
        onConfirm: function () {
          closeOverrideModal();
          submitConfirmedBlock({
            startDate: startDate,
            endDate: endDate,
            startHour: startHour,
            endHour: endHour,
            scope: scope,
            publicLabel: publicLabel,
            reason: reason
          });
        }
      });
    }).catch(function (err) {
      saveBtn.disabled = false;
      saveBtn.textContent = "🚫 Apply Block Override";
      openOverrideModal({
        title: "⚠️ Schedule Check Failed",
        message: err.message || "Could not check schedule conflicts. Please check your connection and try again."
      });
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    $("overrideModalConfirm").addEventListener("click", function () {
      var fn = modalConfirmHandler;
      if (typeof fn === "function") fn();
    });
    $("overrideModalCancel").addEventListener("click", closeOverrideModal);
    $("overrideModal").addEventListener("cancel", function (e) {
      e.preventDefault();
      closeOverrideModal();
    });

    if ($("tabModePlayer")) $("tabModePlayer").addEventListener("click", function () { setOverrideMode("player"); });
    if ($("tabModeBlock")) $("tabModeBlock").addEventListener("click", function () { setOverrideMode("block"); });

    ADMIN.requireLogin(function (user) {
      ADMIN.initShell({ active: "overrides" }, user);
      $("overrideView").hidden = false;
      var today = D.manilaDate(new Date());

      // Init Panel A (Book a Player)
      $("admBookDate").value = today;
      $("admCustName").addEventListener("blur", function () { this.value = D.properName(this.value); });
      $("admCustMobile").addEventListener("input", function () { this.value = this.value.replace(/\D/g, "").slice(0, 11); });

      D.loadSettings().then(function (s) {
        baseSettings = s;
        populatePlayerHours();
        refreshPlayerDayAvailability();
      });

      $("admBookDate").addEventListener("change", function () {
        populatePlayerHours();
        refreshPlayerDayAvailability();
      });
      $("admCourtNum").addEventListener("change", function () {
        populatePlayerHours();
        updatePlayerPreview();
      });
      ["admBookType", "admStartHour", "admEndHour", "admOpenPax", "admPaddleQty", "admBreakfastQty", "admPayMode", "admBookStatus"].forEach(function (id) {
        if ($(id)) {
          $(id).addEventListener("change", updatePlayerPreview);
          $(id).addEventListener("input", updatePlayerPreview);
        }
      });
      $("savePlayerBookBtn").addEventListener("click", submitPlayerBooking);

      // Init Panel B (Block Court / Venue)
      $("blkStartDate").min = today;
      $("blkEndDate").min = today;
      $("blkStartDate").value = today;
      $("blkEndDate").value = today;
      $("blkStartDate").addEventListener("change", function () {
        if ($("blkEndDate").value < $("blkStartDate").value) $("blkEndDate").value = $("blkStartDate").value;
      });
      populateHours();
      document.querySelectorAll("[data-preset]").forEach(function (btn) {
        btn.addEventListener("click", function () {
          var p = btn.getAttribute("data-preset").split("-");
          $("blkStartHour").value = p[0];
          $("blkEndHour").value = p[1];
        });
      });
      $("saveBlockBtn").addEventListener("click", createBlock);
      $("filterBlockDate").addEventListener("change", renderBlocks);
      $("clearBlockFilter").addEventListener("click", function () { $("filterBlockDate").value = ""; renderBlocks(); });
      $("refreshBlocksBtn").addEventListener("click", function () {
        Promise.all([loadBlocks(), refreshPlayerDayAvailability()]).then(function () {
          ADMIN.toast("🔄 Override data refreshed.");
        });
      });
      loadBlocks();
    });
  });
})();
