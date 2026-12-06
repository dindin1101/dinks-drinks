/* Dinks & Drinks — Admin Booking Override & Schedule Blocks */
(function () {
  "use strict";
  var D = window.DND, ADMIN = window.ADMIN;
  var $ = function (id) { return document.getElementById(id); };
  var allBlocks = [];

  var scopeNames = {
    all: "🏟️ All Courts & Open Play",
    court_1: "🏟️ Court 1 only",
    court_2: "👥 Court 2 / Open Play",
    openplay: "👥 Court 2 / Open Play",
    court_3: "🏟️ Court 3 only"
  };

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
      o2.textContent = eh === 24 ? "12:00 AM (Midnight)" : D.hourLabel(eh);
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
      var timeSpan = D.hourLabel(Number(b.start_hour)) + " – " + (Number(b.end_hour) === 24 ? "12:00 AM (Midnight)" : D.hourLabel(Number(b.end_hour)));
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
        if (!window.confirm("Unblock " + D.friendlyDate(b.date) + " (" + timeSpan + " · " + (scopeNames[b.scope] || b.scope) + ") so customers can book it again?")) return;
        btn.disabled = true;
        D.getSupabase().then(function (sb) {
          if (!sb) throw new Error("Live admin connection required.");
          return sb.rpc("admin_remove_booking_block", { p_block_id: b.id });
        }).then(function (res) {
          if (res.error) throw res.error;
          ADMIN.toast("🔓 Slot unblocked!");
          return loadBlocks();
        }).catch(function (err) {
          btn.disabled = false;
          ADMIN.toast("Could not unblock: " + (err.message || "Check connection."));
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

  function createBlock() {
    var errBox = $("blkFormError"), overlapBox = $("blkOverlapNotice");
    errBox.hidden = true;
    overlapBox.hidden = true;

    var startDate = $("blkStartDate").value;
    var endDate = $("blkEndDate").value || startDate;
    var startHour = Number($("blkStartHour").value);
    var endHour = Number($("blkEndHour").value);
    var scope = $("blkScope").value;
    var publicLabel = $("blkPublicLabel").value;
    var reason = $("blkReason").value.trim();

    if (!startDate || !endDate || endDate < startDate) {
      errBox.hidden = false; errBox.textContent = "Choose a valid start date and end date (end date must be on or after start date)."; return;
    }
    if (!(startHour >= 0 && endHour > startHour && endHour <= 24)) {
      errBox.hidden = false; errBox.textContent = "End time must be after start time."; return;
    }
    if (reason.length < 2 || reason.length > 200) {
      errBox.hidden = false; errBox.textContent = "Enter a brief reason / note (2–200 characters)."; return;
    }

    var saveBtn = $("saveBlockBtn");
    saveBtn.disabled = true;
    D.getSupabase().then(function (sb) {
      if (!sb) throw new Error("Live admin connection required.");
      return sb.rpc("admin_create_booking_block", {
        p_start_date: startDate,
        p_end_date: endDate,
        p_start_hour: startHour,
        p_end_hour: endHour,
        p_scope: scope,
        p_reason: reason,
        p_public_label: publicLabel
      });
    }).then(function (res) {
      saveBtn.disabled = false;
      if (res.error) throw res.error;
      var data = res.data || {};
      var overlaps = data.overlapping_bookings || [];
      $("blkReason").value = "";
      ADMIN.toast("🚫 Block saved (" + (data.created_count || 1) + " day(s))!");
      if (overlaps.length > 0) {
        overlapBox.hidden = false;
        overlapBox.innerHTML =
          "<strong>⚠️ Heads up — " + overlaps.length + " existing booking(s) overlap this blocked window:</strong><br>" +
          overlaps.map(function (o) {
            return "• <strong>" + D.esc(o.booking_ref) + "</strong> (" + D.esc(o.status) + ") — " + D.esc(o.customer_name) + " · " + D.friendlyDate(o.date) + " " + D.hourShort(Number(o.start_hour)) + "–" + D.hourShort(Number(o.end_hour));
          }).join("<br>") +
          '<br><span class="hint">New bookings are now blocked. Go to <a href="dashboard.html">Bookings</a> to edit the time or reschedule any existing booking above.</span>';
      }
      return loadBlocks();
    }).catch(function (err) {
      saveBtn.disabled = false;
      errBox.hidden = false;
      errBox.textContent = "Could not save block: " + (err.message || "Check connection and inputs.");
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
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
