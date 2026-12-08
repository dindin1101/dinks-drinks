const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const { PGlite } = require(process.env.PGLITE_MODULE || "@electric-sql/pglite");

// 1. Frontend unit tests: Price Override by effective start date, Court 2 5AM-6PM rental + 6PM-12AM Open Play, and Open Play min 6 players
const shared = { window: { DND_CONFIG: {} }, console };
vm.runInNewContext(fs.readFileSync("assets/js/common.js", "utf8"), shared);
const D = shared.window.DND;

assert.equal(D.DEFAULT_SETTINGS.close_hour, 24);
assert.equal(D.DEFAULT_SETTINGS.openplay_min_players, 6);
assert.equal(D.DEFAULT_SETTINGS.openplay_sessions[0].start_hour, 18);
assert.equal(D.DEFAULT_SETTINGS.openplay_sessions[0].end_hour, 24);

for (const page of ["dinteams/dashboard.html", "dinteams/overrides.html", "dinteams/prices.html", "dinteams/reports.html", "dinteams/settings.html"]) {
  const html = fs.readFileSync(page, "utf8");
  assert(html.includes('href="prices.html" data-nav="prices"'), "Missing Price Override nav in " + page);
  assert(html.includes("Price Override"), "Missing Price Override label in " + page);
}
assert(fs.readFileSync("vercel.json", "utf8").includes('"/dinteams/prices"'));
assert(fs.readFileSync("dinteams/dashboard.html", "utf8").includes('id="walkinPaxInput"'));

// Court 2 on regular dates (>= Dec 8): open for Court Rental 5AM-6PM (5..17), Open Play 6PM-12AM (18..23)
const regDay = D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-08");
for (let h = 5; h <= 17; h++) assert.equal(D.rentalBlocked(regDay, 2, h), false, "Court 2 hour " + h + " should be rentable");
for (let h = 18; h <= 23; h++) assert.equal(D.rentalBlocked(regDay, 2, h), true, "Court 2 hour " + h + " should be Open Play");
for (let h = 5; h <= 23; h++) {
  assert.equal(D.rentalBlocked(regDay, 1, h), false);
  assert.equal(D.rentalBlocked(regDay, 3, h), false);
}

// Scheduled Price Override by effective start date (and optional end date)
const withOverride = Object.assign({}, D.DEFAULT_SETTINGS, {
  price_override_enabled: true,
  price_override_start: "2026-12-20",
  price_override_end: "",
  price_override_court_rate: 250,
  price_override_openplay_rate: 180,
  price_override_paddle_rate: 100,
  price_override_breakfast_rate: 175,
  price_override_ball_rate: 140
});
const beforeStart = D.settingsForDate(withOverride, "2026-12-19");
assert.equal(beforeStart.price_override_active, false);
assert.equal(beforeStart.court_rate, 200);
assert.equal(beforeStart.openplay_rate, 150);

const onStart = D.settingsForDate(withOverride, "2026-12-20");
assert.equal(onStart.price_override_active, true);
assert.equal(onStart.court_rate, 250);
assert.equal(onStart.openplay_rate, 180);
assert.equal(onStart.paddle_rate, 100);
assert.equal(onStart.breakfast_rate, 175);
assert.equal(onStart.ball_rate, 140);

const boundedOverride = Object.assign({}, withOverride, { price_override_end: "2026-12-25" });
assert.equal(D.settingsForDate(boundedOverride, "2026-12-25").court_rate, 250);
assert.equal(D.settingsForDate(boundedOverride, "2026-12-26").court_rate, 200);

// Open Play min 6 session threshold rendering
const appSource = fs.readFileSync("assets/js/app.js", "utf8");
const sessSnippet = appSource.slice(appSource.indexOf("  function renderSessions()"), appSource.indexOf("  /* ---------- totals & summary"));
function evalOpenPlayUI(taken, pax) {
  const cards = [];
  const box = { innerHTML: "", appendChild: el => cards.push(el) };
  const notice = { hidden: true, textContent: "" };
  const ctx = {
    D, Date, Math, Number,
    document: { createElement: () => ({ addEventListener: () => {} }) },
    state: { settings: D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-10"), date: "2026-12-10", sessionId: "openplay", pax, dayBlocks: [] },
    $: id => (id === "openPlayMinNotice" ? notice : box),
    openPlayTaken: () => taken,
    renderSummary: () => {}
  };
  vm.runInNewContext(sessSnippet + ";renderSessions();", ctx);
  return { cardHtml: cards[0].innerHTML, noticeText: notice.textContent };
}
const low = evalOpenPlayUI(2, 1);
assert(low.cardHtml.includes("Min. 6 players"));
assert(low.cardHtml.includes("2/6 min players joined"));
assert(low.noticeText.includes("3/6 with your booking"));

const hitsMin = evalOpenPlayUI(4, 2);
assert(hitsMin.noticeText.includes("meets the 6-player minimum"));

const alreadyOn = evalOpenPlayUI(7, 1);
assert(alreadyOn.cardHtml.includes("Open Play ON!"));
assert(alreadyOn.noticeText.includes("Open Play is ON!"));
console.log("PASS: frontend Price Override start date, Court 2 5AM-6PM rental + 6PM-12AM Open Play, and min 6 threshold UI");

// 2. Database PGlite tests: Court 2 daytime rental, 6PM-12AM Open Play solo/pair, and Price Override enforcement
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role;
    create schema auth; create role postgres_admin; create schema storage;
    create table auth.users(id uuid,email text,email_confirmed_at timestamptz);
    create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
    create function auth.jwt() returns jsonb language sql as $$select '{"app_metadata":{"provider":"google"}}'::jsonb$$;
    create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
    create table storage.objects(id uuid,bucket_id text,metadata jsonb);`);
  await db.exec(fs.readFileSync("supabase/schema.sql", "utf8"));

  const admin = "11111111-1111-4111-8111-111111111111";
  const player1 = "21212121-2121-4121-8121-212121212121";
  const player2 = "31313131-3131-4131-8131-313131313131";
  await db.query(
    "insert into auth.users values($1,'lopezeden1101@gmail.com',now()),($2,'p1@example.com',now()),($3,'p2@example.com',now())",
    [admin, player1, player2]
  );
  const asUser = id => db.query("select set_config('test.uid',$1,false)", [id]);

  const dBefore = (await db.query("select greatest(((clock_timestamp() at time zone 'Asia/Manila')::date + 12), '2026-12-14'::date)::text as d")).rows[0].d;
  const dOverride = (await db.query("select ($1::date + 5)::text as d", [dBefore])).rows[0].d;

  // A) Court 2 daytime rental (5:00-6:00 PM = hour 17) succeeds, while Court 2 6:00-7:00 PM (hour 18) is Open Play!
  await asUser(player1);
  const holdC2Day = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,17,18,0) as h",
    [dBefore, JSON.stringify([{ court: 2, hour: 17 }])]
  )).rows[0].h;
  assert(holdC2Day.id);
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-C2DAY17','Daytime Player','p1@example.com','09171112222','court',$1,2,17,18,$2,2,false,0,200,0,200,'counter','pending',$3,$4)`,
    [dBefore, JSON.stringify([{ court: 2, hour: 17 }]), holdC2Day.id, player1]
  );
  await assert.rejects(
    () => db.query("select public.reserve_payment_hold($1,'court',$2,18,19,0)", [dBefore, JSON.stringify([{ court: 2, hour: 18 }])]),
    /BOOKING_INVALID/
  );

  // B) Open Play 6:00 PM - 12:00 AM (18-24) accepts solo 1-pax booking at ₱150
  const holdOpSolo = (await db.query(
    "select public.reserve_payment_hold($1,'openplay','[]'::jsonb,18,24,1) as h",
    [dBefore]
  )).rows[0].h;
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-OPSOLO1','Solo Player','p1@example.com','09171112222','openplay',$1,null,18,24,'[]'::jsonb,1,false,0,150,0,150,'counter','pending',$2,$3)`,
    [dBefore, holdOpSolo.id, player1]
  );

  // B2) Option C: Admin Walk-In Counter (+ Online = X/6 min players & capacity!)
  await assert.rejects(
    () => db.query("select public.admin_set_openplay_walkins($1, 5, 'unauth')", [dBefore]),
    /ADMIN_REQUIRED/
  );
  await asUser(admin);
  // 1 online solo player already booked on dBefore; admin adds 5 walk-in players -> total = 6/6 min met!
  const walkinRes = (await db.query("select public.admin_set_openplay_walkins($1, 5, 'Regular walk-ins') as r", [dBefore])).rows[0].r;
  assert.equal(walkinRes.walkin_pax, 5);
  assert.equal(walkinRes.online_pax, 1);
  assert.equal(walkinRes.total_pax, 6);
  assert.equal((await db.query("select public.openplay_walkin_count($1) as c", [dBefore])).rows[0].c, 5);

  // Setting walk-ins to 24 when 1 online player already exists exceeds capacity (25 > 24)
  await assert.rejects(
    () => db.query("select public.admin_set_openplay_walkins($1, 24, 'Too many')", [dBefore]),
    /EXCEEDS_OPENPLAY_CAPACITY/
  );
  // Customer trying to book 20 pax when 1 online + 5 walk-ins = 6 already exist (6 + 20 = 26 > 24) is rejected!
  await asUser(player2);
  await assert.rejects(
    () => db.query("select public.reserve_payment_hold($1,'openplay','[]'::jsonb,18,24,20)", [dBefore]),
    /OPENPLAY_FULL_OR_HELD/
  );

  // C) Enable Price Override starting dOverride: Court ₱250, Open Play ₱180
  await db.query(`insert into public.settings(key, value) values
    ('price_override_enabled', 'true'::jsonb),
    ('price_override_start', to_jsonb($1::text)),
    ('price_override_end', '""'::jsonb),
    ('price_override_court_rate', '250'::jsonb),
    ('price_override_openplay_rate', '180'::jsonb)
    on conflict(key) do update set value = excluded.value`, [dOverride]);

  const cfgBefore = (await db.query("select public.booking_config_for_date($1) as c", [dBefore])).rows[0].c;
  assert.equal(Number(cfgBefore.court_rate), 200);
  const cfgAfter = (await db.query("select public.booking_config_for_date($1) as c", [dOverride])).rows[0].c;
  assert.equal(cfgAfter.price_override_active, true);
  assert.equal(Number(cfgAfter.court_rate), 250);
  assert.equal(Number(cfgAfter.openplay_rate), 180);

  await asUser(player2);
  const holdOverride = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,10,11,0) as h",
    [dOverride, JSON.stringify([{ court: 1, hour: 10 }])]
  )).rows[0].h;
  // Old price (200) is rejected with PRICE_CHANGED on dOverride
  await assert.rejects(
    () => db.query(
      `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
       values(gen_random_uuid(),'DND-OLDPRICE','Player Two','p2@example.com','09182223333','court',$1,1,10,11,$2,2,false,0,200,0,200,'counter','pending',$3,$4)`,
      [dOverride, JSON.stringify([{ court: 1, hour: 10 }]), holdOverride.id, player2]
    ),
    /PRICE_CHANGED/
  );
  // Override price (250) succeeds on dOverride!
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-NEWPRICE','Player Two','p2@example.com','09182223333','court',$1,1,10,11,$2,2,false,0,250,0,250,'counter','pending',$3,$4)`,
    [dOverride, JSON.stringify([{ court: 1, hour: 10 }]), holdOverride.id, player2]
  );

  await db.close();
  console.log("PASS: database Court 2 daytime rental, 6PM-12AM Open Play solo/pair, and scheduled Price Override enforcement");
})().catch(e => {
  console.error(e);
  process.exitCode = 1;
});
