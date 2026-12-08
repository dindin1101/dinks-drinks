/*
 * Dinks N Drinks — shared logic for booking page + admin page.
 * Data layer automatically uses Supabase when keys are set in config.js,
 * otherwise falls back to DEMO MODE (browser localStorage).
 */
(function () {
  "use strict";

  var LS_BOOKINGS = "dnd_demo_bookings_v1";
  var LS_SETTINGS = "dnd_demo_settings_v1";
  var LS_SEEDED = "dnd_demo_seeded_v1";

  var DEFAULT_SETTINGS = {
    email_pending_message: "Thank you for booking with Dinks & Drinks. We have received your request and will review it shortly.",
    email_confirmed_message: "Your booking is confirmed. Please arrive 15 minutes before your scheduled game and keep your reference handy.",
    email_cancelled_message: "Your booking has been cancelled. Please contact our team if you have questions about your booking or payment.",
    email_footer: "Questions? Reply to this business email or message https://www.facebook.com/dinksNdrinks",
    business_name: "Dinks & Drinks",
    tagline: "Pickleball Zone",
    location: "Brgy. Magsaysay, Naguilian, Isabela",
    contact_number: "+63 917 708 2805",
    facebook_url: "https://www.facebook.com/dinksNdrinks",
    messenger_url: "https://m.me/dinksNdrinks",
    gcash_qr_url: "/assets/img/gcash-payment-qr.jpg",
    gcash_number: "0917 708 2805",          // from FB page contact — VERIFY this is your GCash number in Admin!
    gcash_name: "Dinks & Drinks Pickleball Zone", // VERIFY exact GCash account name in Admin!
    courts: 2,
    court_open_hour: 5,                     // 5:00 AM — court rentals start
    court_close_hour: 24,                   // Last rental slot 11 PM–12 midnight
    open_hour: 18,                          // 6:00 PM — open play start
    close_hour: 24,                         // Open Play ends 12:00 AM
    openplay_min_players: 6,                // Minimum total players for Open Play session to proceed
    courts_ready_from: "2026-12-08", courts_ready_count: 3,
    promo_enabled: true,
    promo_start: "2026-12-01", promo_end: "2026-12-07",
    promo_court_rate: 150, promo_openplay_rate: 100,
    promo_courts: 2,
    promo_open_hour: 16, promo_close_hour: 24,
    price_override_enabled: false,
    price_override_start: "2026-12-08",
    price_override_end: "",
    price_override_court_rate: 200,
    price_override_openplay_rate: 150,
    price_override_paddle_rate: 80,
    price_override_breakfast_rate: 150,
    price_override_ball_rate: 120,
    court_rate: 200,                        // ₱ per court per hour (effective Dec. 08, 2026)
    openplay_rate: 150,                     // ₱ per person per session
    paddle_rate: 80,                        // ₱ per paddle (with free practice ball)
    breakfast_rate: 150,                    // ₱ per order for 5:00–8:00 AM court bookings
    ball_rate: 120,                         // Tournament ball for sale at counter; not included in booking total
    paddle_per: "booking",                  // "booking" = flat per paddle | "hour" = per paddle per hour
    openplay_capacity: 24,                  // total players per Open Play session (Court 2)
    thursday_blocked_hours: [],             // Open every Thursday (all hours follow regular/promo schedule)
    openplay_sessions: [
      { id: "openplay", label: "Open Play", start_hour: 18, end_hour: 24 }
    ]
  };

  /* ---------------- helpers ---------------- */
  function peso(n) {
    return "₱" + Number(n || 0).toLocaleString("en-PH", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  }
  function pad(n) { return String(n).padStart(2, "0"); }
  function isoDate(d) {
    return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate());
  }
  function manilaDate(d) {
    d = d || new Date();
    var shifted = new Date(d.getTime() + 8 * 60 * 60 * 1000);
    return shifted.getUTCFullYear() + "-" + pad(shifted.getUTCMonth() + 1) + "-" + pad(shifted.getUTCDate());
  }
  function parseISODate(s) {
    var p = s.split("-").map(Number);
    return new Date(p[0], p[1] - 1, p[2]);
  }
  function hourLabel(h) {
    var hh = Math.floor(h) % 24;
    var minutes = Math.round((h - Math.floor(h)) * 60);
    return (hh % 12 || 12) + ":" + pad(minutes) + " " + (hh < 12 ? "AM" : "PM");
  }
  function hourShort(h) {
    return hourLabel(h).replace(":00", "").replace(" ", "");
  }
  function isThursday(dateStr) {
    if (typeof dateStr !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) return false;
    var p = dateStr.split("-").map(Number);
    return new Date(Date.UTC(p[0], p[1] - 1, p[2])).getUTCDay() === 4;
  }
  function settingsForDate(settings, date) {
    var s = Object.assign({}, settings);
    s.promo_active = !!s.promo_enabled && date >= s.promo_start && date <= s.promo_end;
    if (s.promo_active) {
      s.courts = Number(s.promo_courts || 2);
      s.court_rate = Number(s.promo_court_rate);
      s.openplay_rate = Number(s.promo_openplay_rate);
      s.court_open_hour = Number(s.promo_open_hour);
      s.court_close_hour = Number(s.promo_close_hour);
    }
    if (s.courts_ready_from && date >= s.courts_ready_from) {
      s.courts = Number(s.courts_ready_count || 3);
      s.rental_courts_1_3 = true;
    }
    var poStart = typeof s.price_override_start === "string" ? s.price_override_start : "";
    var poEnd = typeof s.price_override_end === "string" ? s.price_override_end : "";
    s.price_override_active = !!s.price_override_enabled &&
      /^\d{4}-\d{2}-\d{2}$/.test(poStart) &&
      date >= poStart &&
      (!poEnd || (/^\d{4}-\d{2}-\d{2}$/.test(poEnd) && date <= poEnd));
    if (s.price_override_active) {
      if (s.price_override_court_rate != null) s.court_rate = Number(s.price_override_court_rate);
      if (s.price_override_openplay_rate != null) s.openplay_rate = Number(s.price_override_openplay_rate);
      if (s.price_override_paddle_rate != null) s.paddle_rate = Number(s.price_override_paddle_rate);
      if (s.price_override_breakfast_rate != null) s.breakfast_rate = Number(s.price_override_breakfast_rate);
      if (s.price_override_ball_rate != null) s.ball_rate = Number(s.price_override_ball_rate);
    }
    var thuBlocked = Array.isArray(s.thursday_blocked_hours) ? s.thursday_blocked_hours.map(Number) : [];
    s.thursday_active = isThursday(date) && thuBlocked.length > 0;
    s.blocked_hours = s.thursday_active ? thuBlocked : [];
    if (s.thursday_active) {
      var nextOpen = Number(s.open_hour);
      while (s.blocked_hours.indexOf(nextOpen) !== -1) nextOpen++;
      s.open_hour = nextOpen;
      s.openplay_sessions = (s.openplay_sessions || []).map(function (sess) {
        var st = Number(sess.start_hour);
        while (s.blocked_hours.indexOf(st) !== -1) st++;
        return Object.assign({}, sess, { start_hour: st });
      }).filter(function (sess) { return Number(sess.end_hour) > sess.start_hour; });
    }
    return s;
  }
  function venueBlocked(s, hour) {
    return Array.isArray(s && s.blocked_hours) && s.blocked_hours.indexOf(Number(hour)) !== -1;
  }
  function hasMorningSlot(slots) {
    return Array.isArray(slots) && slots.some(function (sl) {
      var h = Number(sl && sl.hour);
      return h === 5 || h === 6 || h === 7;
    });
  }
  function slotBlockLabel(blocks, type, court, hour) {
    if (!Array.isArray(blocks) || !blocks.length) return null;
    var h = Number(hour);
    for (var i = 0; i < blocks.length; i++) {
      var b = blocks[i];
      if (!b || h < Number(b.start_hour) || h >= Number(b.end_hour)) continue;
      if (type === "court" && (b.scope === "all" || b.scope === "court_" + court)) return b.label || "Closed / Reserved";
      if (type === "openplay" && (b.scope === "all" || b.scope === "court_2" || b.scope === "openplay")) return b.label || "Closed / Reserved";
    }
    return null;
  }
  function adjustSessionsForBlocks(sessions, blocks) {
    if (!Array.isArray(sessions)) return [];
    if (!Array.isArray(blocks) || !blocks.length) return sessions;
    var out = [];
    sessions.forEach(function (sess) {
      var hrs = [];
      for (var h = Number(sess.start_hour); h < Math.ceil(Number(sess.end_hour)); h++) {
        if (!slotBlockLabel(blocks, "openplay", 2, h)) hrs.push(h);
      }
      if (hrs.length > 0 && (hrs[hrs.length - 1] - hrs[0] + 1) === hrs.length) {
        out.push(Object.assign({}, sess, { start_hour: hrs[0], end_hour: hrs[hrs.length - 1] + 1 }));
      }
    });
    return out;
  }
  function openPlayCourt(s, court) {
    return s.promo_active || s.rental_courts_1_3 ? court === 2 : court === 2 || court === 3;
  }
  function rentalBlocked(s, court, hour) {
    if (venueBlocked(s, hour)) return true;
    if (!openPlayCourt(s, court)) return false;
    if (s.promo_active) return true;
    var openStart = Number(s.open_hour == null ? 18 : s.open_hour);
    var openEnd = Number(s.close_hour == null ? 24 : s.close_hour);
    return hour >= openStart && hour < openEnd;
  }
  function safeQrUrl(value) {
    return typeof value === "string" && (/^https:\/\//i.test(value) || /^\/assets\/[A-Za-z0-9_\/-]+\.(?:png|jpe?g|webp)$/i.test(value));
  }
  function properName(value) {
    return String(value || "").trim().replace(/\s+/g, " ").toLocaleLowerCase().replace(/(^|[\s'-])([^\s'-])/g, function (_, gap, letter) { return gap + letter.toLocaleUpperCase(); });
  }
  function friendlyDate(s) {
    var p = s.split("-");
    return ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][Number(p[1])-1] + ". " + p[2] + ", " + p[0];
  }
  function uid() {
    return Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  }
  function makeRef() {
    return "DND-" + Date.now().toString(36).toUpperCase().slice(-4) +
      Math.random().toString(36).toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 4);
  }
  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  /* ---------------- mode / supabase client ---------------- */
  var cfg = window.DND_CONFIG || {};
  var HAS_SUPABASE = !!(cfg.SUPABASE_URL && cfg.SUPABASE_ANON_KEY);
  var _sbPromise = null;

  function getSupabase() {
    if (!HAS_SUPABASE) return Promise.resolve(null);
    if (!_sbPromise) {
      _sbPromise = import("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm")
        .then(function (mod) {
          return mod.createClient(cfg.SUPABASE_URL, cfg.SUPABASE_ANON_KEY);
        })
        .catch(function (err) {
          console.error("Supabase connection failed.", err);
          _sbPromise = null;
          throw new Error("Cannot connect to the booking service. Please try again; no booking has been saved.");
        });
    }
    return _sbPromise;
  }

  /* ---------------- settings ---------------- */
  function loadLocalSettings() {
    try {
      var saved = JSON.parse(localStorage.getItem(LS_SETTINGS) || "{}");
      return mergeSettings(Object.assign({}, DEFAULT_SETTINGS, saved));
    } catch (e) {
      return mergeSettings(Object.assign({}, DEFAULT_SETTINGS));
    }
  }

  var SETTINGS_REV = 5;   // bump when the defaults change (clears saved demo settings once)
  function mergeSettings(out) {
    if (out.settings_rev !== SETTINGS_REV) {
      out = Object.assign({}, DEFAULT_SETTINGS);
      out.settings_rev = SETTINGS_REV;
    }
    return out;
  }

  function loadSettings() {
    return getSupabase().then(function (sb) {
      if (!sb) return loadLocalSettings();
      return sb.from("settings").select("key, value").then(function (res) {
        if (res.error || !res.data) return loadLocalSettings();
        var out = Object.assign({}, DEFAULT_SETTINGS);
        res.data.forEach(function (row) { out[row.key] = row.value; });
        return mergeSettings(out);
      });
    });
  }

  function saveSettings(settings) {
    settings.settings_rev = SETTINGS_REV;
    return getSupabase().then(function (sb) {
      if (!sb) {
        localStorage.setItem(LS_SETTINGS, JSON.stringify(settings));
        return { ok: true };
      }
      var rows = Object.keys(settings).map(function (k) {
        return { key: k, value: settings[k] };
      });
      return sb.from("settings").upsert(rows, { onConflict: "key" }).then(function (res) {
        return { ok: !res.error, error: res.error };
      });
    });
  }

  /* ---------------- demo data ---------------- */
  function getDemoBookings() {
    try { return JSON.parse(localStorage.getItem(LS_BOOKINGS) || "[]"); }
    catch (e) { return []; }
  }
  function setDemoBookings(list) {
    localStorage.setItem(LS_BOOKINGS, JSON.stringify(list));
  }

  // Create a few sample blocked slots per date so the grid looks alive in demo mode.
  function ensureDemoSeed(dateStr, settings) {
    var seeded;
    try { seeded = JSON.parse(localStorage.getItem(LS_SEEDED) || "[]"); }
    catch (e) { seeded = []; }
    if (seeded.indexOf(dateStr) !== -1) return;

    var seed = 0;
    for (var i = 0; i < dateStr.length; i++) seed = (seed * 31 + dateStr.charCodeAt(i)) >>> 0;
    function rnd() { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; }

    var list = getDemoBookings();
    var names = ["(Sample) Team Dinkers", "(Sample) Rally Crew", "(Sample) Morning Club", "(Sample) Barkada Game"];
    var made = 0;
    for (var c = 1; c <= settings.courts && made < 4; c++) {
      if (rnd() < 0.35) continue;
      var start = settings.court_open_hour + Math.floor(rnd() * (settings.court_close_hour - settings.court_open_hour - 1));
      if (rentalBlocked(settings, c, start)) continue;
      var slots = [{ court: c, hour: start }];
      if (rnd() > 0.5 && !rentalBlocked(settings, c, start + 1)) slots.push({ court: c, hour: start + 1 });
      list.push({
        id: "seed-" + dateStr + "-" + c,
        booking_ref: "DND-SAMPLE" + c,
        customer_name: names[(c - 1) % names.length],
        mobile: "09000000000",
        booking_type: "court",
        date: dateStr,
        court_number: c,
        start_hour: start,
        end_hour: start + slots.length,
        slots: slots,
        pax: 4,
        rent_paddle: false,
        paddle_qty: 0,
        court_amount: slots.length * settings.court_rate,
        paddle_amount: 0,
        total_amount: slots.length * settings.court_rate,
        payment_method: "gcash",
        gcash_ref: "SAMPLE",
        status: "confirmed",
        notes: "Sample booking (demo mode)",
        created_at: new Date().toISOString()
      });
      made++;
    }
    setDemoBookings(list);
    seeded.push(dateStr);
    localStorage.setItem(LS_SEEDED, JSON.stringify(seeded));
  }

  /* ---------------- availability / bookings API ---------------- */
  // Returns minimal rows for availability: {booking_type, slots, start_hour, end_hour, pax, status}
  function fetchAvailability(dateStr, settings) {
    return getSupabase().then(function (sb) {
      if (!sb) {
        ensureDemoSeed(dateStr, settings);
        return getDemoBookings().filter(function (b) {
          return b.date === dateStr && b.status !== "cancelled";
        });
      }
      return sb.from("public_availability")
        .select("booking_type, slots, start_hour, end_hour, pax, status")
        .eq("date", dateStr)
        .neq("status", "cancelled")
        .then(function (res) {
          if (res.error) throw new Error("Could not check availability. Please refresh before booking.");
          return res.data || [];
        });
    });
  }

  function fetchBlocks(dateStr) {
    return getSupabase().then(function (sb) {
      if (!sb) {
        try {
          return JSON.parse(localStorage.getItem("dnd_demo_blocks_v1") || "[]").filter(function (b) {
            return b.date === dateStr && b.active !== false;
          });
        } catch (e) { return []; }
      }
      return sb.rpc("active_booking_blocks", { p_date: dateStr }).then(function (res) {
        if (res.error || !res.data) return [];
        return res.data;
      }).catch(function () { return []; });
    });
  }

  function fetchWalkins(dateStr) {
    return getSupabase().then(function (sb) {
      if (!sb) {
        try {
          var map = JSON.parse(localStorage.getItem("dnd_demo_walkins_v1") || "{}");
          return Math.max(0, Number(map[dateStr] || 0));
        } catch (e) { return 0; }
      }
      return sb.rpc("openplay_walkin_count", { p_date: dateStr }).then(function (res) {
        if (res.error || res.data == null) return 0;
        return Math.max(0, Number(res.data || 0));
      }).catch(function () { return 0; });
    });
  }

  function createBooking(booking, protection) {
    var fileInput = document.getElementById("gcashProof");
    var file = fileInput && fileInput.files[0];
    return new Promise(function (resolve, reject) {
      if (booking.payment_method !== "gcash") return resolve(null);
      if (!file || file.size > 1048576 || ["image/jpeg", "image/png", "image/webp"].indexOf(file.type) < 0) {
        return reject(new Error("Upload a JPG, PNG or WebP payment receipt up to 1 MB."));
      }
      var reader = new FileReader();
      reader.onerror = function () { reject(new Error("Could not read receipt. Please select it again.")); };
      reader.onload = function () { resolve({ type: file.type, data: String(reader.result).split(",")[1] }); };
      reader.readAsDataURL(file);
    }).then(function (proof) { return saveBooking(booking, protection, proof); });
  }

  function saveBooking(booking, protection, proof) {
    return getSupabase().then(function (sb) {
      if (!sb) {
        var list = getDemoBookings();
        // Demo receipts stay local and are not uploaded or persisted.
        list.push(booking);
        setDemoBookings(list);
        return { ok: true, booking: booking };
      }
      var row = {
        booking_ref: booking.booking_ref,
        customer_name: booking.customer_name,
        public_nickname: booking.public_nickname,
        customer_email: booking.customer_email,
        mobile: booking.mobile,
        booking_type: booking.booking_type,
        date: booking.date,
        court_number: booking.court_number,
        start_hour: booking.start_hour,
        end_hour: booking.end_hour,
        slots: booking.slots,
        pax: booking.pax,
        rent_paddle: booking.rent_paddle,
        paddle_qty: booking.paddle_qty,
        with_breakfast: Boolean(booking.with_breakfast),
        breakfast_qty: Number(booking.breakfast_qty || 0),
        court_amount: booking.court_amount,
        paddle_amount: booking.paddle_amount,
        breakfast_amount: Number(booking.breakfast_amount || 0),
        total_amount: booking.total_amount,
        payment_method: booking.payment_method,
        gcash_ref: booking.gcash_ref,
        payment_reported_at: booking.payment_reported_at || null,
        payment_hold_id: booking.payment_hold_id || null,
        status: "pending",
        notes: booking.notes
      };
      return sb.functions.invoke("create-booking", { body: { booking: row, protection: protection, proof: proof } }).then(function (res) {
        if (res.error && res.error.context && typeof res.error.context.json === "function") {
          return res.error.context.json().then(function (body) {
            return { ok: false, error: { message: body.error, code: body.code } };
          }).catch(function () { return { ok: false, error: res.error }; });
        }
        return { ok: !res.error && !(res.data && res.data.error), error: res.error || (res.data && res.data.error), booking: booking };
      });
    });
  }

  /* ---------------- admin API ---------------- */
  function adminListBookings() {
    return getSupabase().then(function (sb) {
      if (!sb) {
        return getDemoBookings().slice().sort(function (a, b) {
          return (b.date + b.created_at) > (a.date + a.created_at) ? 1 : -1;
        });
      }
      return sb.from("bookings").select("*")
        .order("date", { ascending: false })
        .order("created_at", { ascending: false })
        .limit(500)
        .then(function (res) {
          if (res.error) throw res.error;
          return res.data || [];
        });
    });
  }

  function adminUpdateStatus(id, status, reason) {
    var changes = { status: status };
    if (status === "cancelled") changes.cancellation_reason = reason;
    return getSupabase().then(function (sb) {
      if (!sb) {
        var list = getDemoBookings().map(function (b) {
          if (b.id === id) Object.assign(b, changes);
          return b;
        });
        setDemoBookings(list);
        return { ok: true };
      }
      return sb.from("bookings").update(changes).eq("id", id)
        .then(function (res) {
          if (res.error) return { ok: false, error: res.error };
          // Status is already saved. Email failure must not turn this into a failed update.
          return sb.functions.invoke("send-booking-emails").then(function () {
            return { ok: true };
          }).catch(function () { return { ok: true }; });
        });
    });
  }

  window.DND = {
    HAS_SUPABASE: HAS_SUPABASE,
    DEFAULT_SETTINGS: DEFAULT_SETTINGS,
    isThursday: isThursday, venueBlocked: venueBlocked, hasMorningSlot: hasMorningSlot, slotBlockLabel: slotBlockLabel, adjustSessionsForBlocks: adjustSessionsForBlocks, openPlayCourt: openPlayCourt, rentalBlocked: rentalBlocked, safeQrUrl: safeQrUrl, settingsForDate: settingsForDate, properName: properName, peso: peso, pad: pad, isoDate: isoDate, manilaDate: manilaDate, parseISODate: parseISODate,
    hourLabel: hourLabel, hourShort: hourShort, friendlyDate: friendlyDate,
    uid: uid, makeRef: makeRef, esc: esc,
    getSupabase: getSupabase,
    loadSettings: loadSettings, saveSettings: saveSettings,
    fetchAvailability: fetchAvailability, fetchBlocks: fetchBlocks, fetchWalkins: fetchWalkins, createBooking: createBooking,
    adminListBookings: adminListBookings, adminUpdateStatus: adminUpdateStatus,
    getDemoBookings: getDemoBookings
  };
})();
