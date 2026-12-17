const fs = require("node:fs");
const assert = require("node:assert/strict");
const { PGlite } = require(process.env.PGLITE_MODULE || "@electric-sql/pglite");

// Verify Admin Override HTML & JS include Book a Player controls
const overridesHtml = fs.readFileSync("dinteams/overrides.html", "utf8");
assert(overridesHtml.includes('id="playerOverridePanel"'));
assert(overridesHtml.includes('id="admCustName"'));
assert(overridesHtml.includes('id="savePlayerBookBtn"'));
const overridesJs = fs.readFileSync("assets/js/admin-overrides.js", "utf8");
assert(overridesJs.includes("admin_create_player_booking"));

(async () => {
  const db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create schema auth; create schema storage;
    create table auth.users(id uuid, email text, email_confirmed_at timestamptz);
    create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.uid', true), '')::uuid$$;
    create function auth.jwt() returns jsonb language sql as $$
      select case when nullif(current_setting('test.uid', true), '') is null then '{}'::jsonb
      else '{"app_metadata":{"provider":"google"}}'::jsonb end
    $$;
    create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(id uuid, bucket_id text, metadata jsonb);
  `);
  await db.exec(fs.readFileSync("supabase/schema.sql", "utf8"));

  const admin = "11111111-1111-4111-8111-111111111111";
  const nonAdmin = "22222222-2222-4222-8222-222222222222";
  await db.query(
    "insert into auth.users values($1,'lopezeden1101@gmail.com',now()),($2,'player@example.com',now())",
    [admin, nonAdmin]
  );

  const asUser = async uid => db.query("select set_config('test.uid', $1, false)", [uid || ""]);
  const playDate = (await db.query("select ((now() at time zone 'Asia/Manila')::date + 14)::text as d")).rows[0].d;

  // 1) Guest hold + Guest booking (no auth.uid(), blank mobile, no email, no public_nickname)
  await asUser("");
  const guestToken1 = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const guestToken2 = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

  const hold1 = (await db.query(
    "select public.reserve_payment_hold($1,'court',$2,9,10,0,$3::uuid) as h",
    [playDate, JSON.stringify([{ court: 1, hour: 9 }]), guestToken1]
  )).rows[0].h;
  assert(hold1.id);
  assert.equal(hold1.hold_token, guestToken1);

  // Competing guest cannot grab the same held slot
  await assert.rejects(
    () => db.query("select public.reserve_payment_hold($1,'court',$2,9,10,0,$3::uuid)", [playDate, JSON.stringify([{ court: 1, hour: 9 }]), guestToken2]),
    /TEMPORARILY_HELD/
  );

  // Guest submits booking with blank mobile, null email, null public_nickname
  const guestBkId = (await db.query(
    `insert into public.bookings(id,booking_ref,customer_name,public_nickname,customer_email,mobile,booking_type,date,court_number,start_hour,end_hour,slots,pax,rent_paddle,paddle_qty,court_amount,paddle_amount,total_amount,payment_method,status,payment_hold_id,booker_id)
     values(gen_random_uuid(),'DND-GUEST01','juan guest',null,null,'','court',$1,1,9,10,$2,null,false,0,200,0,200,'counter','pending',$3,null)
     returning id`,
    [playDate, JSON.stringify([{ court: 1, hour: 9 }]), hold1.id]
  )).rows[0].id;

  // Pending booking hides name on court_board; once confirmed by Admin, shows customer_name ("Juan Guest")!
  let board = (await db.query("select * from public.court_board($1) where court=1 and hour=9", [playDate])).rows;
  assert.equal(board[0].label, "Awaiting confirmation");

  await asUser(admin);
  await db.query("update public.bookings set status='confirmed' where id=$1", [guestBkId]);
  board = (await db.query("select * from public.court_board($1) where court=1 and hour=9", [playDate])).rows;
  assert.equal(board[0].label, "Juan Guest");

  // 2) Admin Book a Player via Override (admin_create_player_booking)
  await asUser(nonAdmin);
  await assert.rejects(
    () => db.query("select public.admin_create_player_booking('Walk In','', $1::date, 'court', $2::jsonb)", [playDate, JSON.stringify([{ court: 1, hour: 10 }])]),
    /ADMIN_REQUIRED/
  );

  await asUser(admin);
  // 2a) Admin books Court 1 10-12 PM (2 hrs = ₱400 + 1 paddle ₱80 = ₱480), Cash/Counter, auto-confirmed, optional blank mobile!
  const admCourt = (await db.query(
    `select public.admin_create_player_booking(
      'coach mike', '', $1::date, 'court', $2::jsonb, 4, true, 1, false, 0, 'counter', null, 'confirmed', 'Booked via Messenger'
    ) as r`,
    [playDate, JSON.stringify([{ court: 1, hour: 10 }, { court: 1, hour: 11 }])]
  )).rows[0].r;
  assert.match(admCourt.booking_ref, /^DND-/);
  assert.equal(admCourt.status, "confirmed");
  assert.equal(Number(admCourt.total_amount), 480);

  // Trying to book an overlapping slot (Court 1 10-11 AM) via Admin Override is rejected with SLOT_UNAVAILABLE
  await assert.rejects(
    () => db.query(
      "select public.admin_create_player_booking('Another Player','',$1::date,'court',$2::jsonb)",
      [playDate, JSON.stringify([{ court: 1, hour: 10 }])]
    ),
    /SLOT_UNAVAILABLE/
  );

  // 2b) Admin books a Free / Complimentary Override (₱0) on Court 3 2-3 PM
  const admFree = (await db.query(
    `select public.admin_create_player_booking(
      'VIP Sponsor', '09171234567', $1::date, 'court', $2::jsonb, 4, true, 2, false, 0, 'free', null, 'confirmed', 'Sponsor game'
    ) as r`,
    [playDate, JSON.stringify([{ court: 3, hour: 14 }])]
  )).rows[0].r;
  assert.equal(Number(admFree.total_amount), 0);

  // 2c) Admin books Open Play player via GCash without receipt upload (2 pax = ₱300)
  const admOp = (await db.query(
    `select public.admin_create_player_booking(
      'Solo Duo', '', $1::date, 'openplay', '[]'::jsonb, 2, false, 0, false, 0, 'gcash', '99887766', 'confirmed', 'Paid GCash to admin'
    ) as r`,
    [playDate]
  )).rows[0].r;
  assert.equal(Number(admOp.total_amount), 300);
  assert.equal(Number(admOp.start_hour), 18);
  assert.equal(Number(admOp.end_hour), 24);

  await db.close();
  console.log("PASS: guest holds & booking without Google sign-in, Court View customer_name fallback, and Admin Book a Player via Override");
})().catch(e => {
  console.error(e);
  process.exitCode = 1;
});
