/* Dinks & Drinks — Admin Schedule & Court Blocks (Booking Override) */
(function () {
  "use strict";
  var D = window.DND, ADMIN = window.ADMIN;
  var $ = function (id) { return document.getElementById(id); };
  var allBlocks = [];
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
      if (!sb) { allBlocks = []; renderBlocks(); return; }
      return sb.from("booking_blocks").select("*").order("date", { ascending: false }).order("created_at", { ascending: false }).limit(500).then(function (res) {
        if (res.error) throw res.error;
        allBlocks = res.data || [];
        renderBlocks();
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

    ADMIN.requireLogin(function (user) {
      ADMIN.initShell({ active: "overrides" }, user);
      $("overrideView").hidden = false;
      var today = D.manilaDate(new Date());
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
      $("refreshBlocksBtn").addEventListener("click", function () { loadBlocks().then(function () { ADMIN.toast("🔄 Blocks refreshed."); }); });
      loadBlocks();
    });
  });
})();
