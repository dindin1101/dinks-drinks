/* Dinks & Drinks Pickleball Zone — customer booking page logic */
(function () {
  "use strict";
  var rescheduleId = new URLSearchParams(location.search).get("reschedule");
  if (rescheduleId && /^[a-f0-9-]{36}$/.test(rescheduleId)) {
    // Complete Supabase callback processing before leaving /booking. Otherwise
    // an implicit-flow token in the URL fragment would be discarded on redirect.
    window.DND.getSupabase().then(function (sb) {
      if (!sb) throw new Error("Live connection required");
      return sb.auth.getSession();
    }).then(function (res) {
      if (res.error) throw res.error;
      location.replace("/reschedule?id=" + encodeURIComponent(rescheduleId));
    }).catch(function () {
      var callbackStatus = document.getElementById("customerAuthStatus");
      if (callbackStatus) callbackStatus.textContent = "Could not complete reschedule sign-in. Reopen your invitation link in Safari or Chrome and try again.";
    });
    return;
  }
  var D = window.DND;
  var $ = function (id) { return document.getElementById(id); };

  var state = {
    settings: null,
    type: "court",                 // "court" | "openplay"
    date: D.isoDate(new Date()),
    selected: {},                  // key "court-hour" -> true
    dayBookings: [],
    dayHolds: [],
    dayBlocks: [],
    dayWalkins: 0,
    sessionId: null,
    pax: 2,
    rentPaddle: false,
    paddleQty: 1,
    withBreakfast: false,
    breakfastQty: 1,
    payment: "gcash",
    lastBookingText: "",
    attemptFingerprint: "",
    attemptRef: ""
  };

  /* ---------- toast ---------- */
  function toast(msg) {
    var t = document.createElement("div");
    t.className = "toast";
      t.setAttribute("role", "status");
      t.setAttribute("aria-live", "polite");
      document.querySelectorAll(".toast").forEach(function (previous) { previous.remove(); });
    t.textContent = msg;
    document.body.appendChild(t);
    setTimeout(function () { t.remove(); }, 2600);
  }

  /* Homepage advertises upcoming/current promo separately from booking-date totals. */
  function applyHomeRates() {
    if (!$("homePromoNotice")) return;
    var base = state.baseSettings || state.settings;
    var todayIso = D.manilaDate(new Date());
    var show = !!base.promo_enabled && todayIso <= base.promo_end;
    var s = show ? D.settingsForDate(base, base.promo_start) : D.settingsForDate(base, todayIso);
    var period = D.friendlyDate(base.promo_start) + " – " + D.friendlyDate(base.promo_end);
    var upcomingOverride = !!base.price_override_enabled && typeof base.price_override_start === "string" && /^\d{4}-\d{2}-\d{2}$/.test(base.price_override_start) && todayIso < base.price_override_start;
    var minP = Number(s.openplay_min_players == null ? 6 : s.openplay_min_players);
    $("homePromoNotice").hidden = !show && !upcomingOverride;
    $("homePromoNotice").textContent = show
      ? "Special promo · " + period + " · By play date. Venue " + D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.court_close_hour) + "." +
        (upcomingOverride ? " Starting " + D.friendlyDate(base.price_override_start) + ": Court " + D.peso(base.price_override_court_rate) + "/hour · Open Play " + D.peso(base.price_override_openplay_rate) + "/person." : "")
      : (upcomingOverride ? "Scheduled rate update starting " + D.friendlyDate(base.price_override_start) + ": Court " + D.peso(base.price_override_court_rate) + "/hour · Open Play " + D.peso(base.price_override_openplay_rate) + "/person." : "");
    ["homeCourtRegular", "homeOpenRegular"].forEach(function (id) { $(id).hidden = !show; });
    $("homeCourtRegular").textContent = "Promo / hour · Effective Dec. 08: " + D.peso(base.court_rate) + "/hour (" + D.hourLabel(base.court_open_hour) + "–" + D.hourLabel(base.court_close_hour) + ").";
    $("homeOpenRegular").textContent = "Promo / person · Effective Dec. 08: " + D.peso(base.openplay_rate) + "/person outside promo dates (min. " + minP + " players).";
    $("rateCourt").textContent = D.peso(s.court_rate);
    $("rateOpen").textContent = D.peso(s.openplay_rate);
    $("chipCourtRate").textContent = D.peso(s.court_rate) + "/hr";
    $("chipOpenRate").textContent = D.peso(s.openplay_rate) + "/pax";
    $("homeCourtAllocation").textContent = Number(s.courts) < 3 ? "Court 1 rental · Court 3 Coming soon" : "Courts 1 & 3 all day · Court 2 rental " + D.hourShort(s.court_open_hour) + "–" + D.hourShort(s.open_hour);
    $("homeCourtHours").textContent = D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.court_close_hour) + " · Full-hour slots";
    $("homeOpenHours").textContent = "Court 2 · " + D.hourLabel(s.open_hour) + "–" + D.hourLabel(s.close_hour);
    if ($("homeOpenMinLine")) $("homeOpenMinLine").textContent = "Minimum of " + minP + " players required for session to proceed";
    if ($("promoBanner")) {
      $("promoBanner").hidden = !show;
      if (show) $("promoBanner").querySelector(".wrap").textContent = "SPECIAL PROMO · " + period + " · Court " + D.peso(s.court_rate) + "/hour · Open Play " + D.peso(s.openplay_rate) + "/person · Venue " + D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.court_close_hour) + ". Paddle and ball charges are separate.";
    }
  }

  function watchHomeDay() {
    var shownDay = D.manilaDate(new Date());
    function check() {
      if (document.hidden) return;
      var today = D.manilaDate(new Date());
      if (today === shownDay) return;
      shownDay = today;
      // Date-effective values change immediately; refresh saved settings too.
      applyHomeRates();
      D.loadSettings().then(function (settings) { state.baseSettings = settings; applyHomeRates(); }).catch(function () {});
    }
    setInterval(check, 1000);
    document.addEventListener("visibilitychange", check);
  }

  /* ---------- static texts from settings ---------- */
  function applySettingsTexts() {
    var s = state.settings;
    var openSpan = D.hourLabel(s.open_hour) + "–" + D.hourLabel(s.close_hour);
    var minP = Number(s.openplay_min_players == null ? 6 : s.openplay_min_players);
    var thuNotice = s.thursday_active ? " Thursday schedule: Venue closed 6:00–8:00 PM; Open Play is " + openSpan + "." : "";
    var poLabel = s.price_override_active
      ? "Scheduled price override active for " + D.friendlyDate(state.date) + " (effective " + D.friendlyDate(s.price_override_start) + (s.price_override_end ? " – " + D.friendlyDate(s.price_override_end) : " onwards") + "): Court " + D.peso(s.court_rate) + "/hour · Open Play " + D.peso(s.openplay_rate) + "/person (min. " + minP + " players)."
      : "Regular rates apply to this booking date (effective Dec. 08, 2026): Court " + D.peso(s.court_rate) + "/hour · Open " + D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.court_close_hour) + "; Open Play " + D.peso(s.openplay_rate) + "/person (" + openSpan + ", min. " + minP + " players).";
    if ($("promoBanner")) $("promoBanner").hidden = !s.promo_enabled || D.isoDate(new Date()) > s.promo_end;
    if ($("selectedRateNotice")) $("selectedRateNotice").textContent = (s.promo_active ? "Soft opening promo applied for this booking date: court ₱150/hour; Open Play ₱100/person. Rental 4 PM–12 midnight. Last full-hour rental: 11 PM–12 midnight. Two courts open: Court 1 rental, Court 2 Open Play " + openSpan + "; Court 3 unavailable. Effective Dec. 08, 2026: Court " + D.peso((state.baseSettings || s).court_rate) + "/hour (" + D.hourLabel((state.baseSettings || s).court_open_hour) + "–" + D.hourLabel((state.baseSettings || s).court_close_hour) + "); Open Play " + D.peso((state.baseSettings || s).openplay_rate) + "/person." : poLabel) + thuNotice;
    if ($("comingSoonLegend")) $("comingSoonLegend").hidden = Number(s.courts) >= 3;
    if ($("closedLegend")) $("closedLegend").hidden = !s.thursday_active && !(state.dayBlocks && state.dayBlocks.length);
    if ($("chipCourtRate")) $("chipCourtRate").textContent = D.peso(s.court_rate) + "/hr";
    if ($("chipOpenRate")) $("chipOpenRate").textContent = D.peso(s.openplay_rate) + "/pax";
    if ($("chipPaddleRate")) $("chipPaddleRate").textContent = D.peso(s.paddle_rate) + (s.paddle_per === "hour" ? "/hr" : "/booking");
    if ($("chipCourtHours")) $("chipCourtHours").textContent = "Court 1 · " + D.hourLabel(s.court_open_hour) + " – " + D.hourLabel(s.court_close_hour);
    if ($("chipOpenHours")) $("chipOpenHours").textContent = (s.promo_active || s.rental_courts_1_3 ? "Court 2 · " : "Courts 2 & 3 · ") + D.hourLabel(s.open_hour) + " – " + D.hourLabel(s.close_hour);
    if ($("rateCourt")) $("rateCourt").textContent = D.peso(s.court_rate);
    if ($("rateOpen")) $("rateOpen").textContent = D.peso(s.openplay_rate);
    if ($("paddlePriceUnit")) $("paddlePriceUnit").textContent = s.paddle_per === "hour" ? " / paddle / hour" : " / paddle / booking";
    if ($("courtHoursHint")) $("courtHoursHint").textContent = (s.promo_active ? "December 1–7: Court 1 rental 4 PM–12 midnight (full-hour slots); Court 2 Open Play " + openSpan + "; Court 3 unavailable. Last rental slot: 11 PM–12 midnight. Full-hour rentals only." : (s.rental_courts_1_3 ? "Courts 1 & 3 rental: " + D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.court_close_hour) + " · Court 2 rental: " + D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.open_hour) + " (Open Play " + openSpan + "). Full-hour rentals only." : "Court 1 rental: " + D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.court_close_hour) + ". Court 2 Open Play " + openSpan + ". Full-hour rentals only.")) + (s.thursday_active ? " Closed 6:00–8:00 PM on Thursdays." : "");
    if ($("courtRateNotice")) $("courtRateNotice").textContent = (s.promo_active ? "Special rate · Dec. 01–07, 2026: " + D.peso(s.court_rate) + "/court/hour. Court 1 rental · Court 2 Open Play · Court 3 coming soon." : "Rental rate for " + D.friendlyDate(state.date) + ": " + D.peso(s.court_rate) + "/court/hour." + (Number(s.courts) < 3 ? " Court 3 is coming soon." : " Courts 1 & 3 rental all day · Court 2 rental " + D.hourLabel(s.court_open_hour) + "–" + D.hourLabel(s.open_hour) + ", Open Play " + openSpan + ".")) + (s.thursday_active ? " Closed 6:00–8:00 PM on Thursdays." : "");
    if ($("openPlayHint")) {
      $("openPlayHint").hidden = !s.thursday_active;
      $("openPlayHint").textContent = s.thursday_active ? "Thursday schedule: Venue is closed 6:00–8:00 PM. Open Play runs " + openSpan + "." : "";
    }
    if ($("rateBall")) $("rateBall").textContent = D.peso(s.ball_rate);
    if ($("bookingBallRate")) $("bookingBallRate").textContent = D.peso(s.ball_rate);
    if ($("ratePaddle")) $("ratePaddle").textContent = D.peso(s.paddle_rate);
    if ($("paddleBenefitHint")) $("paddleBenefitHint").textContent = D.peso(s.paddle_rate) + " per paddle" + (s.paddle_per === "hour" ? " / hour" : "") + " — includes a free practice ball.";
    var bRate = Number(s.breakfast_rate == null ? 150 : s.breakfast_rate);
    if ($("homeBreakfastRate")) $("homeBreakfastRate").textContent = "+" + D.peso(bRate);
    if ($("breakfastBenefitHint")) $("breakfastBenefitHint").textContent = "Available for 5:00–8:00 AM court rentals — +" + D.peso(bRate) + " per breakfast order.";
    if ($("breakfastYes")) $("breakfastYes").textContent = "✅ Yes, with breakfast (+" + D.peso(bRate) + "/order)";
    if ($("breakfastRateHint")) $("breakfastRateHint").textContent = "(" + D.peso(bRate) + " per order)";
    if ($("typeCourtSub")) $("typeCourtSub").textContent = D.peso(s.court_rate) + " per court / hour";
    if ($("typeOpenSub")) $("typeOpenSub").textContent = D.peso(s.openplay_rate) + " / pax · min. " + minP + " players";
    if ($("paddleRateHint")) $("paddleRateHint").textContent = "(" + D.peso(s.paddle_rate) + " each · with free practice ball" +
      (s.paddle_per === "hour" ? " / hour" : "") + ")";
    if ($("gcashNumber")) $("gcashNumber").textContent = s.gcash_number;
    if ($("gcashName")) $("gcashName").textContent = s.gcash_name;
    if ($("fbBtn")) $("fbBtn").href = s.facebook_url;
    if ($("messengerBtn")) $("messengerBtn").href = s.messenger_url;
    if ($("gcashQrBox")) {
      var qr = s.gcash_qr_url || D.DEFAULT_SETTINGS.gcash_qr_url;
      var qrBox = $("gcashQrBox"), qrImage = $("gcashQrImage");
      qrBox.hidden = !D.safeQrUrl(qr);
      if (D.safeQrUrl(qr)) {
        $("gcashQrDownload").href = qr;
        qrBox.ontoggle = function () {
          if (qrBox.open && qrImage.getAttribute("src") !== qr) {
            $("gcashQrError").hidden = true;
            qrImage.hidden = false;
            qrImage.src = qr;
          }
        };
        qrImage.onerror = function () { qrImage.hidden = true; $("gcashQrError").hidden = false; };
      }
    }
    applyHomeRates();
    if (!D.HAS_SUPABASE) $("demoBanner").hidden = false;
  }

  /* ---------- date chips ---------- */
  function buildDateChips() {
    var box = $("dateChips");
    box.innerHTML = "";
    var today = new Date();
    for (var i = 0; i < 14; i++) {
      (function (d) {
        var iso = D.isoDate(d);
        var b = document.createElement("button");
        b.type = "button";
        b.className = "date-chip" + (iso === state.date ? " is-active" : "");
        b.dataset.date = iso;
        b.innerHTML =
          '<span class="d-dow">' + (i === 0 ? "Today" : d.toLocaleDateString("en-PH", { weekday: "short" })) + "</span>" +
          '<span class="d-num">' + d.getDate() + "</span>" +
          '<span class="d-mon">' + d.toLocaleDateString("en-PH", { month: "short" }) + "</span>";
        b.addEventListener("click", function () { setDate(iso); });
        box.appendChild(b);
      })(new Date(today.getFullYear(), today.getMonth(), today.getDate() + i));
    }
    var inp = $("dateInput");
    inp.min = D.isoDate(today);
    inp.value = state.date;
    $("selDateLabel").textContent = D.friendlyDate(state.date);
  }

  function setDate(iso) {
    state.date = iso;
    state.settings = D.settingsForDate(state.baseSettings, iso);
    applySettingsTexts();
    state.selected = {};
    document.querySelectorAll(".date-chip").forEach(function (c) {
      c.classList.toggle("is-active", c.dataset.date === iso);
    });
    $("dateInput").value = iso;
    $("selDateLabel").textContent = D.friendlyDate(iso);
    refreshAvailability();
  }

  /* ---------- availability ---------- */
  function bookedSlotSet() {
    var set = {};
    state.dayBookings.forEach(function (b) {
      if (b.booking_type !== "court") return;
      (b.slots || []).forEach(function (sl) { set[sl.court + "-" + sl.hour] = true; });
    });
    return set;
  }
  function openPlayTaken(session) {
    var n = Math.max(0, Number(state.dayWalkins || 0));
    state.dayBookings.concat(state.dayHolds || []).forEach(function (b) {
      if (b.booking_type === "openplay" && Number(b.start_hour) === session.start_hour) {
        n += Number(b.pax || 0);
      }
    });
    return n;
  }
  function isPastSlot(hour) {
    var now = new Date();
    if (state.date !== D.isoDate(now)) return false;
    return hour <= now.getHours();
  }

  function refreshAvailability() {
    $("slotGrid").innerHTML = '<p class="hint">⏳ Loading availability…</p>';
    return Promise.all([
      D.fetchAvailability(state.date, state.settings),
      window.DND_HOLDS ? window.DND_HOLDS.availability(state.date) : Promise.resolve([]),
      D.fetchBlocks ? D.fetchBlocks(state.date) : Promise.resolve([]),
      D.fetchWalkins ? D.fetchWalkins(state.date) : Promise.resolve(0)
    ]).then(function (result) {
      state.dayBookings = result[0] || [];
      state.dayHolds = result[1] || [];
      state.dayBlocks = result[2] || [];
      state.dayWalkins = Math.max(0, Number(result[3] || 0));
      if ($("closedLegend")) $("closedLegend").hidden = !state.settings.thursday_active && !state.dayBlocks.length;
      Object.keys(state.selected).forEach(function (k) {
        var p = k.split("-");
        if (D.slotBlockLabel && D.slotBlockLabel(state.dayBlocks, "court", Number(p[0]), Number(p[1]))) delete state.selected[k];
      });
      renderSlotGrid();
      renderSessions();
      renderSummary();
    }).catch(function (err) {
      $("slotGrid").textContent = "Availability could not load. Please refresh before choosing a slot.";
      state.selected = {};
      showError(err.message);
    });
  }

  /* ---------- slot grid (court rental) ---------- */
  function renderSlotGrid() {
    var s = state.settings;
    var grid = $("slotGrid");
    var booked = bookedSlotSet();
    var held = {};
    (state.dayHolds || []).forEach(function (b) {
      if (b.booking_type !== "court" || new Date(b.expires_at).getTime() <= Date.now()) return;
      (b.slots || []).forEach(function (sl) { held[sl.court + "-" + sl.hour] = true; });
    });
    var displayCourts = Math.max(3, Number(s.courts));
    grid.style.gridTemplateColumns = "88px repeat(" + displayCourts + ", minmax(0, 1fr))";
    var html = '<div></div>';
    for (var c = 1; c <= displayCourts; c++) html += '<div class="slot-head">Court ' + c + (c > s.courts ? '<small>Coming soon</small>' : "") + "</div>";
    for (var h = s.court_open_hour; h + 1 <= s.court_close_hour; h++) {
      html += '<div class="slot-time">' + D.hourShort(h) + "–" + D.hourShort(h + 1) + "</div>";
      for (var cc = 1; cc <= displayCourts; cc++) {
        var key = cc + "-" + h;
        var cls = "slot-btn", label = D.peso(s.court_rate), dis = "";
        var overrideLabel = D.slotBlockLabel && D.slotBlockLabel(state.dayBlocks, "court", cc, h);
        if (cc > s.courts) { cls += " is-coming-soon"; label = "Coming soon"; dis = " disabled"; }
        else if (overrideLabel) { cls += " is-closed"; label = D.esc(overrideLabel); dis = " disabled"; }
        else if (D.venueBlocked && D.venueBlocked(s, h)) { cls += " is-closed"; label = "Closed"; dis = " disabled"; }
        else if (D.rentalBlocked(s, cc, h)) { cls += " is-openplay"; label = "Open Play court"; dis = " disabled"; }
        else if (booked[key]) { cls += " is-booked"; label = "Booked"; dis = " disabled"; }
        else if (held[key]) { cls += " is-held"; label = "Temporarily held"; dis = " disabled"; }
        else if (isPastSlot(h)) { cls += " is-past"; label = "Past"; dis = " disabled"; }
        else if (state.selected[key]) { cls += " is-selected"; label = "✓ " + D.peso(s.court_rate); }
        html += '<button type="button" class="' + cls + '" data-key="' + key + '"' + dis + ">" + label + "</button>";
      }
    }
    grid.innerHTML = html;
    grid.querySelectorAll(".slot-btn:not(:disabled)").forEach(function (btn) {
      btn.addEventListener("click", function () {
        var k = btn.dataset.key;
        if (state.selected[k]) delete state.selected[k]; else state.selected[k] = true;
        renderSlotGrid();
        renderSummary();
      });
    });
    var n = Object.keys(state.selected).length;
    var msg = $("slotMsg");
    if (state.type === "court") {
      msg.hidden = false;
      msg.className = "hint";
      msg.textContent = n === 0
        ? "No slot selected yet — tap a green slot above."
        : "✅ " + n + " hour-slot" + (n > 1 ? "s" : "") + " selected.";
    } else msg.hidden = true;
  }

  /* ---------- open play sessions ---------- */
  function renderSessions() {
    var s = state.settings;
    var box = $("sessionList");
    box.innerHTML = "";
    var sessions = D.adjustSessionsForBlocks ? D.adjustSessionsForBlocks(s.openplay_sessions, state.dayBlocks) : s.openplay_sessions;
    if (!sessions.length) {
      var closedCard = document.createElement("button");
      closedCard.type = "button";
      closedCard.className = "session-card is-full";
      closedCard.disabled = true;
      closedCard.innerHTML = '<span class="s-label">Open Play</span><span class="s-time">Unavailable on this date</span><span class="s-spots">🔴 Closed / Reserved</span>';
      box.appendChild(closedCard);
      syncOpenPlayMinNotice();
      return;
    }
    var minP = Number(s.openplay_min_players == null ? 6 : s.openplay_min_players);
    sessions.forEach(function (sess) {
      var taken = openPlayTaken(sess);
      var left = Math.max(0, s.openplay_capacity - taken);
      var past = state.date === D.isoDate(new Date()) && Number(sess.end_hour) < 24 && sess.end_hour <= new Date().getHours();
      var full = left <= 0 || past;
      var spotsText = past
        ? "⏱ Session ended"
        : full
        ? "🔴 Full (" + s.openplay_capacity + "/" + s.openplay_capacity + ")"
        : taken >= minP
        ? "🟢 " + taken + " joined — Open Play ON! (" + left + " slots left)"
        : "🟡 " + taken + "/" + minP + " min players joined · " + left + " slots left";
      var b = document.createElement("button");
      b.type = "button";
      b.className = "session-card" + (state.sessionId === sess.id ? " is-active" : "") + (full ? " is-full" : "");
      b.innerHTML =
        '<span class="s-label">' + D.esc(sess.label) + " (Min. " + minP + " players)</span>" +
        '<span class="s-time">' + D.hourLabel(sess.start_hour) + " – " + D.hourLabel(sess.end_hour) + "</span>" +
        '<span class="s-spots">' + spotsText + "</span>";
      if (!full) b.addEventListener("click", function () {
        state.sessionId = sess.id;
        renderSessions(); renderSummary();
      });
      box.appendChild(b);
    });
    syncOpenPlayMinNotice();
  }

  function syncOpenPlayMinNotice() {
    var box = $("openPlayMinNotice");
    if (!box || !state.settings) return;
    var s = state.settings;
    var minP = Number(s.openplay_min_players == null ? 6 : s.openplay_min_players);
    var sessions = D.adjustSessionsForBlocks ? D.adjustSessionsForBlocks(s.openplay_sessions, state.dayBlocks) : (s.openplay_sessions || []);
    var sess = sessions.find(function (x) { return x.id === state.sessionId; }) || sessions[0] || null;
    if (!sess) {
      box.hidden = true;
      return;
    }
    box.hidden = false;
    var taken = openPlayTaken(sess);
    var projected = taken + Number(state.pax || 1);
    var needed = Math.max(0, minP - projected);
    if (taken >= minP) {
      box.textContent = "✅ Minimum of " + minP + " players already reached (" + taken + " joined, online + walk-ins) — Open Play is ON! Solo players welcome, we'll rotate you in (" + D.peso(s.openplay_rate) + "/player).";
    } else if (projected >= minP) {
      box.textContent = "🎉 Currently " + taken + "/" + minP + " players joined (online + walk-ins) — adding your " + state.pax + " pax meets the " + minP + "-player minimum so Open Play pushes through! (" + D.peso(s.openplay_rate) + "/player)";
    } else {
      box.textContent = "👥 Solo player with no companion? Welcome! You'll be rotated with other online + walk-in players (" + D.peso(s.openplay_rate) + "/player). Open Play requires at least " + minP + " total players (online + walk-ins) for the " + D.hourLabel(sess.start_hour) + "–" + D.hourLabel(sess.end_hour) + " session to proceed — currently " + taken + "/" + minP + " joined (" + projected + "/" + minP + " with your booking — " + needed + " more needed).";
    }
  }

  /* ---------- totals & summary ---------- */
  function selectedSlotsArr() {
    return Object.keys(state.selected).map(function (k) {
      var p = k.split("-");
      return { court: Number(p[0]), hour: Number(p[1]) };
    }).sort(function (a, b) { return a.court - b.court || a.hour - b.hour; });
  }
  function slotSummaryText(slots) {
    var byCourt = {};
    slots.forEach(function (sl) { (byCourt[sl.court] = byCourt[sl.court] || []).push(sl.hour); });
    var parts = [];
    Object.keys(byCourt).sort().forEach(function (c) {
      var hrs = byCourt[c].sort(function (a, b) { return a - b; });
      var ranges = [], start = hrs[0], prev = hrs[0];
      for (var i = 1; i <= hrs.length; i++) {
        if (hrs[i] === prev + 1) { prev = hrs[i]; continue; }
        ranges.push(D.hourShort(start) + "–" + D.hourShort(prev + 1));
        start = hrs[i]; prev = hrs[i];
      }
      parts.push("Court " + c + ": " + ranges.join(", "));
    });
    return parts.join(" · ");
  }
  function currentSession() {
    var sessions = D.adjustSessionsForBlocks ? D.adjustSessionsForBlocks(state.settings.openplay_sessions, state.dayBlocks) : state.settings.openplay_sessions;
    return sessions.find(function (x) { return x.id === state.sessionId; }) || null;
  }
  function morningEligible() {
    return state.type === "court" && D.hasMorningSlot && D.hasMorningSlot(selectedSlotsArr());
  }
  function syncBreakfastPanel() {
    var panel = $("breakfastPanel");
    if (!panel) return;
    panel.hidden = !morningEligible();
  }
  function computeTotals() {
    var s = state.settings;
    var bRate = Number(s.breakfast_rate == null ? 150 : s.breakfast_rate);
    var t = { court: 0, paddle: 0, breakfast: 0, withBreakfast: false, breakfastQty: 0, total: 0, hours: 0, desc: "" };
    if (state.type === "court") {
      var slots = selectedSlotsArr();
      t.hours = slots.length;
      t.court = slots.length * s.court_rate;
      t.desc = slots.length ? slotSummaryText(slots) : "No slot selected";
      if (state.withBreakfast && D.hasMorningSlot && D.hasMorningSlot(slots)) {
        t.withBreakfast = true;
        t.breakfastQty = state.breakfastQty;
        t.breakfast = state.breakfastQty * bRate;
      }
    } else {
      var sess = currentSession();
      t.hours = sess ? (sess.end_hour - sess.start_hour) : 0;
      t.court = state.pax * s.openplay_rate;
      t.desc = sess ? sess.label + " " + D.hourShort(sess.start_hour) + "–" + D.hourShort(sess.end_hour) : "No session selected";
    }
    if (state.rentPaddle) {
      t.paddle = state.paddleQty * s.paddle_rate * (s.paddle_per === "hour" ? Math.max(1, t.hours) : 1);
    }
    t.total = t.court + t.paddle + t.breakfast;
    return t;
  }

  function row(dt, dd) {
    return '<div class="row"><dt>' + dt + "</dt><dd>" + dd + "</dd></div>";
  }
  function renderSummary() {
    syncBreakfastPanel();
    syncOpenPlayMinNotice();
    if (window.DND_HOLDS) window.DND_HOLDS.checkSelection();
    var s = state.settings;
    var bRate = Number(s.breakfast_rate == null ? 150 : s.breakfast_rate);
    var minP = Number(s.openplay_min_players == null ? 6 : s.openplay_min_players);
    var t = computeTotals();
    var html = "";
    html += row("Type", state.type === "court" ? "🏟️ Court Rental" : "👥 Open Play");
    html += row("Date", D.friendlyDate(state.date));
    if (state.type === "court") {
      html += row("Court &amp; time", D.esc(t.desc));
      html += row("Court fee", t.hours + " hr × " + D.peso(s.court_rate) + " = " + D.peso(t.court));
    } else {
      var sess = currentSession();
      var taken = sess ? openPlayTaken(sess) : 0;
      var projected = taken + Number(state.pax || 0);
      html += row("Session", D.esc(t.desc));
      html += row("Session threshold", projected >= minP ? "✅ " + projected + "/" + minP + " min met" : "⏳ " + projected + "/" + minP + " min players");
      html += row("Open play fee", state.pax + " pax × " + D.peso(s.openplay_rate) + " = " + D.peso(t.court));
    }
    html += row("Rent paddle?", state.rentPaddle ? "Yes — " + state.paddleQty + " paddle(s) (with free practice ball)" : "No");
    if (state.rentPaddle) html += row("Paddle fee", D.peso(t.paddle));
    if (morningEligible()) {
      html += row("With breakfast?", t.withBreakfast ? "Yes — " + t.breakfastQty + " order(s)" : "No");
      if (t.withBreakfast) html += row("Breakfast add-on", t.breakfastQty + " × " + D.peso(bRate) + " = " + D.peso(t.breakfast));
    }
    html += row("Payment", state.payment === "gcash" ? "📱 GCash" : "🧾 Over the Counter");
    $("summaryBody").innerHTML = html;
    $("summaryTotal").textContent = D.peso(t.total);
    $("gcashAmount").textContent = D.peso(t.total);
  }

  /* ---------- type / paddle / payment toggles ---------- */
  function setType(type) {
    state.type = type;
    $("typeCourt").classList.toggle("is-active", type === "court");
    $("typeOpen").classList.toggle("is-active", type === "openplay");
    $("courtPanel").hidden = type !== "court";
    $("openPanel").hidden = type !== "openplay";
    $("playersCourtRow").hidden = type !== "court";
    renderSlotGrid();
    renderSummary();
  }
  function setRentPaddle(yes) {
    state.rentPaddle = yes;
    $("paddleYes").classList.toggle("is-active", yes);
    $("paddleNo").classList.toggle("is-active", !yes);
    $("paddleQtyRow").hidden = !yes;
    renderSummary();
  }
  function setWithBreakfast(yes) {
    state.withBreakfast = yes;
    if ($("breakfastYes")) $("breakfastYes").classList.toggle("is-active", yes);
    if ($("breakfastNo")) $("breakfastNo").classList.toggle("is-active", !yes);
    if ($("breakfastQtyRow")) $("breakfastQtyRow").hidden = !yes;
    renderSummary();
  }
  function bindSteppers(inputId, minusId, plusId, get, set) {
    var inp = $(inputId);
    function commit(v) {
      v = Math.max(Number(inp.min || 1), Math.min(Number(inp.max || 99), Math.floor(v) || 1));
      inp.value = v;
      set(v);
      renderSummary();
    }
    $(minusId).addEventListener("click", function () { commit(get() - 1); });
    $(plusId).addEventListener("click", function () { commit(get() + 1); });
    inp.addEventListener("change", function () { commit(Number(inp.value)); });
  }

  /* ---------- submit ---------- */
  function showError(msg) {
    var e = $("formError");
    e.hidden = true;
    e.textContent = msg || "";
    if (msg) {
      var notice = $("bookingNotice");
      if (!notice) {
        notice = document.createElement("dialog");
        notice.id = "bookingNotice";
        notice.className = "booking-notice";
        notice.setAttribute("aria-labelledby", "bookingNoticeTitle");
        notice.setAttribute("aria-describedby", "bookingNoticeMessage");
        notice.innerHTML = '<h2 id="bookingNoticeTitle">Please check your booking</h2><p id="bookingNoticeMessage"></p><button type="button" class="btn btn-dark" autofocus>Okay, review booking</button>';
        document.body.appendChild(notice);
        notice.querySelector("button").addEventListener("click", function () {
          if (typeof notice.close === "function" && notice.open) notice.close();
          else notice.removeAttribute("open");
          var backdrop = $("bookingNoticeBackdrop");
          if (backdrop) backdrop.remove();
        });
      }
      $("bookingNoticeMessage").textContent = msg;
      var nativeOpened = false;
      if (typeof notice.showModal === "function") {
        try { if (!notice.open) notice.showModal(); nativeOpened = true; } catch (err) { /* Centered fallback below. */ }
      }
      if (!nativeOpened) {
        if (!$("bookingNoticeBackdrop")) {
          var backdrop = document.createElement("div");
          backdrop.id = "bookingNoticeBackdrop";
          backdrop.className = "booking-notice-backdrop";
          document.body.appendChild(backdrop);
        }
        notice.setAttribute("open", "");
        notice.setAttribute("role", "alertdialog");
        notice.setAttribute("aria-modal", "true");
        var okay = notice.querySelector("button");
        if (okay.focus) okay.focus();
      }
    }
  }

  function submitBooking() {
    if ($("confirmBtn").disabled) return;
    if (!window.DND_HOLDS || !window.DND_HOLDS.valid()) return showError("Reserve your slot before paying. If you already paid, contact our team before making another payment.");
    showError("");
    var protection;
    try { protection = window.DND_SECURITY.read(); }
    catch (err) { return showError(err.message); }
    var s = state.settings;
    var t = computeTotals();
    var name = D.properName($("custName").value);
    $("custName").value = name;
    var nickname = D.properName($("publicNickname").value);
    $("publicNickname").value = nickname;
    if (nickname.length < 2 || nickname.length > 30 || /[\x00-\x1f\x7f]/.test(nickname)) return showError("Enter a public nickname or team name (2–30 characters).");
    var mobile = $("custMobile").value.replace(/[\s\-()]/g, "");
    if (/^639\d{9}$/.test(mobile)) mobile = "+" + mobile;
    var email = $("custEmail").value.trim().toLowerCase();
    if (email.length > 254 || !/^[A-Za-z0-9._%+!\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$/.test(email)) return showError("Please enter a valid email address for booking updates.");
    var notes = $("custNotes").value.trim();
    var gcashRef = $("gcashRef").value.trim();
    if (state.payment === "gcash" && !$("gcashProof").files[0]) return showError("Please upload your GCash payment receipt.");

    if (state.type === "court" && t.hours === 0) return showError("Please select at least one court time slot (Step 3).");
    if (state.type === "openplay" && !currentSession()) return showError("Please pick an Open Play session (Step 3).");
    if (state.type === "openplay") {
      var sess0 = currentSession();
      var left = s.openplay_capacity - openPlayTaken(sess0);
      if (state.pax > left) return showError("Only " + left + " slot(s) left in that session. Please reduce players or pick another session.");
    }
    if (state.rentPaddle && state.paddleQty < 1) return showError("Please choose how many paddles to rent.");
    if (name.length < 2) return showError("Please enter your full name.");
    if (!/^09\d{9}$/.test(mobile)) return showError("Please enter a valid PH mobile number (11 digits starting with 09).");
    if (state.payment === "gcash" && gcashRef.replace(/\D/g, "").length < 6)
      return showError("Please send your GCash payment first, then enter the GCash Reference Number.");
    if (t.total <= 0) return showError("Total is ₱0 — please complete your selection.");

    var btn = $("confirmBtn");
    btn.disabled = true;
    btn.textContent = "⏳ Saving booking…";

    // re-check availability right before saving (avoids most double-bookings)
    D.fetchAvailability(state.date, s).then(function (rows) {
      state.dayBookings = rows || [];
      if (state.type === "court") {
        var booked = bookedSlotSet();
        var conflict = selectedSlotsArr().some(function (sl) { return booked[sl.court + "-" + sl.hour]; });
        if (conflict) {
          btn.disabled = false; btn.textContent = "Submit booking for review";
          state.selected = {};
          renderSlotGrid(); renderSummary();
          return showError("One of your slots was just booked. Choose another slot. If you already paid, contact us with your GCash reference before paying again.");
        }
      }

      var slots = selectedSlotsArr();
      var sess = currentSession();
      if (state.type === "openplay" && state.pax > s.openplay_capacity - openPlayTaken(sess)) {
        btn.disabled = false; btn.textContent = "Submit booking for review";
        renderSessions(); renderSummary();
        return showError("Open Play availability has changed. Reduce players or choose another date. If already paid, contact us before paying again.");
      }
      var booking = {
        id: D.uid(),
        booking_ref: D.makeRef(),
        customer_name: name,
        public_nickname: nickname,
        customer_email: email,
        mobile: mobile,
        booking_type: state.type,
        date: state.date,
        court_number: state.type === "court" && slots.length ? slots[0].court : null,
        start_hour: state.type === "court" ? Math.min.apply(null, slots.map(function (x) { return x.hour; })) : sess.start_hour,
        end_hour: state.type === "court" ? Math.max.apply(null, slots.map(function (x) { return x.hour; })) + 1 : sess.end_hour,
        slots: state.type === "court" ? slots : [],
        pax: state.type === "openplay" ? state.pax : (Number($("courtPax").value) || null),
        rent_paddle: state.rentPaddle,
        paddle_qty: state.rentPaddle ? state.paddleQty : 0,
        with_breakfast: t.withBreakfast,
        breakfast_qty: t.withBreakfast ? t.breakfastQty : 0,
        court_amount: t.court,
        paddle_amount: t.paddle,
        breakfast_amount: t.breakfast,
        total_amount: t.total,
        payment_method: state.payment,
        gcash_ref: state.payment === "gcash" ? gcashRef : null,
        payment_hold_id: window.DND_HOLDS.id(),
        status: "pending",
        notes: notes,
        created_at: new Date().toISOString()
      };

      // Keep the same reference for an unchanged retry after a lost response.
      var fingerprintData = Object.assign({}, booking);
      delete fingerprintData.id;
      delete fingerprintData.booking_ref;
      delete fingerprintData.created_at;
      var fingerprint = JSON.stringify(fingerprintData);
      if (state.attemptFingerprint !== fingerprint) {
        state.attemptFingerprint = fingerprint;
        state.attemptRef = booking.booking_ref;
      }
      booking.booking_ref = state.attemptRef;

      return window.DND_SECURITY.protect().then(function (verified) { return D.createBooking(booking, verified); }).then(function (res) {
        window.DND_SECURITY.reset();
        btn.disabled = false; btn.textContent = "Submit booking for review";
        if (!res.ok) {
          console.error(res.error);
          if (res.error && res.error.code === "HOLD_EXPIRED") window.DND_HOLDS.expire();
          if (res.error && (res.error.code === "SLOT_UNAVAILABLE" || res.error.code === "OPENPLAY_FULL")) {
            state.selected = {};
            refreshAvailability();
          }
          return showError(res.error && res.error.message || "Could not confirm your booking. Contact us before retrying if you already paid.");
        }
        window.DND_HOLDS.complete();
        showSuccess(booking, t);
      });
    }).catch(function (err) {
      console.error(err);
      window.DND_SECURITY.reset();
      btn.disabled = false; btn.textContent = "Submit booking for review";
      showError(err.message || "Connection problem while saving. Please try again.");
    });
  }

  function showSuccess(b) {
    var s = state.settings;
    $("bookingApp").hidden = true;
    $("successView").hidden = false;
    $("successRef").textContent = b.booking_ref;
    $("successStatus").textContent = b.payment_method === "gcash"
      ? "Salamat, " + b.customer_name.split(" ")[0] + "! Your slot is reserved — we'll confirm once your GCash payment is verified. Show this code when you arrive:"
      : "Salamat, " + b.customer_name.split(" ")[0] + "! Your slot is reserved — please pay at the counter before your game and arrive 15 minutes early. Show this code when you arrive:";
    var when = b.booking_type === "court" ? slotSummaryText(b.slots)
      : currentSession().label + " " + D.hourShort(b.start_hour) + "–" + D.hourShort(b.end_hour) + " · " + b.pax + " pax";
    var html = "";
    html += row("Name", D.esc(b.customer_name));
    html += row("Mobile", D.esc(b.mobile));
    html += row("Type", b.booking_type === "court" ? "🏟️ Court Rental" : "👥 Open Play");
    html += row("Date", D.friendlyDate(b.date));
    html += row("Schedule", D.esc(when));
    html += row("Rent paddle", b.rent_paddle ? "Yes — " + b.paddle_qty + " paddle(s) (" + D.peso(b.paddle_amount) + ")" : "No");
    if (b.with_breakfast) html += row("With breakfast", "Yes — " + b.breakfast_qty + " order(s) (" + D.peso(b.breakfast_amount) + ")");
    html += row("Payment", b.payment_method === "gcash" ? "📱 GCash · Ref: " + D.esc(b.gcash_ref || "") : "🧾 Over the Counter");
    html += row("Total", D.peso(b.total_amount));
    html += row("Status", "⏳ Pending confirmation");
    $("successBody").innerHTML = html;

    state.lastBookingText =
      "Hi Dinks & Drinks Pickleball Zone! 🎾 I just booked online.\n" +
      "Ref: " + b.booking_ref + "\n" +
      "Name: " + b.customer_name + " (" + b.mobile + ")\n" +
      "Type: " + (b.booking_type === "court" ? "Court Rental" : "Open Play") + "\n" +
      "Date: " + D.friendlyDate(b.date) + "\n" +
      "Schedule: " + when + "\n" +
      "Rent paddle: " + (b.rent_paddle ? "Yes x" + b.paddle_qty : "No") + "\n" +
      (b.with_breakfast ? "With breakfast: Yes x" + b.breakfast_qty + " (" + D.peso(b.breakfast_amount) + ")\n" : "") +
      "Total: " + D.peso(b.total_amount) + " via " + (b.payment_method === "gcash" ? "GCash (Ref: " + (b.gcash_ref || "") + ")" : "Over the Counter") + "\n" +
      "📍 " + (s.location || "");
    $("successView").scrollIntoView({ behavior: "smooth" });
  }

  /* ---------- init ---------- */
  function startBooking() {
    D.loadSettings().then(function (settings) {
      state.baseSettings = settings;
      state.settings = D.settingsForDate(settings, state.date);
      if (settings.openplay_sessions && settings.openplay_sessions.length) {
        state.sessionId = settings.openplay_sessions[settings.openplay_sessions.length - 1].id;
      }
      applySettingsTexts();
      if (!$("bookingApp")) { watchHomeDay(); return; }
      if (new URLSearchParams(window.location.search).get("type") === "openplay") {
        state.type = "openplay";
      }
      buildDateChips();

      ["custName", "publicNickname"].forEach(function (id) { $(id).addEventListener("blur", function () { $(id).value = D.properName($(id).value); }); });
      $("dateInput").addEventListener("change", function () {
        if (this.value) setDate(this.value);
      });
      $("typeCourt").addEventListener("click", function () { setType("court"); });
      $("typeOpen").addEventListener("click", function () { setType("openplay"); });
      document.querySelectorAll("[data-goto-type]").forEach(function (a) {
        a.addEventListener("click", function () { setType(a.dataset.gotoType); });
      });
      $("custMobile").addEventListener("input", function () { this.value = this.value.replace(/\D/g, "").slice(0, 11); });
      $("paddleYes").addEventListener("click", function () { setRentPaddle(true); });
      $("paddleNo").addEventListener("click", function () { setRentPaddle(false); });
      if ($("breakfastYes")) $("breakfastYes").addEventListener("click", function () { setWithBreakfast(true); });
      if ($("breakfastNo")) $("breakfastNo").addEventListener("click", function () { setWithBreakfast(false); });
      bindSteppers("paxInput", "paxMinus", "paxPlus",
        function () { return state.pax; }, function (v) { state.pax = v; });
      bindSteppers("paddleQty", "paddleMinus", "paddlePlus",
        function () { return state.paddleQty; }, function (v) { state.paddleQty = v; });
      if ($("breakfastQty")) {
        bindSteppers("breakfastQty", "breakfastMinus", "breakfastPlus",
          function () { return state.breakfastQty; }, function (v) { state.breakfastQty = v; });
      }
      $("courtPax").addEventListener("change", renderSummary);
      $("copyGcashBtn").addEventListener("click", function () {
        var num = state.settings.gcash_number.replace(/\s/g, "");
        if (navigator.clipboard) navigator.clipboard.writeText(num).then(function () { toast("📋 GCash number copied!"); });
      });
      $("gcashProof").addEventListener("change", function () {
        $("proofPreview").hidden = true;
        $("proofPreview").removeAttribute("src");
        var file = this.files[0];
        $("proofStatus").textContent = "";
        $("proofStatus").className = "hint";
        $("proofStatus").setAttribute("role", "status");
        if (!file) return;
        var fileError = "";
        if (file.size > 1048576) {
          fileError = "File too big (" + (file.size / 1048576).toFixed(2) + " MB). Maximum allowed: 1 MB. Save a smaller image or crop extra borders without hiding the recipient, amount or reference number, then choose it again. No file was uploaded.";
        } else if (["image/jpeg", "image/png", "image/webp"].indexOf(file.type) < 0) {
          fileError = "Unsupported file type. Choose a JPG, PNG or WebP image, maximum 1 MB. HEIC, PDF and video files are not accepted. No file was uploaded.";
        } else if (!file.size) {
          fileError = "This file is empty. Choose a readable payment receipt image.";
        }
        if (fileError) {
          $("proofStatus").className = "form-error";
          $("proofStatus").setAttribute("role", "alert");
          $("proofStatus").textContent = fileError;
          this.value = ""; return;
        }
        $("proofStatus").textContent = file.name + " selected (" + (file.size / 1048576).toFixed(2) + " MB). Not uploaded yet—submit your booking before the hold expires.";
        var reader = new FileReader();
        reader.onload = function () { $("proofPreview").src = reader.result; $("proofPreview").hidden = false; };
        reader.readAsDataURL(file);
      });
      $("confirmBtn").addEventListener("click", submitBooking);
      $("copyDetailsBtn").addEventListener("click", function () {
        if (navigator.clipboard && state.lastBookingText) {
          navigator.clipboard.writeText(state.lastBookingText).then(function () { toast("📋 Booking details copied — paste it in Messenger!"); });
        }
      });
      $("bookAgainBtn").addEventListener("click", function () {
        $("successView").hidden = true;
        $("bookingApp").hidden = false;
        state.selected = {};
        state.attemptFingerprint = "";
        state.attemptRef = "";
        $("gcashRef").value = "";
        $("gcashProof").value = "";
        $("proofPreview").hidden = true;
        $("proofPreview").removeAttribute("src");
        $("proofStatus").textContent = "";
        refreshAvailability();
        $("book").scrollIntoView({ behavior: "smooth" });
      });

      window.DND_HOLDS.init(function () {
        var slots = state.type === "court" ? selectedSlotsArr() : [];
        var session = currentSession();
        if ((state.type === "court" && !slots.length) || (state.type === "openplay" && !session)) return null;
        var tot = computeTotals();
        return { p_date: state.date, p_type: state.type, p_slots: slots,
          p_start: state.type === "court" ? Math.min.apply(null, slots.map(function (x) { return x.hour; })) : session.start_hour,
          p_end: state.type === "court" ? Math.max.apply(null, slots.map(function (x) { return x.hour; })) + 1 : session.end_hour,
          p_pax: state.type === "openplay" ? state.pax : 0,
          total: tot.total, paddle: state.rentPaddle ? state.paddleQty : 0,
          breakfast: tot.withBreakfast ? tot.breakfastQty : 0 };
      }, refreshAvailability, function () {
        if (D.properName($("custName").value).length < 2 || $("publicNickname").value.trim().length < 2 || !/^09\d{9}$/.test($("custMobile").value)) {
          showError("Complete your name, public nickname and 11-digit mobile number starting with 09 before reserving and paying."); return false;
        }
        return true;
      }, function (chosen) {
        state.date = chosen.p_date;
        state.settings = D.settingsForDate(state.baseSettings, state.date);
        state.type = chosen.p_type;
        state.selected = {};
        chosen.p_slots.forEach(function (slot) { state.selected[slot.court + "-" + slot.hour] = true; });
        state.pax = chosen.p_pax || 2;
        state.rentPaddle = chosen.paddle > 0;
        state.paddleQty = chosen.paddle || 1;
        state.withBreakfast = (chosen.breakfast || 0) > 0;
        state.breakfastQty = chosen.breakfast || 1;
        $("dateInput").value = state.date;
        $("selDateLabel").textContent = D.friendlyDate(state.date);
        $("paxInput").value = state.pax;
        $("paddleQty").value = state.paddleQty;
        if ($("breakfastQty")) $("breakfastQty").value = state.breakfastQty;
        applySettingsTexts(); setType(state.type); setRentPaddle(state.rentPaddle); setWithBreakfast(state.withBreakfast);
        refreshAvailability();
      });
      setType(state.type);
      if (new URLSearchParams(window.location.search).get("paddles") === "1") {
        state.paddleQty = 1;
        $("paddleQty").value = 1;
        setRentPaddle(true);
      }
      refreshAvailability();
    });
  }

  function init() {
    if (!$("bookingApp")) { startBooking(); return; }
    if (!window.DND_CUSTOMER_AUTH) return;
    window.DND_CUSTOMER_AUTH.requireCustomer().then(function (user) {
      if (!user) return;
      $("custEmail").value = user.email || "";
      $("custEmail").readOnly = !user.demo;
      startBooking();
    });
  }
  document.addEventListener("DOMContentLoaded", init);
})();
