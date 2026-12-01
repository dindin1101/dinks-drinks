const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const { PGlite } = require(process.env.PGLITE_MODULE || "@electric-sql/pglite");

// 1. Frontend unit & rendering tests
const shared = { window: { DND_CONFIG: {} }, console };
vm.runInNewContext(fs.readFileSync("assets/js/common.js", "utf8"), shared);
const D = shared.window.DND;

assert.equal(D.isThursday("2026-12-03"), true);
assert.equal(D.isThursday("2026-12-10"), true);
assert.equal(D.isThursday("2026-12-01"), false);
assert.equal(D.isThursday("2026-12-04"), false);

const promoThu = D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-03");
assert.equal(promoThu.promo_active, true);
assert.equal(promoThu.thursday_active, true);
assert.deepEqual(Array.from(promoThu.blocked_hours), [18, 19]);
assert.equal(promoThu.open_hour, 20);
assert.equal(promoThu.openplay_sessions[0].start_hour, 20);
assert.equal(promoThu.openplay_sessions[0].end_hour, 23);
assert.equal(promoThu.openplay_rate, 100);
assert.equal(D.venueBlocked(promoThu, 18), true);
assert.equal(D.venueBlocked(promoThu, 19), true);
assert.equal(D.venueBlocked(promoThu, 17), false);
assert.equal(D.venueBlocked(promoThu, 20), false);
assert.equal(D.rentalBlocked(promoThu, 1, 18), true);
assert.equal(D.rentalBlocked(promoThu, 1, 19), true);
assert.equal(D.rentalBlocked(promoThu, 1, 17), false);
assert.equal(D.rentalBlocked(promoThu, 1, 20), false);

const regThu = D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-10");
assert.equal(regThu.promo_active, false);
assert.equal(regThu.thursday_active, true);
assert.equal(regThu.courts, 3);
assert.equal(regThu.open_hour, 20);
assert.equal(regThu.openplay_sessions[0].start_hour, 20);
assert.equal(regThu.openplay_sessions[0].end_hour, 23);
assert.equal(regThu.openplay_rate, 150);
assert.equal(D.rentalBlocked(regThu, 3, 18), true);
assert.equal(D.rentalBlocked(regThu, 3, 19), true);
assert.equal(D.rentalBlocked(regThu, 3, 17), false);
assert.equal(D.rentalBlocked(regThu, 3, 20), false);

const regFri = D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-11");
assert.equal(regFri.thursday_active, false);
assert.equal(regFri.open_hour, 18);
assert.equal(regFri.openplay_sessions[0].start_hour, 18);
assert.equal(D.rentalBlocked(regFri, 1, 18), false);
assert.equal(D.rentalBlocked(regFri, 3, 19), false);

// Slot grid rendering on Thursdays vs Fridays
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
assert(!cell(thuPromoHtml, "1-17").includes(" disabled"));
assert(cell(thuPromoHtml, "1-18").includes(" disabled") && cell(thuPromoHtml, "1-18").includes("Closed"));
assert(cell(thuPromoHtml, "1-19").includes(" disabled") && cell(thuPromoHtml, "1-19").includes("Closed"));
assert(cell(thuPromoHtml, "2-18").includes(" disabled") && cell(thuPromoHtml, "2-18").includes("Closed"));
assert(cell(thuPromoHtml, "2-20").includes("Open Play court"));
assert(!cell(thuPromoHtml, "1-20").includes(" disabled"));

const thuRegHtml = renderGrid("2026-12-10");
for (const c of [1, 2, 3]) {
  for (const h of [18, 19]) {
    assert(cell(thuRegHtml, c + "-" + h).includes(" disabled"));
    assert(cell(thuRegHtml, c + "-" + h).includes("Closed"));
  }
}
assert(!cell(thuRegHtml, "1-17").includes(" disabled"));
assert(!cell(thuRegHtml, "3-17").includes(" disabled"));
assert(!cell(thuRegHtml, "1-20").includes(" disabled"));
assert(!cell(thuRegHtml, "3-20").includes(" disabled"));
assert(cell(thuRegHtml, "2-20").includes("Open Play court"));

// Open Play session card rendering on Thursdays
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
assert(renderOpenPlay("2026-12-03").includes("8:00 PM – 11:00 PM"));
assert(renderOpenPlay("2026-12-10").includes("8:00 PM – 11:00 PM"));
assert(renderOpenPlay("2026-12-11").includes("6:00 PM – 11:00 PM"));
console.log("PASS: frontend Thursday 6-8 PM slot grid block and 8-11 PM Open Play sessions");

// 2. Database & RPC / trigger / reschedule verification
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role;
    create schema auth; create schema storage;
    create table auth.users(id uuid,email text,email_confirmed_at timestamptz);
    create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
    create function auth.jwt() returns jsonb language sql as $$select '{"app_metadata":{"provider":"google"}}'::jsonb$$;
    create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
    create table storage.objects(id uuid,bucket_id text,metadata jsonb);`);
  await db.exec(fs.readFileSync("supabase/schema.sql", "utf8"));
  // Re-apply incremental update twice to verify idempotency.
  const updateSql = fs.readFileSync("supabase/updates/20261201_thursday_evening_block.sql", "utf8");
  await db.exec(updateSql);
  await db.exec(updateSql);
  await db.exec(`insert into public.settings(key,value) values('venue_reschedule_enabled','true') on conflict(key) do update set value=excluded.value`);

  const owner = "11111111-1111-4111-8111-111111111111";
  const customer = "22222222-2222-4222-8222-222222222222";
  const customer2 = "33333333-3333-4333-8333-333333333333";
  await db.query("insert into auth.users values($1,$4,now()),($2,$5,now()),($3,$6,now())", [owner, customer, customer2, "lopezeden1101@gmail.com", "player@example.com", "player2@example.com"]);
  const asUser = id => db.query("select set_config('test.uid',$1,false)", [id]);

  // Compute an upcoming regular Thursday and adjacent Friday (>= Dec 10, 2026 and always in the future).
  const dates = (await db.query(`
    with base as (select greatest((clock_timestamp() at time zone 'Asia/Manila')::date + 8, '2026-12-10'::date) as d)
    select (d + ((4 - extract(dow from d)::int + 7) % 7))::text as thu,
           (d + ((4 - extract(dow from d)::int + 7) % 7) + 1)::text as fri
    from base
  `)).rows[0];

  const cfgThu = (await db.query("select public.booking_config_for_date($1) as c", [dates.thu])).rows[0].c;
  const cfgFri = (await db.query("select public.booking_config_for_date($1) as c", [dates.fri])).rows[0].c;
  assert.equal(cfgThu.thursday_active, true);
  assert.deepEqual(cfgThu.blocked_hours, [18, 19]);
  assert.equal(Number(cfgThu.open_hour), 20);
  assert.equal(cfgThu.openplay_sessions[0].start_hour, 20);
  assert.equal(cfgThu.openplay_sessions[0].end_hour, 23);
  assert.equal(cfgFri.thursday_active, false);
  assert.equal(cfgFri.openplay_sessions[0].start_hour, 18);

  // Payment holds on Thursday: 18 and 19 rejected; 17 and 20 accepted; Open Play 18-23 rejected, 20-23 accepted.
  await asUser(customer);
  for (const badSlots of [
    [{ court: 1, hour: 18 }],
    [{ court: 1, hour: 19 }],
    [{ court: 3, hour: 18 }],
    [{ court: 3, hour: 19 }],
    [{ court: 1, hour: 17 }, { court: 1, hour: 18 }],
    [{ court: 3, hour: 19 }, { court: 3, hour: 20 }]
  ]) {
    const start = Math.min(...badSlots.map(s => s.hour));
    const end = Math.max(...badSlots.map(s => s.hour)) + 1;
    await assert.rejects(
      () => db.query("select public.reserve_payment_hold($1,'court',$2,$3,$4,0)", [dates.thu, JSON.stringify(badSlots), start, end]),
      /BOOKING_INVALID/
    );
  }
  await assert.rejects(
    () => db.query("select public.reserve_payment_hold($1,'openplay','[]'::jsonb,18,23,2)", [dates.thu]),
    /BOOKING_INVALID/
  );

  // Valid Thursday court rental across the break (5-6 PM + 8-9 PM) and valid Thursday Open Play (8-11 PM)
  const courtHold = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,17,21,0) as h",
    [dates.thu, JSON.stringify([{ court: 1, hour: 17 }, { court: 1, hour: 20 }])]
  )).rows[0].h;
  assert(courtHold.id);
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-THUCOURT','Player One','player@example.com','09171234567','court',$1,1,17,21,$2,4,false,0,500,0,500,'counter','pending',$3,$4)`,
    [dates.thu, JSON.stringify([{ court: 1, hour: 17 }, { court: 1, hour: 20 }]), courtHold.id, customer]
  );

  const opHold = (await db.query(
    "select public.reserve_payment_hold($1,'openplay','[]'::jsonb,20,23,2) as h",
    [dates.thu]
  )).rows[0].h;
  assert(opHold.id);
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-THUOPEN','Player One','player@example.com','09171234567','openplay',$1,null,20,23,'[]'::jsonb,2,true,1,300,80,380,'counter','pending',$2,$3)`,
    [dates.thu, opHold.id, customer]
  );

  // Reschedule checks: 2-hour Friday court booking cannot move to Thursday 17:00 (spills into 18:00), 18:00, or 19:00; CAN move to Thursday 20:00!
  const friHold = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,18,20,0) as h",
    [dates.fri, JSON.stringify([{ court: 3, hour: 18 }, { court: 3, hour: 19 }])]
  )).rows[0].h;
  const friBookingId = "55555555-5555-4555-8555-555555555555";
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values($1,'DND-FRICOURT','Player One','player@example.com','09171234567','court',$2,3,18,20,$3,4,false,0,500,0,500,'counter','pending',$4,$5)`,
    [friBookingId, dates.fri, JSON.stringify([{ court: 3, hour: 18 }, { court: 3, hour: 19 }]), friHold.id, customer]
  );
  await db.query("update public.bookings set status='confirmed' where id=$1", [friBookingId]);
  await asUser(owner);
  const reschedId = (await db.query("select public.admin_invite_reschedule($1,'Rain interruption') as id", [friBookingId])).rows[0].id;
  await asUser(customer);
  for (const badStart of [17, 18, 19]) {
    await assert.rejects(
      () => db.query("select public.propose_reschedule($1,$2,3,$3)", [reschedId, dates.thu, badStart]),
      /INVALID_SELECTION/
    );
  }
  await db.query("select public.propose_reschedule($1,$2,3,20)", [reschedId, dates.thu]);
  await asUser(owner);
  await db.query("select public.admin_decide_reschedule($1,true,'Moved to Thursday 8-10 PM')", [reschedId]);
  const movedCourt = (await db.query("select date::text as d, start_hour, end_hour from public.bookings where id=$1", [friBookingId])).rows[0];
  assert.equal(movedCourt.d, dates.thu);
  assert.equal(movedCourt.start_hour, 20);
  assert.equal(Number(movedCourt.end_hour), 22);

  // Reschedule Open Play from Friday (18-23) to Thursday automatically moves to 20-23 at same rate!
  await asUser(customer2);
  const friOpHold = (await db.query("select public.reserve_payment_hold($1,'openplay','[]'::jsonb,18,23,2) as h", [dates.fri])).rows[0].h;
  const friOpId = "66666666-6666-4666-8666-666666666666";
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values($1,'DND-FRIOPEN','Player Two','player2@example.com','09181234567','openplay',$2,null,18,23,'[]'::jsonb,2,false,0,300,0,300,'counter','pending',$3,$4)`,
    [friOpId, dates.fri, friOpHold.id, customer2]
  );
  await db.query("update public.bookings set status='confirmed' where id=$1", [friOpId]);
  await asUser(owner);
  const opReschedId = (await db.query("select public.admin_invite_reschedule($1,'Weather delay') as id", [friOpId])).rows[0].id;
  await asUser(customer2);
  await db.query("select public.propose_reschedule($1,$2,null,null)", [opReschedId, dates.thu]);
  await asUser(owner);
  await db.query("select public.admin_decide_reschedule($1,true,'Moved to Thursday Open Play')", [opReschedId]);
  const movedOp = (await db.query("select date::text as d, start_hour, end_hour, total_amount from public.bookings where id=$1", [friOpId])).rows[0];
  assert.equal(movedOp.d, dates.thu);
  assert.equal(movedOp.start_hour, 20);
  assert.equal(Number(movedOp.end_hour), 23);
  assert.equal(Number(movedOp.total_amount), 300);

  // Re-applying updateSql STILL succeeds when Thursday 20-23 Open Play and 17/20 court bookings exist!
  await db.exec(updateSql);

  await db.close();
  console.log("PASS: database holds, triggers, Open Play 20-23 and reschedule enforcement for Thursday 6-8 PM block");
})().catch(e => {
  console.error(e);
  process.exitCode = 1;
});
