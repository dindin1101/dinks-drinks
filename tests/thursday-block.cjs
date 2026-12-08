const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const { PGlite } = require(process.env.PGLITE_MODULE || "@electric-sql/pglite");

// 1. Frontend unit & rendering tests — Thursday 6–8 PM is OPEN by default
const shared = { window: { DND_CONFIG: {} }, console };
vm.runInNewContext(fs.readFileSync("assets/js/common.js", "utf8"), shared);
const D = shared.window.DND;

const promoThu = D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-03");
assert.equal(promoThu.promo_active, true);
assert.equal(promoThu.thursday_active, false);
assert.deepEqual(Array.from(promoThu.blocked_hours), []);
assert.equal(promoThu.open_hour, 18);
assert.equal(promoThu.openplay_sessions[0].start_hour, 18);
assert.equal(promoThu.openplay_sessions[0].end_hour, 24);
assert.equal(promoThu.openplay_rate, 100);
assert.equal(D.venueBlocked(promoThu, 18), false);
assert.equal(D.venueBlocked(promoThu, 19), false);
assert.equal(D.rentalBlocked(promoThu, 1, 18), false);
assert.equal(D.rentalBlocked(promoThu, 1, 19), false);

const regThu = D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-10");
assert.equal(regThu.promo_active, false);
assert.equal(regThu.thursday_active, false);
assert.equal(regThu.courts, 3);
assert.equal(regThu.open_hour, 18);
assert.equal(regThu.openplay_sessions[0].start_hour, 18);
assert.equal(regThu.openplay_sessions[0].end_hour, 24);
assert.equal(regThu.openplay_rate, 150);
assert.equal(D.rentalBlocked(regThu, 1, 18), false);
assert.equal(D.rentalBlocked(regThu, 1, 19), false);
assert.equal(D.rentalBlocked(regThu, 3, 18), false);
assert.equal(D.rentalBlocked(regThu, 3, 19), false);

// Slot grid rendering on Thursdays: 6–7 PM and 7–8 PM are OPEN (not disabled/Closed) on rentable courts
const appSource = fs.readFileSync("assets/js/app.js", "utf8");
const gridSnippet = appSource.slice(appSource.indexOf("  function renderSlotGrid()"), appSource.indexOf("  /* ---------- open play sessions"));
function renderGrid(date) {
  const grid = { style: {}, querySelectorAll: () => [] }, msg = {};
  const ctx = {
    D,
    state: { settings: D.settingsForDate(D.DEFAULT_SETTINGS, date), selected: {}, type: "court", dayHolds: [] },
    $: id => (id === "slotGrid" ? grid : msg),
    bookedSlotSet: () => ({}),
    isPastSlot: () => false
  };
  vm.runInNewContext(gridSnippet + ";renderSlotGrid();", ctx);
  return grid.innerHTML;
}
function cell(html, key) {
  return html.match(new RegExp('<button[^>]*data-key="' + key + '"[^>]*>[^<]*</button>'))[0];
}

const thuPromoHtml = renderGrid("2026-12-03");
assert(!cell(thuPromoHtml, "1-18").includes(" disabled") && cell(thuPromoHtml, "1-18").includes("₱150.00"));
assert(!cell(thuPromoHtml, "1-19").includes(" disabled") && cell(thuPromoHtml, "1-19").includes("₱150.00"));
assert(!thuPromoHtml.includes("Closed"));
assert(cell(thuPromoHtml, "2-18").includes("Open Play court"));
assert(cell(thuPromoHtml, "2-19").includes("Open Play court"));

const thuRegHtml = renderGrid("2026-12-10");
for (const c of [1, 3]) {
  for (const h of [18, 19]) {
    assert(!cell(thuRegHtml, c + "-" + h).includes(" disabled"));
    assert(cell(thuRegHtml, c + "-" + h).includes("₱200.00"));
  }
}
assert(!thuRegHtml.includes("Closed"));
assert(cell(thuRegHtml, "2-18").includes("Open Play court"));
assert(cell(thuRegHtml, "2-19").includes("Open Play court"));

// Open Play session card rendering on Thursdays: 6:00 PM – 11:00 PM
const sessSnippet = appSource.slice(appSource.indexOf("  function renderSessions()"), appSource.indexOf("  /* ---------- totals & summary"));
function renderOpenPlay(date) {
  const children = [];
  const box = { innerHTML: "", appendChild: el => children.push(el) };
  const ctx = {
    D,
    Date,
    Math,
    document: { createElement: () => ({ addEventListener: () => {} }) },
    state: { settings: D.settingsForDate(D.DEFAULT_SETTINGS, date), date, sessionId: "openplay" },
    $: () => box,
    openPlayTaken: () => 0,
    renderSummary: () => {}
  };
  vm.runInNewContext(sessSnippet + ";renderSessions();", ctx);
  return children.map(c => c.innerHTML).join("\n");
}
assert(renderOpenPlay("2026-12-03").includes("6:00 PM – 12:00 AM"));
assert(renderOpenPlay("2026-12-10").includes("6:00 PM – 12:00 AM"));
console.log("PASS: frontend Thursday 6-8 PM court rentals and 6PM-12AM Open Play are OPEN");

// 2. Database & RPC / trigger / reschedule verification — Thursday 6–8 PM is OPEN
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
  const reopenSql = fs.readFileSync("supabase/updates/20261201_reopen_thursday_evening.sql", "utf8");
  await db.exec(reopenSql);
  await db.exec(reopenSql);
  await db.exec(`insert into public.settings(key,value) values('venue_reschedule_enabled','true') on conflict(key) do update set value=excluded.value`);

  const owner = "11111111-1111-4111-8111-111111111111";
  const customer = "22222222-2222-4222-8222-222222222222";
  await db.query("insert into auth.users values($1,$3,now()),($2,$4,now())", [owner, customer, "lopezeden1101@gmail.com", "player@example.com"]);
  const asUser = id => db.query("select set_config('test.uid',$1,false)", [id]);

  const dates = (await db.query(`
    with base as (select greatest((clock_timestamp() at time zone 'Asia/Manila')::date + 8, '2026-12-10'::date) as d)
    select (d + ((4 - extract(dow from d)::int + 7) % 7))::text as thu,
           (d + ((4 - extract(dow from d)::int + 7) % 7) + 1)::text as fri
    from base
  `)).rows[0];

  const cfgThu = (await db.query("select public.booking_config_for_date($1) as c", [dates.thu])).rows[0].c;
  assert.equal(cfgThu.thursday_active, false);
  assert.deepEqual(cfgThu.blocked_hours, []);
  assert.equal(Number(cfgThu.open_hour), 18);
  assert.equal(cfgThu.openplay_sessions[0].start_hour, 18);
  assert.equal(cfgThu.openplay_sessions[0].end_hour, 24);

  // Thursday 6-7 PM (18) and 7-8 PM (19) court rental holds and bookings succeed
  await asUser(customer);
  const courtHold = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,18,20,0) as h",
    [dates.thu, JSON.stringify([{ court: 1, hour: 18 }, { court: 1, hour: 19 }])]
  )).rows[0].h;
  assert(courtHold.id);
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-THUOPEN18','Player One','player@example.com','09171234567','court',$1,1,18,20,$2,4,false,0,400,0,400,'counter','pending',$3,$4)`,
    [dates.thu, JSON.stringify([{ court: 1, hour: 18 }, { court: 1, hour: 19 }]), courtHold.id, customer]
  );

  // Thursday Open Play 6PM-12AM (18-24) hold and booking succeed
  const opHold = (await db.query(
    "select public.reserve_payment_hold($1,'openplay','[]'::jsonb,18,24,2) as h",
    [dates.thu]
  )).rows[0].h;
  assert(opHold.id);
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-THUOP18','Player One','player@example.com','09171234567','openplay',$1,null,18,24,'[]'::jsonb,2,false,0,300,0,300,'counter','pending',$2,$3)`,
    [dates.thu, opHold.id, customer]
  );

  // Rescheduling a 2-hour Friday court booking to Thursday 6-8 PM (18-20) on Court 3 succeeds!
  const friHold = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,18,20,0) as h",
    [dates.fri, JSON.stringify([{ court: 3, hour: 18 }, { court: 3, hour: 19 }])]
  )).rows[0].h;
  const friBookingId = "55555555-5555-4555-8555-555555555555";
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values($1,'DND-FRICOURT','Player One','player@example.com','09171234567','court',$2,3,18,20,$3,4,false,0,400,0,400,'counter','pending',$4,$5)`,
    [friBookingId, dates.fri, JSON.stringify([{ court: 3, hour: 18 }, { court: 3, hour: 19 }]), friHold.id, customer]
  );
  await db.query("update public.bookings set status='confirmed' where id=$1", [friBookingId]);
  await asUser(owner);
  const reschedId = (await db.query("select public.admin_invite_reschedule($1,'Schedule move') as id", [friBookingId])).rows[0].id;
  await asUser(customer);
  await db.query("select public.propose_reschedule($1,$2,3,18)", [reschedId, dates.thu]);
  await asUser(owner);
  await db.query("select public.admin_decide_reschedule($1,true,'Approved Thursday 6-8 PM')", [reschedId]);
  const movedCourt = (await db.query("select date::text as d, start_hour, end_hour from public.bookings where id=$1", [friBookingId])).rows[0];
  assert.equal(movedCourt.d, dates.thu);
  assert.equal(movedCourt.start_hour, 18);
  assert.equal(Number(movedCourt.end_hour), 20);

  await db.close();
  console.log("PASS: database holds, triggers, Open Play 18-23 and reschedule accept Thursday 6-8 PM");
})().catch(e => {
  console.error(e);
  process.exitCode = 1;
});
