/* Dinks & Drinks — business settings (prices, GCash, hours, courts) */
(function () {
  "use strict";
  var D = window.DND, ADMIN = window.ADMIN;
  var $ = function (id) { return document.getElementById(id); };
  var settings = null;
  var emailFields = { pending: "setEmailPending", confirmed: "setEmailConfirmed", cancelled: "setEmailCancelled" };
  function previewEmail() {
    var status = $("emailPreviewStatus").value;
    var titles = { pending: "Booking received — pending confirmation", confirmed: "Booking confirmed", cancelled: "Booking cancelled" };
    var total = (Number($("setCourtRate").value) || 0) + (Number($("setPaddleRate").value) || 0);
    $("emailPreview").textContent = "Subject: Dinks & Drinks — " + titles[status] + " | DND-EXAMPLE\n\n" + titles[status] +
      "\n\n" + $(emailFields[status]).value.trim() + "\n\nReference: DND-EXAMPLE\nDate: [booking date] (Philippine time)\nType: Court rental\nCourt 1: [selected hour]\nBooking total: " + D.peso(total) + "\nPayment method: Over the Counter\n\n" +
      (status === "pending" ? "This email is not proof of verified payment. Please wait for team confirmation.\n\n" : "") +
      $("setEmailFooter").value.trim() + "\n\nIf you did not make this booking, contact us. Do not send passwords or verification codes.";
  }

  var promoFields = {
    promo_start: "setPromoStart", promo_end: "setPromoEnd",
    promo_court_rate: "setPromoCourtRate", promo_openplay_rate: "setPromoOpenRate",
    promo_open_hour: "setPromoOpenHour", promo_close_hour: "setPromoCloseHour"
  };
  function readPromo(openH, closeH) {
    var promo = { promo_enabled: $("setPromoEnabled").value === "true" };
    Object.keys(promoFields).forEach(function (key) {
      var value = $(promoFields[key]).value;
      promo[key] = key === "promo_start" || key === "promo_end" ? value : (value.trim() === "" ? NaN : Number(value));
    });
    function validDate(value) {
      if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
      var date = new Date(value + "T00:00:00Z");
      return isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
    }
    if (!validDate(promo.promo_start) || !validDate(promo.promo_end) || promo.promo_end < promo.promo_start) {
      ADMIN.toast("Choose valid promo dates. The last date must be on or after the first."); return null;
    }
    if ([promo.promo_court_rate, promo.promo_openplay_rate].some(function (n) { return !isFinite(n) || n <= 0 || n > 1000000 || n % 1 !== 0; })) {
      ADMIN.toast("Enter promo rates greater than zero, in whole pesos."); return null;
    }
    if (!(promo.promo_open_hour >= 0 && promo.promo_open_hour % 1 === 0 && promo.promo_close_hour > promo.promo_open_hour && promo.promo_close_hour <= 24 && promo.promo_close_hour % 1 === 0)) {
      ADMIN.toast("Check promo venue hours. Use whole-hour opening and closing times."); return null;
    }
    if (promo.promo_enabled && (openH < promo.promo_open_hour || closeH > promo.promo_close_hour)) {
      ADMIN.toast("Open Play session times must fit within the promo venue hours."); return null;
    }
    return promo;
  }

  function fillForm(s) {
    $("setPromoEnabled").value = s.promo_enabled ? "true" : "false";
    Object.keys(promoFields).forEach(function (key) { $(promoFields[key]).value = s[key]; });
    Object.keys(emailFields).forEach(function (status) { $(emailFields[status]).value = s["email_" + status + "_message"] || D.DEFAULT_SETTINGS["email_" + status + "_message"]; });
    $("setEmailFooter").value = s.email_footer || D.DEFAULT_SETTINGS.email_footer;
    $("setGcashQr").value = s.gcash_qr_url || "";
    $("setGcashNumber").value = s.gcash_number;
    $("setGcashName").value = s.gcash_name;
    $("setCourtRate").value = s.court_rate;
    $("setOpenRate").value = s.openplay_rate;
    $("setPaddleRate").value = s.paddle_rate;
    if ($("setBreakfastRate")) $("setBreakfastRate").value = s.breakfast_rate == null ? 150 : s.breakfast_rate;
    $("setBallRate").value = s.ball_rate == null ? 120 : s.ball_rate;
    $("setPaddlePer").value = s.paddle_per;
    $("setCourts").value = s.courts;
    $("setCapacity").value = s.openplay_capacity;
    $("setCourtOpenHour").value = s.court_open_hour;
    $("setCourtCloseHour").value = s.court_close_hour;
    $("setOpenHour").value = s.open_hour;
    $("setCloseHour").value = s.close_hour;
    previewEmail();
  }

  function save() {
    var bkfVal = $("setBreakfastRate") ? Number($("setBreakfastRate").value) : 150;
    var rates = [Number($("setCourtRate").value), Number($("setOpenRate").value), Number($("setPaddleRate").value), Number($("setBallRate").value), bkfVal];
    if (["setCourtRate", "setOpenRate", "setPaddleRate", "setBallRate"].some(function (id) { return $(id).value.trim() === ""; }) || ($("setBreakfastRate") && $("setBreakfastRate").value.trim() === "") || rates.some(function (n) { return !isFinite(n) || n < 0 || n > 1000000 || n % 1 !== 0; }) || rates[0] <= 0 || rates[1] <= 0 || rates[3] <= 0 || rates[4] <= 0) {
      ADMIN.toast("Enter rates in whole pesos. Court, Open Play, Breakfast and Ball rates must be greater than zero; paddle rental may be zero."); return;
    }
    var texts = {};
    var invalidText = false;
    Object.keys(emailFields).forEach(function (status) {
      var text = $(emailFields[status]).value.trim();
      if (!text || text.length > 1600) invalidText = true;
      texts["email_" + status + "_message"] = text;
    });
    texts.email_footer = $("setEmailFooter").value.trim();
    if (invalidText || !texts.email_footer || texts.email_footer.length > 800) {
      ADMIN.toast("Complete each email message (up to 1600 characters) and footer (up to 800)."); return;
    }
    var cOpenH = Number($("setCourtOpenHour").value), cCloseH = Number($("setCourtCloseHour").value);
    var openH = Number($("setOpenHour").value), closeH = Number($("setCloseHour").value);
    if (!(cOpenH >= 0 && cCloseH > cOpenH && cCloseH <= 24)) {
      ADMIN.toast("⚠️ Check the court hours (closing must be after opening)."); return;
    }
    if (!(openH >= 0 && closeH > openH && closeH <= 24)) {
      ADMIN.toast("⚠️ Check the open play hours (end must be after start)."); return;
    }
    var promo = readPromo(openH, closeH);
    if (!promo) return;
    var qr = $("setGcashQr").value.trim();
    if (qr && !D.safeQrUrl(qr)) { ADMIN.toast("Use an HTTPS image URL or a local /assets/ image path."); return; }
    var next = Object.assign({}, settings, texts, promo, {
      gcash_qr_url: qr,
      gcash_number: $("setGcashNumber").value.trim(),
      gcash_name: $("setGcashName").value.trim(),
      court_rate: rates[0],
      openplay_rate: rates[1],
      paddle_rate: rates[2],
      ball_rate: rates[3],
      breakfast_rate: rates[4],
      openplay_sessions: [{ id: "openplay", label: "Open Play", start_hour: openH, end_hour: closeH }],
      paddle_per: $("setPaddlePer").value,
      courts: Number($("setCourts").value) || 3,
      openplay_capacity: Number($("setCapacity").value) || 24,
      court_open_hour: cOpenH,
      court_close_hour: cCloseH,
      open_hour: openH,
      close_hour: closeH
    });
    $("saveSettingsBtn").disabled = true;
    D.saveSettings(next).then(function (res) {
      $("saveSettingsBtn").disabled = false;
      if (res.ok) {
        settings = next;
        $("settingsSaved").hidden = false;
        setTimeout(function () { $("settingsSaved").hidden = true; }, 3000);
        ADMIN.toast("💾 Settings saved!");
      } else {
        console.error(res.error);
        ADMIN.toast("⚠️ Could not save settings (must be logged in as admin).");
      }
    }).catch(function () {
      $("saveSettingsBtn").disabled = false;
      ADMIN.toast("Could not save settings. Please check your connection and try again.");
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    ADMIN.requireLogin(function (user) {
      ADMIN.initShell({ active: "settings" }, user);
      $("setView").hidden = false;
      D.loadSettings().then(function (s) {
        settings = s;
        fillForm(s);
      });
      ["setEmailPending", "setEmailConfirmed", "setEmailCancelled", "setEmailFooter", "setCourtRate", "setPaddleRate"].forEach(function (id) { $(id).addEventListener("input", previewEmail); });
      $("emailPreviewStatus").addEventListener("change", previewEmail);
      $("saveSettingsBtn").addEventListener("click", save);
    });
  });
})();
