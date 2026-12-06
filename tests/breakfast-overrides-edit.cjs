const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const { PGlite } = require(process.env.PGLITE_MODULE || "@electric-sql/pglite");

// 1. Verify Admin sidebar menu includes Booking Override across all 4 admin pages
for (const page of ["dinteams/dashboard.html", "dinteams/overrides.html", "dinteams/reports.html", "dinteams/settings.html"]) {
  const html = fs.readFileSync(page, "utf8");
  assert(html.includes('href="overrides.html" data-nav="overrides"'), "Missing overrides nav in " + page);
  assert(html.includes("Booking Override"), "Missing Booking Override label in " + page);
}
assert(fs.readFileSync("booking.html", "utf8").includes('id="breakfastPanel"'));
assert(fs.readFileSync("index.html", "utf8").includes("With Breakfast"));
const overridesHtml = fs.readFileSync("dinteams/overrides.html", "utf8");
assert(overridesHtml.includes("Schedule &amp; Court Blocks (Booking Override)"));
assert(overridesHtml.includes('id="overrideModal"'));
const overridesJs = fs.readFileSync("assets/js/admin-overrides.js", "utf8");
assert(overridesJs.includes("admin_check_booking_block_conflicts"));
assert(overridesJs.includes("Are You Sure You Want to Block This Schedule?"));
assert(overridesJs.includes("Cannot Block — Schedule Already Taken"));

// 2. Frontend unit tests for Morning Breakfast (5-8 AM) & Override Blocks
const shared = { window: { DND_CONFIG: {} }, console };
vm.runInNewContext(fs.readFileSync("assets/js/common.js", "utf8"), shared);
const D = shared.window.DND;

assert.equal(D.DEFAULT_SETTINGS.breakfast_rate, 150);
assert.equal(D.hasMorningSlot([{ court: 1, hour: 5 }]), true);
assert.equal(D.hasMorningSlot([{ court: 1, hour: 7 }]), true);
assert.equal(D.hasMorningSlot([{ court: 1, hour: 8 }]), false);
assert.equal(D.hasMorningSlot([]), false);

const blocks = [
  { scope: "court_1", start_hour: 9, end_hour: 11, label: "Maintenance" },
  { scope: "openplay", start_hour: 18, end_hour: 20, label: "Private Event" }
];
assert.equal(D.slotBlockLabel(blocks, "court", 1, 9), "Maintenance");
assert.equal(D.slotBlockLabel(blocks, "court", 3, 9), null);
const adjSess = D.adjustSessionsForBlocks([{ id: "openplay", label: "Open Play", start_hour: 18, end_hour: 23 }], blocks);
assert.equal(adjSess.length, 1);
assert.equal(adjSess[0].start_hour, 20);
assert.equal(adjSess[0].end_hour, 23);

const fullBlock = [{ scope: "all", start_hour: 18, end_hour: 23, label: "Tournament" }];
assert.equal(D.adjustSessionsForBlocks([{ id: "openplay", label: "Open Play", start_hour: 18, end_hour: 23 }], fullBlock).length, 0);

// Test computeTotals() in app.js for 5-8 AM breakfast vs 8+ AM
const appSource = fs.readFileSync("assets/js/app.js", "utf8");
const totalsSnippet = appSource.slice(appSource.indexOf("  function selectedSlotsArr()"), appSource.indexOf("  function row("));
function evalTotals(selected, withBreakfast, breakfastQty, type = "court") {
  const panel = { hidden: true };
  const ctx = {
    D,
    Math,
    state: {
      settings: D.settingsForDate(D.DEFAULT_SETTINGS, "2026-12-08"),
      selected,
      dayBlocks: [],
      type,
      sessionId: "openplay",
      pax: 2,
      rentPaddle: false,
      paddleQty: 1,
      withBreakfast,
      breakfastQty
    },
    $: id => (id === "breakfastPanel" ? panel : null)
  };
  vm.runInNewContext(totalsSnippet + ";syncBreakfastPanel();this.tot=computeTotals();", ctx);
  return { tot: ctx.tot, panelHidden: panel.hidden };
}

const morningWithBkf = evalTotals({ "1-5": true, "1-6": true }, true, 3);
assert.equal(morningWithBkf.panelHidden, false);
assert.equal(morningWithBkf.tot.court, 400);
assert.equal(morningWithBkf.tot.breakfast, 450);
assert.equal(morningWithBkf.tot.total, 850);

const laterNoBkf = evalTotals({ "1-8": true }, true, 3);
assert.equal(laterNoBkf.panelHidden, true);
assert.equal(laterNoBkf.tot.withBreakfast, false);
assert.equal(laterNoBkf.tot.breakfast, 0);
assert.equal(laterNoBkf.tot.total, 200);
console.log("PASS: frontend 5-8 AM breakfast pricing, visibility, and override block helpers");

// 3. Database tests: Breakfast validation, Override Blocks, and Admin Confirmed Booking Schedule Edit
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
  const migrationSql = fs.readFileSync("supabase/updates/20261201_breakfast_overrides_admin_edit.sql", "utf8");
  await db.exec(migrationSql);
  await db.exec(fs.readFileSync("supabase/updates/20261201_override_conflict_check.sql", "utf8"));

  const admin1 = "11111111-1111-4111-8111-111111111111";
  const admin2 = "12121212-1212-4212-8212-121212121212";
  const customer = "22222222-2222-4222-8222-222222222222";
  const customer2 = "33333333-3333-4333-8333-333333333333";
  await db.query(
    "insert into auth.users values($1,'lopezeden1101@gmail.com',now()),($2,'dcchamie25@gmail.com',now()),($3,'player@example.com',now()),($4,'player2@example.com',now())",
    [admin1, admin2, customer, customer2]
  );
  const asUser = id => db.query("select set_config('test.uid',$1,false)", [id]);

  const d1 = (await db.query("select greatest(((clock_timestamp() at time zone 'Asia/Manila')::date + 10), '2026-12-12'::date)::text as d")).rows[0].d;
  const d2 = (await db.query("select ($1::date + 1)::text as d", [d1])).rows[0].d;

  // A) Morning 5-8 AM booking with 2 breakfasts succeeds (Court ₱200 + 2x₱150 = ₱500)
  await asUser(customer);
  const holdMorning = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,5,6,0) as h",
    [d1, JSON.stringify([{ court: 1, hour: 5 }])]
  )).rows[0].h;
  const bkfBookingId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,with_breakfast,breakfast_qty,court_amount,paddle_amount,breakfast_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values($1,'DND-BKF5AM','Morning Player','player@example.com','09171234567','court',$2,1,5,6,$3,2,false,0,true,2,200,0,300,500,'counter','pending',$4,$5)`,
    [bkfBookingId, d1, JSON.stringify([{ court: 1, hour: 5 }]), holdMorning.id, customer]
  );
  const queued = (await db.query("select payload from public.booking_email_outbox where booking_ref='DND-BKF5AM'")).rows[0].payload;
  assert.equal(queued.with_breakfast, true);
  assert.equal(queued.breakfast_qty, 2);
  assert(queued.email_message.includes("With Breakfast x2"));

  // Non-morning slot (9-10 AM) with breakfast_qty > 0 is rejected!
  const hold9am = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,9,10,0) as h",
    [d1, JSON.stringify([{ court: 1, hour: 9 }])]
  )).rows[0].h;
  await assert.rejects(
    () => db.query(
      `insert into public.bookings(id,booking_ref,customer_name,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,with_breakfast,breakfast_qty,court_amount,paddle_amount,breakfast_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
       values(gen_random_uuid(),'DND-BADBKF','Morning Player','player@example.com','09171234567','court',$1,1,9,10,$2,2,false,0,true,1,200,0,150,350,'counter','pending',$3,$4)`,
      [d1, JSON.stringify([{ court: 1, hour: 9 }]), hold9am.id, customer]
    ),
    /BOOKING_INVALID/
  );
  await db.query("select public.release_payment_hold($1)", [hold9am.id]);

  // B) Admin Booking Override / Court Blocks
  await assert.rejects(
    () => db.query("select public.admin_create_booking_block($1,$1,10,12,'court_1','Unauthorized','Private Event')", [d1]),
    /ADMIN_REQUIRED/
  );

  await asUser(admin2); // Second admin can also create blocks
  // Conflict check: d1 Court 1 5-6 AM already has a booking -> has_conflict = true & BOOKING_CONFLICT!
  const conflictWithBooking = (await db.query(
    "select public.admin_check_booking_block_conflicts($1,$1,5,7,'court_1') as c",
    [d1]
  )).rows[0].c;
  assert.equal(conflictWithBooking.has_conflict, true);
  assert.equal(conflictWithBooking.existing_bookings.length, 1);
  assert.equal(conflictWithBooking.existing_bookings[0].booking_ref, "DND-BKF5AM");
  await assert.rejects(
    () => db.query("select public.admin_create_booking_block($1,$1,5,7,'court_1','Try override booked','Tournament')", [d1]),
    /BOOKING_CONFLICT/
  );
  // Same morning time on Court 3 has NO booking -> has_conflict = false!
  const clearCourt3 = (await db.query(
    "select public.admin_check_booking_block_conflicts($1,$1,5,7,'court_3') as c",
    [d1]
  )).rows[0].c;
  assert.equal(clearCourt3.has_conflict, false);

  const createRes = (await db.query(
    "select public.admin_create_booking_block($1,$1,10,12,'court_1','Company tournament','Tournament') as r",
    [d1]
  )).rows[0].r;
  assert.equal(createRes.created_count, 1);

  // Duplicate / overlapping block on Court 1 (or 'all') at 11-13 is rejected with BLOCK_CONFLICT!
  const conflictWithBlock = (await db.query(
    "select public.admin_check_booking_block_conflicts($1,$1,11,13,'all') as c",
    [d1]
  )).rows[0].c;
  assert.equal(conflictWithBlock.has_conflict, true);
  assert.equal(conflictWithBlock.existing_blocks.length, 1);
  await assert.rejects(
    () => db.query("select public.admin_create_booking_block($1,$1,11,13,'all','Duplicate block','Private Event')", [d1]),
    /BLOCK_CONFLICT/
  );

  const pubBlocks = (await db.query("select * from public.active_booking_blocks($1)", [d1])).rows;
  assert.equal(pubBlocks.length, 1);
  assert.equal(pubBlocks[0].scope, "court_1");
  assert.equal(pubBlocks[0].label, "Tournament");

  const boardRows = (await db.query("select * from public.court_board($1)", [d1])).rows;
  assert(boardRows.some(r => r.court === 1 && r.hour === 10 && r.booking_status === "blocked" && r.label === "Tournament"));

  // Customer cannot reserve blocked Court 1 10-11 AM, CAN reserve Court 3 10-11 AM
  await asUser(customer2);
  await assert.rejects(
    () => db.query("select public.reserve_payment_hold($1,'court',$2,10,11,0)", [d1, JSON.stringify([{ court: 1, hour: 10 }])]),
    /BOOKING_INVALID/
  );
  const court3Hold = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,10,11,0) as h",
    [d1, JSON.stringify([{ court: 3, hour: 10 }])]
  )).rows[0].h;
  assert(court3Hold.id);
  await db.query("select public.release_payment_hold($1)", [court3Hold.id]);

  // Unblocking Court 1 immediately reopens 10-11 AM
  await asUser(admin1);
  const blockId = (await db.query("select id from public.booking_blocks where date=$1 and active=true", [d1])).rows[0].id;
  await db.query("select public.admin_remove_booking_block($1)", [blockId]);
  await asUser(customer2);
  const reopenedHold = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,10,11,0) as h",
    [d1, JSON.stringify([{ court: 1, hour: 10 }])]
  )).rows[0].h;
  assert(reopenedHold.id);
  await db.query("select public.release_payment_hold($1)", [reopenedHold.id]);

  // C) Admin Direct Schedule Edit for Confirmed Bookings
  await asUser(customer2);
  await assert.rejects(
    () => db.query("select public.admin_edit_booking_schedule($1,$2,$3,18,19,'Hack')", [bkfBookingId, d2, JSON.stringify([{ court: 3, hour: 18 }])]),
    /ADMIN_REQUIRED/
  );

  // Pending booking cannot be schedule-edited until confirmed
  await asUser(admin1);
  await assert.rejects(
    () => db.query("select public.admin_edit_booking_schedule($1,$2,$3,18,19,'Move before confirm')", [bkfBookingId, d2, JSON.stringify([{ court: 3, hour: 18 }])]),
    /CONFIRMED_BOOKING_REQUIRED/
  );

  // Confirm the booking, then edit its schedule directly as admin
  await db.query("update public.bookings set status='confirmed' where id=$1", [bkfBookingId]);
  const edited = (await db.query(
    "select public.admin_edit_booking_schedule($1,$2,$3,18,19,'Player requested move to evening Court 3') as res",
    [bkfBookingId, d2, JSON.stringify([{ court: 3, hour: 18 }])]
  )).rows[0].res;
  assert.equal(edited.date, d2);
  assert.equal(edited.court_number, 3);
  assert.equal(edited.start_hour, 18);

  // Old slot (d1 Court 1 hour 5) is released; new slot (d2 Court 3 hour 18) is claimed; paid total (500) preserved!
  const claimsOld = (await db.query("select * from public.booking_slot_claims where date=$1 and court=1 and hour=5", [d1])).rows;
  assert.equal(claimsOld.length, 0);
  const claimsNew = (await db.query("select * from public.booking_slot_claims where date=$1 and court=3 and hour=18", [d2])).rows;
  assert.equal(claimsNew.length, 1);
  const updatedBk = (await db.query("select date::text as d, court_number, start_hour, total_amount from public.bookings where id=$1", [bkfBookingId])).rows[0];
  assert.equal(updatedBk.d, d2);
  assert.equal(updatedBk.court_number, 3);
  assert.equal(updatedBk.start_hour, 18);
  assert.equal(Number(updatedBk.total_amount), 500);

  const editLogs = (await db.query("select * from public.booking_schedule_edits where booking_id=$1", [bkfBookingId])).rows;
  assert.equal(editLogs.length, 1);
  assert.equal(editLogs[0].edited_email, "lopezeden1101@gmail.com");

  await db.close();
  console.log("PASS: database 5-8 AM breakfast, Booking Override blocks, and Admin confirmed schedule edit");
})().catch(e => {
  console.error(e);
  process.exitCode = 1;
});
