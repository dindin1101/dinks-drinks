/* Server-created 3-minute payment window. Works without Google sign-in via per-tab hold token. */
(function () {
  "use strict";
  var D = window.DND, active = null, snapshot = null, refresh = null, validate = null;
  var interval = null, busy = false, offset = 0;
  var CACHE = "dnd_payment_hold_v1";
  var TOKEN_KEY = "dnd_payment_hold_token_v1";

  function makeUuid() {
    if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") return crypto.randomUUID();
    return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, function (c) {
      var r = Math.random() * 16 | 0, v = c === "x" ? r : (r & 0x3 | 0x8);
      return v.toString(16);
    });
  }

  var memToken = null;
  function getHoldToken() {
    if (memToken) return memToken;
    try {
      var existing = sessionStorage.getItem(TOKEN_KEY);
      if (existing && /^[0-9a-f-]{36}$/i.test(existing)) { memToken = existing; return memToken; }
      memToken = makeUuid();
      sessionStorage.setItem(TOKEN_KEY, memToken);
      return memToken;
    } catch (e) {
      memToken = makeUuid();
      return memToken;
    }
  }

  function forget() { try { sessionStorage.removeItem(CACHE); } catch (e) {} }
  function remember(hold, chosen) { try { sessionStorage.setItem(CACHE, JSON.stringify({ id: hold.id, hold_token: hold.hold_token || getHoldToken(), chosen: chosen })); } catch (e) {} }
  var $ = function (id) { return document.getElementById(id); };
  function now() { return Date.now() + offset; }
  function lock(yes) {
    document.querySelectorAll("#courtPanel button,#openPanel button,#openPanel input,#dateInput,.date-chip,#typeCourt,#typeOpen,#paddleYes,#paddleNo,#paddleMinus,#paddlePlus,#paddleQty,#breakfastYes,#breakfastNo,#breakfastMinus,#breakfastPlus,#breakfastQty,#paxInput,#paxMinus,#paxPlus,#courtPax").forEach(function (el) {
      if (yes) { if (el.dataset.holdWasDisabled == null) el.dataset.holdWasDisabled = el.disabled ? "1" : "0"; el.disabled = true; }
      else if (el.dataset.holdWasDisabled != null) { el.disabled = el.dataset.holdWasDisabled === "1"; delete el.dataset.holdWasDisabled; }
    });
  }
  function clear() {
    forget();
    if (interval) clearInterval(interval);
    interval = null;
    lock(false);
    $("gcashBox").hidden = true;
    $("releasePaymentBtn").hidden = true;
    $("paymentHoldClock").hidden = true;
    $("reservePaymentBtn").disabled = false;
    active = null;
  }
  function expire() {
    clear();
    $("paymentHoldStatus").textContent = "Your hold has expired. Do not send payment for this expired hold. If already paid, contact our team with your receipt and hold reference—do not pay again.";
    if (refresh) refresh();
  }
  function tick() {
    if (!active) return;
    var left = Math.ceil((Date.parse(active.expires_at) - now()) / 1000);
    if (left <= 0) return expire();
    $("paymentHoldClock").textContent = "Payment hold: " + Math.floor(left / 60) + ":" + ("0" + left % 60).slice(-2);
    if (left <= 30) $("paymentHoldStatus").textContent = "Your hold is about to expire. If you have not paid, do not start a payment. If already paid, submit promptly; contact our team if the hold expires.";
  }
  function rpc(name, params) {
    return D.getSupabase().then(function (sb) {
      if (!sb && !D.HAS_SUPABASE) {
        if (name === "reserve_payment_hold") return { data: { id: "demo-" + Date.now(), hold_token: getHoldToken(), server_now: new Date().toISOString(), expires_at: new Date(Date.now() + 180000).toISOString(), demo: true } };
        return { data: null };
      }
      if (!sb) throw new Error("Live payment holds are unavailable. Do not send payment.");
      return sb.rpc(name, params);
    }).then(function (res) { if (res.error) throw res.error; return res.data; });
  }
  window.DND_HOLDS = {
    init: function (getSnapshot, onRefresh, validateDetails, restoreSelection) {
      snapshot = getSnapshot; refresh = onRefresh; validate = validateDetails;
      var prepared = false;
      $("paymentReadyConfirm").addEventListener("click", function () {
        $("paymentReadyDialog").close();
        prepared = true;
        $("reservePaymentBtn").click();
        prepared = false;
      });
      $("paymentReadyBack").addEventListener("click", function () { $("paymentReadyDialog").close(); });
      $("reservePaymentBtn").addEventListener("click", function () {
        if (busy || active || !validate()) return;
        var chosen = snapshot();
        if (!chosen || chosen.total <= 0) { $("paymentHoldStatus").textContent = "Select an available slot/session first."; return; }
        if (!prepared) {
          $("paymentReadyDialog").showModal();
          return;
        }
        var params = {
          p_date: chosen.p_date,
          p_type: chosen.p_type,
          p_slots: chosen.p_slots,
          p_start: chosen.p_start,
          p_end: chosen.p_end,
          p_pax: chosen.p_pax,
          p_hold_token: getHoldToken()
        };
        busy = true; lock(true); $("reservePaymentBtn").disabled = true;
        $("paymentHoldStatus").textContent = "Please wait while we check and reserve your selection…";
        rpc("reserve_payment_hold", params).then(function (hold) {
          if (!hold || !hold.id || !hold.expires_at || !hold.server_now) throw new Error("Invalid hold response");
          if (hold.hold_token) {
            memToken = hold.hold_token;
            try { sessionStorage.setItem(TOKEN_KEY, memToken); } catch (e) {}
          }
          active = hold; active.fingerprint = JSON.stringify(chosen);
          remember(hold, chosen);
          offset = Date.parse(hold.server_now) - Date.now();
          lock(true);
          $("paymentHoldRef").textContent = "Hold reference: " + hold.id + ". Keep this if you already paid and need help.";
          $("paymentHoldRef").hidden = false;
          $("paymentHoldClock").hidden = false;
          $("releasePaymentBtn").hidden = false;
          $("gcashBox").hidden = false;
          $("paymentHoldStatus").textContent = "Your selection is held for 3 minutes. Submit your receipt before the countdown ends. Payment is not yet verified.";
          if (hold.demo) {
            $("paymentHoldStatus").textContent = "DEMO HOLD ONLY — do not send real payment. This does not reserve a live court.";
            $("gcashNumber").textContent = "DEMO — do not pay";
            $("gcashName").textContent = "Demo only";
            $("gcashQrBox").hidden = true;
          }
          tick(); if (active) interval = setInterval(tick, 1000);
        }).catch(function (err) {
          lock(false);
          $("reservePaymentBtn").disabled = false;
          var text = String(err.message || "");
          $("paymentHoldStatus").textContent = /TEMPORARILY_HELD/.test(text) ? "Temporarily held by another customer. Payment is not yet verified. Refresh availability and try again after the hold expires." : /SLOT_UNAVAILABLE/.test(text) ? "This slot has already been reserved. Choose another slot. If already paid, contact our team before making another payment." : /OPENPLAY_FULL_OR_HELD/.test(text) ? "Not enough Open Play places: booked or temporarily held. Refresh or choose another session." : /ACTIVE_HOLD_EXISTS/.test(text) ? "You already have an active payment hold. Complete it in the original tab or wait for it to expire. Do not pay again." : /BOOKING_INVALID/.test(text) ? "That schedule is unavailable. Refresh availability and choose an open slot before paying." : "Could not reserve your selection. Check your internet connection and refresh. Do not pay until a valid countdown appears.";
          refresh();
        }).then(function () { busy = false; });
      });
      $("releasePaymentBtn").addEventListener("click", function () {
        if (!active || busy || !window.confirm("Release ONLY if you have not paid. If already paid, do not release; submit the receipt or contact our team.")) return;
        busy = true;
        rpc("release_payment_hold", { p_id: active.id, p_hold_token: getHoldToken() }).then(function () {
          clear(); $("paymentHoldStatus").textContent = "Hold released. Do not pay against the released hold."; refresh();
        }).catch(function () { $("paymentHoldStatus").textContent = "Could not release hold. It remains reserved until the countdown ends. Do not start another payment."; }).then(function () { busy = false; });
      });
      // Resume only the SAME unexpired server hold; never create/extend one on reload.
      var saved = null;
      try { saved = JSON.parse(sessionStorage.getItem(CACHE) || "null"); } catch (e) {}
      if (saved && saved.id && saved.chosen && restoreSelection && D.HAS_SUPABASE) {
        if (saved.hold_token) memToken = saved.hold_token;
        busy = true; $("reservePaymentBtn").disabled = true;
        rpc("my_payment_hold", { p_hold_token: getHoldToken() }).then(function (hold) {
          if (!hold || hold.id !== saved.id) { forget(); return; }
          restoreSelection(saved.chosen);
          if (JSON.stringify(snapshot()) !== JSON.stringify(saved.chosen)) throw new Error("Selection/rate changed");
          active = hold; active.fingerprint = JSON.stringify(saved.chosen);
          offset = Date.parse(hold.server_now) - Date.now();
          lock(true);
          $("paymentHoldRef").textContent = "Hold reference: " + hold.id;
          $("paymentHoldRef").hidden = false;
          $("paymentHoldClock").hidden = false;
          $("releasePaymentBtn").hidden = false;
          $("gcashBox").hidden = false;
          $("paymentHoldStatus").textContent = "Resumed your existing hold. Its original deadline has not been extended. Do not pay again if already paid.";
          tick(); if (active) interval = setInterval(tick, 1000);
        }).catch(function () {
          $("paymentHoldStatus").textContent = "Could not resume your payment hold. If already paid, contact our team before paying again. Hold reference: " + saved.id;
        }).then(function () { busy = false; $("reservePaymentBtn").disabled = !!active; });
      }
      document.addEventListener("visibilitychange", function () { if (!document.hidden) { tick(); if (!active && !busy) refresh(); } });
      setInterval(function () { if (!document.hidden && !busy && !active) refresh(); }, 15000);
    },
    checkSelection: function () {
      if (active && snapshot && JSON.stringify(snapshot()) !== active.fingerprint) {
        clear(); $("paymentHoldStatus").textContent = "Selection changed. Do not pay again if already paid; contact our team. The previous server hold expires at its original deadline.";
      }
      if (active) lock(true);
    },
    valid: function () { return !!active && Date.parse(active.expires_at) > now() && snapshot && JSON.stringify(snapshot()) === active.fingerprint; },
    id: function () { return active && active.id; },
    expire: expire,
    complete: function () { clear(); $("paymentHoldStatus").textContent = "Booking saved. Hold converted to a pending reservation."; },
    availability: function (date) {
      if (!D.HAS_SUPABASE) return Promise.resolve([]);
      return rpc("payment_hold_availability", { p_date: date, p_hold_token: getHoldToken() }).then(function (rows) {
        return (rows || []).filter(function (row) {
          if (!active || !snapshot) return true;
          return row.is_own !== true;
        });
      });
    }
  };
})();
