/* Dinks & Drinks — Admin Price Override & Effective Date Controller */
(function () {
  "use strict";
  var D = window.DND, ADMIN = window.ADMIN;
  var $ = function (id) { return document.getElementById(id); };
  var settings = null;
  var modalConfirmHandler = null;
  var fallbackBackdrop = null;

  function validIsoDate(value) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
    var d = new Date(value + "T00:00:00Z");
    return isFinite(d.getTime()) && d.toISOString().slice(0, 10) === value;
  }

  function closeModal() {
    var dlg = $("priceModal");
    modalConfirmHandler = null;
    if (!dlg) return;
    if (typeof dlg.close === "function" && dlg.open) dlg.close();
    else { dlg.removeAttribute("open"); dlg.hidden = true; }
    if (fallbackBackdrop && fallbackBackdrop.parentNode) {
      fallbackBackdrop.parentNode.removeChild(fallbackBackdrop);
      fallbackBackdrop = null;
    }
  }

  function openModal(opts) {
    var dlg = $("priceModal");
    $("priceModalTitle").textContent = opts.title || "";
    $("priceModalDesc").textContent = opts.message || "";
    var details = $("priceModalDetails");
    details.innerHTML = "";
    if (opts.lines && opts.lines.length) {
      details.hidden = false;
      opts.lines.forEach(function (line) {
        var row = document.createElement("div");
        row.style.marginBottom = "6px";
        var b = document.createElement("strong");
        b.textContent = line.label + ": ";
        row.appendChild(b);
        var sp = document.createElement("span");
        sp.textContent = line.value || "";
        row.appendChild(sp);
        details.appendChild(row);
      });
    } else {
      details.hidden = true;
    }
    var confirmBtn = $("priceModalConfirm"), cancelBtn = $("priceModalCancel");
    if (opts.onConfirm) {
      modalConfirmHandler = opts.onConfirm;
      confirmBtn.hidden = false;
      confirmBtn.textContent = opts.confirmLabel || "Yes, Save";
      cancelBtn.textContent = "Cancel";
      cancelBtn.className = "btn btn-ghost";
    } else {
      modalConfirmHandler = null;
      confirmBtn.hidden = true;
      cancelBtn.textContent = "OK, Got It";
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
        fallbackBackdrop.addEventListener("click", closeModal);
        document.body.appendChild(fallbackBackdrop);
      }
      dlg.style.zIndex = "10001";
    }
    (opts.onConfirm ? confirmBtn : cancelBtn).focus();
  }

  function renderStatus(s) {
    var today = D.manilaDate(new Date());
    var todayCfg = D.settingsForDate(s, today);
    var bkfBase = s.breakfast_rate == null ? 150 : s.breakfast_rate;
    var ballBase = s.ball_rate == null ? 120 : s.ball_rate;

    $("baseRatesSummary").textContent =
      "Base Regular Rates: Court " + D.peso(s.court_rate) + "/hr · Open Play " + D.peso(s.openplay_rate) + "/pax · Paddle " + D.peso(s.paddle_rate) + " · Breakfast +" + D.peso(bkfBase) + " · Ball " + D.peso(ballBase) +
      " | Today's Live Effective (" + D.friendlyDate(today) + "): Court " + D.peso(todayCfg.court_rate) + "/hr · Open Play " + D.peso(todayCfg.openplay_rate) + "/pax.";

    var box = $("priceStatusSummary");
    $("disablePriceOverrideBtn").hidden = !s.price_override_enabled;

    if (s.price_override_enabled && validIsoDate(s.price_override_start)) {
      var spanTxt = D.friendlyDate(s.price_override_start) + (s.price_override_end ? " – " + D.friendlyDate(s.price_override_end) : " onwards (no end date)");
      var stateTag = today >= s.price_override_start && (!s.price_override_end || today <= s.price_override_end)
        ? "🟢 ACTIVE TODAY"
        : (today < s.price_override_start ? "🗓️ SCHEDULED (starts " + D.friendlyDate(s.price_override_start) + ")" : "⏹️ ENDED");
      box.textContent = stateTag + " · Effective: " + spanTxt + " — Court " + D.peso(s.price_override_court_rate) + "/hr · Open Play " + D.peso(s.price_override_openplay_rate) + "/pax · Paddle " + D.peso(s.price_override_paddle_rate) + " · Breakfast +" + D.peso(s.price_override_breakfast_rate) + " · Ball " + D.peso(s.price_override_ball_rate);
    } else {
      box.textContent = "⚪ No Price Override active right now — bookings use Base Regular Rates (and any active Special Promo dates).";
    }
  }

  function fillForm(s) {
    var today = D.manilaDate(new Date());
    $("poStartDate").value = validIsoDate(s.price_override_start) ? s.price_override_start : today;
    $("poEndDate").value = validIsoDate(s.price_override_end) ? s.price_override_end : "";
    $("poCourtRate").value = s.price_override_court_rate == null ? s.court_rate : s.price_override_court_rate;
    $("poOpenRate").value = s.price_override_openplay_rate == null ? s.openplay_rate : s.price_override_openplay_rate;
    $("poPaddleRate").value = s.price_override_paddle_rate == null ? s.paddle_rate : s.price_override_paddle_rate;
    $("poBreakfastRate").value = s.price_override_breakfast_rate == null ? (s.breakfast_rate == null ? 150 : s.breakfast_rate) : s.price_override_breakfast_rate;
    $("poBallRate").value = s.price_override_ball_rate == null ? (s.ball_rate == null ? 120 : s.ball_rate) : s.price_override_ball_rate;
    renderStatus(s);
  }

  function load() {
    return D.loadSettings().then(function (s) {
      settings = s;
      fillForm(s);
    });
  }

  function readInputs(requireDates) {
    var start = ($("poStartDate").value || "").trim();
    var end = ($("poEndDate").value || "").trim();
    var ids = ["poCourtRate", "poOpenRate", "poPaddleRate", "poBreakfastRate", "poBallRate"];
    if (ids.some(function (id) { return $(id).value.trim() === ""; })) {
      openModal({ title: "⚠️ Complete All Price Fields", message: "Please enter a whole-peso amount in all 5 price fields." });
      return null;
    }
    var vals = ids.map(function (id) { return Number($(id).value); });
    if (vals.some(function (n) { return !isFinite(n) || n < 0 || n > 1000000 || n % 1 !== 0; }) ||
        vals[0] <= 0 || vals[1] <= 0 || vals[3] <= 0 || vals[4] <= 0) {
      openModal({ title: "⚠️ Invalid Price Amount", message: "Prices must be whole pesos. Court, Open Play, Breakfast, and Ball rates must be greater than zero (Paddle may be 0)." });
      return null;
    }
    if (requireDates) {
      if (!validIsoDate(start)) {
        openModal({ title: "📅 Effective Start Date Required", message: "Choose the date when the new prices should start applying (kelan mag-start sa system)." });
        return null;
      }
      if (end && (!validIsoDate(end) || end < start)) {
        openModal({ title: "📅 Check End Date", message: "Optional end date must be on or after the Effective start date (or leave blank for permanent onwards)." });
        return null;
      }
    }
    return {
      start: start,
      end: end,
      court: vals[0],
      open: vals[1],
      paddle: vals[2],
      breakfast: vals[3],
      ball: vals[4]
    };
  }

  function persist(next, toastMsg) {
    $("savePriceOverrideBtn").disabled = true;
    $("disablePriceOverrideBtn").disabled = true;
    $("saveBaseRatesBtn").disabled = true;
    return D.saveSettings(next).then(function (res) {
      if (!res.ok) throw res.error || new Error("Could not save settings.");
      settings = next;
      fillForm(settings);
      ADMIN.toast(toastMsg);
    }).catch(function (err) {
      openModal({ title: "⚠️ Could Not Save Prices", message: (err && err.message) || "Check your admin login and internet connection." });
    }).finally(function () {
      $("savePriceOverrideBtn").disabled = false;
      $("disablePriceOverrideBtn").disabled = false;
      $("saveBaseRatesBtn").disabled = false;
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    $("priceModalConfirm").addEventListener("click", function () {
      var fn = modalConfirmHandler;
      if (typeof fn === "function") fn();
    });
    $("priceModalCancel").addEventListener("click", closeModal);
    $("priceModal").addEventListener("cancel", function (e) { e.preventDefault(); closeModal(); });
    $("poClearEndBtn").addEventListener("click", function () { $("poEndDate").value = ""; });

    ADMIN.requireLogin(function (user) {
      ADMIN.initShell({ active: "prices" }, user);
      $("priceOverrideView").hidden = false;

      $("savePriceOverrideBtn").addEventListener("click", function () {
        var inp = readInputs(true);
        if (!inp) return;
        var spanTxt = D.friendlyDate(inp.start) + (inp.end ? " – " + D.friendlyDate(inp.end) : " onwards (no end date)");
        openModal({
          title: "💰 Are You Sure You Want to Apply This Price Override?",
          message: "Sigurado ka bang gusto mong i-activate ang bagong presyo simula sa petsang ito? Existing saved bookings keep their original totals.",
          lines: [
            { label: "Effective Date", value: spanTxt },
            { label: "Court Rental", value: D.peso(settings.court_rate) + " → " + D.peso(inp.court) + " / hr" },
            { label: "Open Play", value: D.peso(settings.openplay_rate) + " → " + D.peso(inp.open) + " / pax" },
            { label: "Paddle Rental", value: D.peso(settings.paddle_rate) + " → " + D.peso(inp.paddle) },
            { label: "5–8 AM Breakfast", value: D.peso(settings.breakfast_rate == null ? 150 : settings.breakfast_rate) + " → " + D.peso(inp.breakfast) + " / order" },
            { label: "Tournament Ball", value: D.peso(settings.ball_rate == null ? 120 : settings.ball_rate) + " → " + D.peso(inp.ball) }
          ],
          confirmLabel: "Yes, Activate Price Override",
          onConfirm: function () {
            closeModal();
            persist(Object.assign({}, settings, {
              price_override_enabled: true,
              price_override_start: inp.start,
              price_override_end: inp.end,
              price_override_court_rate: inp.court,
              price_override_openplay_rate: inp.open,
              price_override_paddle_rate: inp.paddle,
              price_override_breakfast_rate: inp.breakfast,
              price_override_ball_rate: inp.ball
            }), "💰 Price override saved & scheduled!");
          }
        });
      });

      $("disablePriceOverrideBtn").addEventListener("click", function () {
        openModal({
          title: "⏹️ Disable Price Override?",
          message: "Are you sure you want to turn off the Price Override and revert new bookings to the Base Regular Rates?",
          lines: [
            { label: "Regular Court Rate", value: D.peso(settings.court_rate) + " / hr" },
            { label: "Regular Open Play", value: D.peso(settings.openplay_rate) + " / pax" }
          ],
          confirmLabel: "Yes, Disable Override",
          onConfirm: function () {
            closeModal();
            persist(Object.assign({}, settings, { price_override_enabled: false }), "⏹️ Price override disabled.");
          }
        });
      });

      $("saveBaseRatesBtn").addEventListener("click", function () {
        var inp = readInputs(false);
        if (!inp) return;
        openModal({
          title: "📌 Update Base Regular Rates Immediately?",
          message: "This updates the default Regular Rates right away for all non-promo dates (and turns off any separate Price Override).",
          lines: [
            { label: "Court Rental", value: D.peso(inp.court) + " / hr" },
            { label: "Open Play", value: D.peso(inp.open) + " / pax" },
            { label: "Paddle Rental", value: D.peso(inp.paddle) },
            { label: "5–8 AM Breakfast", value: D.peso(inp.breakfast) + " / order" },
            { label: "Tournament Ball", value: D.peso(inp.ball) }
          ],
          confirmLabel: "Yes, Save Base Rates",
          onConfirm: function () {
            closeModal();
            persist(Object.assign({}, settings, {
              court_rate: inp.court,
              openplay_rate: inp.open,
              paddle_rate: inp.paddle,
              breakfast_rate: inp.breakfast,
              ball_rate: inp.ball,
              price_override_enabled: false,
              price_override_court_rate: inp.court,
              price_override_openplay_rate: inp.open,
              price_override_paddle_rate: inp.paddle,
              price_override_breakfast_rate: inp.breakfast,
              price_override_ball_rate: inp.ball
            }), "📌 Base Regular Rates updated!");
          }
        });
      });

      $("refreshPricesBtn").addEventListener("click", function () {
        load().then(function () { ADMIN.toast("🔄 Prices refreshed."); });
      });

      load();
    });
  });
})();
