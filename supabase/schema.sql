-- ============================================================
--  DINKS & DRINKS PICKLEBALL ZONE — Supabase setup
--  HOW TO USE: Supabase Dashboard → SQL Editor → New query
--  → paste this whole file → RUN. (Safe to re-run.)
-- ============================================================

-- ---------- BOOKINGS ----------
create table if not exists public.bookings (
  id            uuid primary key default gen_random_uuid(),
  booking_ref   text unique not null,
  customer_name text not null,
  mobile        text not null,
  booking_type  text not null check (booking_type in ('court','openplay')),
  date          date not null,
  court_number  int,
  start_hour    int not null,
  end_hour      int not null,
  slots         jsonb not null default '[]'::jsonb,   -- [{court, hour}, ...] for court rentals
  pax           int,
  rent_paddle   boolean not null default false,
  paddle_qty    int not null default 0,
  court_amount  numeric not null default 0,
  paddle_amount numeric not null default 0,
  total_amount  numeric not null default 0,
  payment_method text not null check (payment_method in ('gcash','counter')),
  gcash_ref     text,
  status        text not null default 'pending' check (status in ('pending','confirmed','cancelled')),
  notes         text,
  created_at    timestamptz not null default now()
);

create index if not exists idx_bookings_date on public.bookings (date);
create index if not exists idx_bookings_status on public.bookings (status);

-- ---------- SETTINGS (prices, GCash number, hours...) ----------
create table if not exists public.settings (
  key   text primary key,
  value jsonb not null
);

insert into public.settings (key, value) values
  ('business_name', '"Dinks & Drinks"'),
  ('tagline', '"Pickleball Zone"'),
  ('location', '"Brgy. Magsaysay, Naguilian, Isabela"'),
  ('contact_number', '"+63 917 708 2805"'),
  ('facebook_url', '"https://www.facebook.com/dinksNdrinks"'),
  ('messenger_url', '"https://m.me/dinksNdrinks"'),
  ('gcash_number', '"0917 708 2805"'),
  ('gcash_name', '"Dinks & Drinks Pickleball Zone"'),
  ('courts', '3'),
  ('settings_rev', '2'),
  ('court_open_hour', '8'),
  ('court_close_hour', '17'),
  ('open_hour', '18'),
  ('close_hour', '22'),
  ('court_rate', '250'),
  ('openplay_rate', '100'),
  ('paddle_rate', '100'),
  ('paddle_per', '"booking"'),
  ('openplay_capacity', '24'),
  ('openplay_sessions', '[{"id":"openplay","label":"Open Play","start_hour":18,"end_hour":22}]')
on conflict (key) do update set value = excluded.value;

-- ---------- PUBLIC AVAILABILITY VIEW ----------
-- Customers only need to know WHICH slots are taken — never names/phones.
-- This view exposes only slot info (no personal data).
create or replace view public.public_availability
  with (security_invoker = false) as
  select booking_type, date, court_number, start_hour, end_hour, slots, pax, status
  from public.bookings;

grant select on public.public_availability to anon, authenticated;

-- ---------- ROW LEVEL SECURITY ----------
alter table public.bookings enable row level security;
alter table public.settings enable row level security;

-- Public bookings go through the CAPTCHA-verifying Edge Function only.
drop policy if exists "anon can create booking" on public.bookings;
revoke insert on public.bookings from anon;

-- Bookings: only the logged-in owner (authenticated) can read/update/delete.
drop policy if exists "owner full access bookings" on public.bookings;
create policy "owner full access bookings"
  on public.bookings for all
  to authenticated
  using (true)
  with check (true);

-- Settings: anyone may READ (so the booking page shows prices/GCash no.).
drop policy if exists "public can read settings" on public.settings;
create policy "public can read settings"
  on public.settings for select
  to anon, authenticated
  using (true);

-- Settings: only the logged-in owner can change them.
drop policy if exists "owner can write settings" on public.settings;
create policy "owner can write settings"
  on public.settings for insert
  to authenticated
  with check (true);

drop policy if exists "owner can update settings" on public.settings;
create policy "owner can update settings"
  on public.settings for update
  to authenticated
  using (true)
  with check (true);

drop policy if exists "owner can delete settings" on public.settings;
create policy "owner can delete settings"
  on public.settings for delete
  to authenticated
  using (true);

-- ============================================================
--  DONE! Next steps (see README.md):
--  1) Authentication → Users → Add user (your owner email/password)
--  2) Settings → API → copy Project URL + anon key into
--     assets/js/config.js
-- ============================================================
-- Does not change existing bookings. Receipts are private, not public URLs.
alter table public.bookings add column if not exists payment_proof_path text;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('payment-proofs', 'payment-proofs', false, 1048576, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 1048576,
allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists "owner can read payment proofs" on storage.objects;
create policy "owner can read payment proofs" on storage.objects for select
to authenticated using (bucket_id = 'payment-proofs');
-- Anonymous users get no direct upload/read policy. The CAPTCHA-verified
-- function uploads through its server-only service role after checking the file.
insert into public.settings (key, value) values ('gcash_qr_url', '""'::jsonb)
on conflict (key) do nothing;
-- Approved Google accounts only. Safe to re-run; no bookings are deleted.
begin;
create or replace function public.is_dnd_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    (auth.jwt() -> 'app_metadata' ->> 'provider') = 'google'
    and exists (
      select 1 from auth.users u
      where u.id = auth.uid()
        and u.email_confirmed_at is not null
        and lower(u.email) in ('lopezeden1101@gmail.com', 'dcchamie25@gmail.com')
    ), false);
$$;
revoke all on function public.is_dnd_admin() from public;
grant execute on function public.is_dnd_admin() to authenticated;

drop policy if exists "owner full access bookings" on public.bookings;
create policy "owner full access bookings" on public.bookings for all to authenticated
using ((select public.is_dnd_admin())) with check ((select public.is_dnd_admin()));

drop policy if exists "owner can write settings" on public.settings;
create policy "owner can write settings" on public.settings for insert to authenticated
with check ((select public.is_dnd_admin()));
drop policy if exists "owner can update settings" on public.settings;
create policy "owner can update settings" on public.settings for update to authenticated
using ((select public.is_dnd_admin())) with check ((select public.is_dnd_admin()));
drop policy if exists "owner can delete settings" on public.settings;
create policy "owner can delete settings" on public.settings for delete to authenticated
using ((select public.is_dnd_admin()));

drop policy if exists "owner can read payment proofs" on storage.objects;
create policy "owner can read payment proofs" on storage.objects for select to authenticated
using (bucket_id = 'payment-proofs' and (select public.is_dnd_admin()));
commit;
-- Run once in SQL Editor before deploying the updated create-booking function.
-- A pre-existing court overlap aborts this transaction without deleting data.
begin;
lock table public.bookings in access exclusive mode;

create table if not exists public.booking_slot_claims (
  booking_id uuid not null references public.bookings(id) on delete cascade,
  date date not null,
  court int not null,
  hour int not null,
  primary key (date, court, hour)
);
alter table public.booking_slot_claims enable row level security;
revoke all on public.booking_slot_claims from anon, authenticated;

-- Atomic counters prevent over-capacity even under concurrent transactions.
create table if not exists public.booking_session_counts (
  date date not null,
  start_hour int not null,
  players int not null check (players >= 0),
  primary key (date, start_hour)
);
alter table public.booking_session_counts enable row level security;
revoke all on public.booking_session_counts from anon, authenticated;
insert into public.booking_session_counts (date,start_hour,players)
select date,start_hour,sum(pax)::int from public.bookings
where booking_type = 'openplay' and status <> 'cancelled'
group by date,start_hour
on conflict (date,start_hour) do update set players = excluded.players;

-- Backfill occupied slots; the primary key rejects existing double bookings.
insert into public.booking_slot_claims (booking_id, date, court, hour)
select b.id, b.date, (s->>'court')::int, (s->>'hour')::int
from public.bookings b cross join lateral jsonb_array_elements(b.slots) s
where b.booking_type = 'court' and b.status <> 'cancelled'
and not exists (select 1 from public.booking_slot_claims c where c.booking_id = b.id);

create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units int;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  select jsonb_object_agg(key, value) into cfg from public.settings;

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or hour < (cfg->>'court_open_hour')::int or hour >= (cfg->>'court_close_hour')::int
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::int = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;

create or replace function public.claim_booking_slots()
returns trigger language plpgsql security definer set search_path = '' as $$
declare cap int; accepted int;
begin
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and NEW.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then return NEW; end if;
  if NEW.booking_type = 'openplay' and NEW.status <> 'cancelled' then
    select (value #>> '{}')::int into cap from public.settings where key = 'openplay_capacity';
    insert into public.booking_session_counts as counts (date,start_hour,players)
    values (NEW.date,NEW.start_hour,NEW.pax)
    on conflict (date,start_hour) do update set players = counts.players + excluded.players
    where counts.players + excluded.players <= cap
    returning players into accepted;
    if accepted is null or accepted > cap then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
  end if;
  if NEW.booking_type = 'court' and NEW.status <> 'cancelled' then
    insert into public.booking_slot_claims (booking_id,date,court,hour)
      select NEW.id, NEW.date, (s->>'court')::int, (s->>'hour')::int
      from jsonb_array_elements(NEW.slots) s
      on conflict (date,court,hour) do update set booking_id = excluded.booking_id
      where public.booking_slot_claims.booking_id = excluded.booking_id;
    if (select count(*) from public.booking_slot_claims where booking_id = NEW.id) <> jsonb_array_length(NEW.slots) then
      raise exception using errcode = 'P0001', message = 'SLOT_UNAVAILABLE';
    end if;
  end if;
  return NEW;
end;
$$;
revoke all on function public.enforce_booking_safety(), public.claim_booking_slots() from public;
drop trigger if exists enforce_booking_safety on public.bookings;
create trigger enforce_booking_safety before insert or update or delete on public.bookings
for each row execute function public.enforce_booking_safety();
drop trigger if exists claim_booking_slots on public.bookings;
create trigger claim_booking_slots after insert or update on public.bookings
for each row execute function public.claim_booking_slots();
commit;
begin;
alter table public.bookings add column if not exists customer_email text;
-- Existing bookings can keep a NULL email. New website bookings supply one.
alter table public.bookings drop constraint if exists bookings_customer_email_valid;
alter table public.bookings add constraint bookings_customer_email_valid check (
  customer_email is null or (
    length(customer_email) <= 254
    and customer_email ~ '^[A-Za-z0-9._%+!-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
  )
);
create table if not exists public.booking_email_outbox (
  id uuid primary key default gen_random_uuid(),
  booking_ref text not null,
  payload jsonb not null,
  state text not null default 'pending' check (state in ('pending','sending','sent','failed')),
  attempts int not null default 0,
  available_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
alter table public.booking_email_outbox enable row level security;
revoke all on public.booking_email_outbox from anon, authenticated;
grant all on public.booking_email_outbox to service_role;

create or replace function public.queue_booking_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if NEW.customer_email is null then return NEW; end if;
  if TG_OP = 'INSERT' and (
    (select count(*) from public.bookings where created_at > now()-interval '30 minutes'
      and (lower(customer_email) = lower(NEW.customer_email) or mobile = NEW.mobile)) > 3
  ) then raise exception using errcode='P0001', message='BOOKING_RATE_LIMIT'; end if;
  if TG_OP = 'UPDATE' and OLD.status = NEW.status then return NEW; end if;
  insert into public.booking_email_outbox(booking_ref,payload) values (
    NEW.booking_ref,
    jsonb_build_object('to',NEW.customer_email,'ref',NEW.booking_ref,
      'status',NEW.status,'date',NEW.date,'type',NEW.booking_type,
      'start_hour',NEW.start_hour,'end_hour',NEW.end_hour,'slots',NEW.slots,
      'total',NEW.total_amount,'payment',NEW.payment_method)
  );
  return NEW;
end;
$$;
revoke all on function public.queue_booking_email() from public;
drop trigger if exists queue_booking_email on public.bookings;
create trigger queue_booking_email after insert or update of status on public.bookings
for each row execute function public.queue_booking_email();

-- Only the server can claim jobs. Row locks prevent two workers claiming one job.
create or replace function public.claim_booking_emails(p_ref text)
returns setof public.booking_email_outbox
language sql security definer set search_path = '' as $$
  update public.booking_email_outbox o set state='sending', attempts=o.attempts+1,
    available_at=now()+interval '2 minutes'
  where o.id in (
    select id from public.booking_email_outbox
    where (p_ref is null or booking_ref=p_ref)
      and state in ('pending','sending') and available_at <= now()
      and attempts < 5 and created_at > now()-interval '6 days'
    order by created_at limit 5 for update skip locked
  ) returning o.*;
$$;
revoke all on function public.claim_booking_emails(text) from public, anon, authenticated;
grant execute on function public.claim_booking_emails(text) to service_role;
commit;

-- Editable plain-text email messages. Preserves existing owner settings and queued emails.
begin;
insert into public.settings (key,value) values
  ('email_pending_message', '"Thank you for booking with Dinks & Drinks. We have received your request and will review it shortly."'::jsonb),
  ('email_confirmed_message', '"Your booking is confirmed. Please arrive 15 minutes before your scheduled game and keep your reference handy."'::jsonb),
  ('email_cancelled_message', '"Your booking has been cancelled. Please contact our team if you have questions about your booking or payment."'::jsonb),
  ('email_footer', '"Questions? Reply to this business email or message https://www.facebook.com/dinksNdrinks"'::jsonb)
on conflict (key) do nothing;

create or replace function public.queue_booking_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if NEW.customer_email is null then return NEW; end if;
  if TG_OP = 'INSERT' and (
    (select count(*) from public.bookings where created_at > now()-interval '30 minutes'
      and (lower(customer_email) = lower(NEW.customer_email) or mobile = NEW.mobile)) > 3
  ) then raise exception using errcode='P0001', message='BOOKING_RATE_LIMIT'; end if;
  if TG_OP = 'UPDATE' and OLD.status = NEW.status then return NEW; end if;
  insert into public.booking_email_outbox(booking_ref,payload) values (
    NEW.booking_ref,
    jsonb_build_object('to',NEW.customer_email,'ref',NEW.booking_ref,
      'status',NEW.status,'date',NEW.date,'type',NEW.booking_type,
      'start_hour',NEW.start_hour,'end_hour',NEW.end_hour,'slots',NEW.slots,
      'total',NEW.total_amount,'payment',NEW.payment_method,
      'email_message',left((select value #>> '{}' from public.settings
        where key='email_' || NEW.status || '_message'),1600),
      'email_footer',left((select value #>> '{}' from public.settings
        where key='email_footer'),800))
  );
  return NEW;
end;
$$;
commit;
-- Only explicitly provided nicknames are public. Never backfill from customer_name.
alter table public.bookings add column if not exists public_nickname text;
alter table public.bookings drop constraint if exists bookings_public_nickname_check;
alter table public.bookings add constraint bookings_public_nickname_check check (
  public_nickname is null or (char_length(btrim(public_nickname)) between 2 and 30
    and public_nickname !~ '[[:cntrl:]]')
);

-- Narrow public projection: no IDs, full names, email, mobile, notes or payment data.
create or replace function public.court_board(p_date date)
returns table(court integer, hour integer, label text, booking_status text)
language sql stable security definer set search_path = '' as $$
  select distinct (s.value->>'court')::integer, (s.value->>'hour')::integer,
    case when b.status = 'confirmed' then coalesce(nullif(btrim(b.public_nickname), ''), 'Reserved')
      else 'Awaiting confirmation' end,
    b.status::text
  from public.bookings b
  cross join lateral jsonb_array_elements(b.slots) s
  where b.date = p_date and b.booking_type = 'court' and b.status in ('pending','confirmed')
    and p_date between (now() at time zone 'Asia/Manila')::date - 30
      and (now() at time zone 'Asia/Manila')::date + 365
  union
  select b.court_number::integer, h::integer,
    case when b.status = 'confirmed' then coalesce(nullif(btrim(b.public_nickname), ''), 'Reserved')
      else 'Awaiting confirmation' end, b.status::text
  from public.bookings b cross join lateral generate_series(b.start_hour,b.end_hour-1) h
  where b.date = p_date and b.booking_type = 'court' and b.status in ('pending','confirmed')
    and jsonb_array_length(b.slots)=0
    and p_date between (now() at time zone 'Asia/Manila')::date - 30
      and (now() at time zone 'Asia/Manila')::date + 365;
$$;
revoke all on function public.court_board(date) from public;
grant execute on function public.court_board(date) to anon, authenticated;
-- Add owner-approved Google admin without granting access to arbitrary signups.
begin;
create or replace function public.is_dnd_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    (auth.jwt() -> 'app_metadata' ->> 'provider') = 'google'
    and exists (
      select 1 from auth.users u
      where u.id = auth.uid()
        and u.email_confirmed_at is not null
        and lower(u.email) in (
          'lopezeden1101@gmail.com',
          'dcchamie25@gmail.com',
          'rplopez.cpa@gmail.com'
        )
    ), false);
$$;
revoke all on function public.is_dnd_admin() from public;
grant execute on function public.is_dnd_admin() to authenticated;
commit;

-- At most two queued notification jobs per booking reference. Never delete the
-- outbox history to reset this limit. Existing delivered mail cannot be recalled.
begin;
create or replace function public.queue_booking_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if NEW.customer_email is null then return NEW; end if;
  if TG_OP = 'INSERT' and (
    (select count(*) from public.bookings where created_at > now()-interval '30 minutes'
      and (lower(customer_email) = lower(NEW.customer_email) or mobile = NEW.mobile)) > 3
  ) then raise exception using errcode='P0001', message='BOOKING_RATE_LIMIT'; end if;
  if TG_OP = 'UPDATE' and OLD.status = NEW.status then return NEW; end if;
  -- Status updates on the same booking hold its row lock, serializing this check.
  -- Count all jobs, including failed/uncertain ones: retry is not a new email.
  if (select count(*) from public.booking_email_outbox where booking_ref=NEW.booking_ref) >= 2
    then return NEW; end if;
  -- Only receipt plus the first decision; reverting to pending never emails again.
  if TG_OP = 'UPDATE' and NEW.status = 'pending' then return NEW; end if;
  insert into public.booking_email_outbox(booking_ref,payload) values (
    NEW.booking_ref,
    jsonb_build_object('to',NEW.customer_email,'ref',NEW.booking_ref,
      'status',NEW.status,'date',NEW.date,'type',NEW.booking_type,
      'start_hour',NEW.start_hour,'end_hour',NEW.end_hour,'slots',NEW.slots,
      'total',NEW.total_amount,'payment',NEW.payment_method,
      'email_message',left((select value #>> '{}' from public.settings
        where key='email_' || NEW.status || '_message'),1600),
      'email_footer',left((select value #>> '{}' from public.settings
        where key='email_footer'),800))
  );
  return NEW;
end;
$$;

-- Stop excess old queued jobs. Already in-flight sends cannot be recalled.
with ranked as (
  select id, row_number() over (partition by booking_ref order by created_at,id) as n
  from public.booking_email_outbox
)
update public.booking_email_outbox o set state='failed', attempts=greatest(o.attempts,5)
from ranked r where o.id=r.id and r.n>2 and o.state='pending';
commit;

-- Owner-requested rates and court allocation. Apply before website/Edge update.
begin;
-- Never silently invalidate pre-existing evening Court 2/3 rentals.
do $$
begin
  if exists (
    select 1 from public.booking_slot_claims
    where court in (2,3) and hour >= 18
      and date >= (now() at time zone 'Asia/Manila')::date
  ) then raise exception 'EXISTING_EVENING_RENTALS: review Court 2/3 future evening rentals before assigning Open Play. No changes applied.';
  end if;
end;
$$;
insert into public.settings(key,value) values
 ('court_rate','250'::jsonb), ('openplay_rate','150'::jsonb),
 ('paddle_rate','80'::jsonb), ('ball_rate','50'::jsonb),
 ('court_open_hour','5'::jsonb), ('court_close_hour','24'::jsonb),
 ('open_hour','18'::jsonb), ('close_hour','22'::jsonb),
 ('openplay_sessions','[{"id":"openplay","label":"Open Play","start_hour":18,"end_hour":22}]'::jsonb)
on conflict(key) do update set value=excluded.value;
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units int;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  select jsonb_object_agg(key, value) into cfg from public.settings;

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or (court in (2,3) and hour >= (cfg->>'open_hour')::int)
         or hour < (cfg->>'court_open_hour')::int or hour >= (cfg->>'court_close_hour')::int
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::int = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;

commit;

-- December 1-7, 2026 soft-opening promo, selected by PLAY DATE, not payment date.
begin;
insert into public.settings(key,value) values
 ('promo_enabled','true'::jsonb), ('promo_start','"2026-12-01"'::jsonb),
 ('promo_end','"2026-12-07"'::jsonb), ('promo_court_rate','150'::jsonb),
 ('promo_openplay_rate','100'::jsonb), ('promo_open_hour','16'::jsonb),
 ('promo_close_hour','23.5'::jsonb)
on conflict(key) do update set value=excluded.value;

create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path='' as $$
 with config as (select jsonb_object_agg(key,value) as c from public.settings)
 select case when coalesce((c->>'promo_enabled')::boolean,false)
   and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
 then c || jsonb_build_object(
   'court_rate',c->'promo_court_rate','openplay_rate',c->'promo_openplay_rate',
   'court_open_hour',c->'promo_open_hour','court_close_hour',c->'promo_close_hour')
 else c end from config;
$$;
revoke all on function public.booking_config_for_date(date) from public;
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units int;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or (court in (2,3) and hour >= (cfg->>'open_hour')::int)
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::int = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;

commit;

-- Owner: one court during December1-7. Proposed non-overlapping shared timetable:
-- Court1 rental16-18 and22-23; Open Play18-22. Confirm schedule before launch.
begin;
do $$
begin
 if exists (
   select 1 from public.booking_slot_claims where date between '2026-12-01'::date and '2026-12-07'::date
     and (court<>1 or hour between 18 and 21)
 ) then raise exception 'PROMO_COURT_CONFLICT: review existing promo rentals; no reservations were cancelled.';
 end if;
end;
$$;
insert into public.settings(key,value) values ('promo_courts','1'::jsonb)
on conflict(key) do update set value=excluded.value;
-- Preserve a custom QR already set by the owner; populate an empty/unset setting.
insert into public.settings(key,value) values ('gcash_qr_url','"/assets/img/gcash-payment-qr.jpg"'::jsonb)
on conflict(key) do update set value=excluded.value where public.settings.value in ('""'::jsonb,'null'::jsonb);
create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path='' as $$
 with config as (select jsonb_object_agg(key,value) as c from public.settings)
 select case when coalesce((c->>'promo_enabled')::boolean,false)
   and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
 then c || jsonb_build_object(
   'courts',coalesce(c->'promo_courts','1'::jsonb),'promo_active',true,
   'court_rate',c->'promo_court_rate','openplay_rate',c->'promo_openplay_rate',
   'court_open_hour',c->'promo_open_hour','court_close_hour',c->'promo_close_hour')
 else c end from config;
$$;
revoke all on function public.booking_config_for_date(date) from public;
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units int;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court=1 and hour >= (cfg->>'open_hour')::int and hour < (cfg->>'close_hour')::int)
           or (not coalesce((cfg->>'promo_active')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::int = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;

commit;

-- Supersedes migration012's single-court proposal: TWO courts are ready.
-- Promo Court1 rental16-23 full hours, Court2 Open Play18-22; Court3 unavailable.
begin;
do $$
begin
 if exists (
   select 1 from public.booking_slot_claims
   where date between '2026-12-01'::date and '2026-12-07'::date and court<>1
 ) then raise exception 'PROMO_COURT_CONFLICT: existing promo rentals outside Court1 need staff review. No reservations cancelled.';
 end if;
end;
$$;
-- Keep Court3 unavailable after promo too, until staff explicitly mark it ready.
insert into public.settings(key,value) values ('promo_courts','2'::jsonb), ('courts','2'::jsonb)
on conflict(key) do update set value=excluded.value;
insert into public.settings(key,value) values ('gcash_qr_url','"/assets/img/gcash-payment-qr.jpg"'::jsonb)
on conflict(key) do update set value=excluded.value where public.settings.value in ('""'::jsonb,'null'::jsonb);
create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path='' as $$
 with config as (select jsonb_object_agg(key,value) as c from public.settings)
 select case when coalesce((c->>'promo_enabled')::boolean,false)
   and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
 then c || jsonb_build_object(
   'courts',coalesce(c->'promo_courts','2'::jsonb),'promo_active',true,
   'court_rate',c->'promo_court_rate','openplay_rate',c->'promo_openplay_rate',
   'court_open_hour',c->'promo_open_hour','court_close_hour',c->'promo_close_hour')
 else c end from config;
$$;
revoke all on function public.booking_config_for_date(date) from public;
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units int;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court<>1)
           or (not coalesce((cfg->>'promo_active')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::int = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;

commit;

-- Open Play on Court2 ends23:30. Start remains18:00 pending owner instruction.
begin;
-- Recreate only the existing minimal public view to allow numeric session ends.
drop view if exists public.public_availability;
alter table public.bookings alter column end_hour type numeric using end_hour::numeric;
alter table public.bookings drop constraint if exists bookings_end_hour_half_step;
alter table public.bookings add constraint bookings_end_hour_half_step
 check(end_hour > start_hour and end_hour <= 24 and mod(end_hour * 2,1)=0);
create view public.public_availability with (security_invoker=false) as
 select booking_type,date,court_number,start_hour,end_hour,slots,pax,status from public.bookings;
grant select on public.public_availability to anon,authenticated;
insert into public.settings(key,value) values
 ('close_hour','23.5'::jsonb),
 ('openplay_sessions','[{"id":"openplay","label":"Open Play","start_hour":18,"end_hour":23.5}]'::jsonb)
on conflict(key) do update set value=excluded.value;
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units numeric;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court<>1)
           or (not coalesce((cfg->>'promo_active')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::numeric = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;

commit;

-- Owner chose 11:00 PM, replacing the earlier 11:30 PM proposal.
-- Preserve existing reservations and totals; only new booking settings change.
begin;
insert into public.settings(key,value) values
 ('close_hour','23'::jsonb),
 ('promo_close_hour','23'::jsonb),
 ('openplay_sessions','[{"id":"openplay","label":"Open Play","start_hour":18,"end_hour":23}]'::jsonb)
on conflict(key) do update set value=excluded.value;
commit;

-- Admin rejection reason; existing bookings and email history are preserved.
begin;
alter table public.bookings add column if not exists cancellation_reason text
 check (cancellation_reason is null or char_length(cancellation_reason) between 5 and 500);
create or replace function public.queue_booking_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if NEW.customer_email is null then return NEW; end if;
  if TG_OP = 'INSERT' and (
    (select count(*) from public.bookings where created_at > now()-interval '30 minutes'
      and (lower(customer_email) = lower(NEW.customer_email) or mobile = NEW.mobile)) > 3
  ) then raise exception using errcode='P0001', message='BOOKING_RATE_LIMIT'; end if;
  if TG_OP = 'UPDATE' and OLD.status = NEW.status then return NEW; end if;
  -- Status updates on the same booking hold its row lock, serializing this check.
  -- Count all jobs, including failed/uncertain ones: retry is not a new email.
  if (select count(*) from public.booking_email_outbox where booking_ref=NEW.booking_ref) >= 2
    then return NEW; end if;
  -- Only receipt plus the first decision; reverting to pending never emails again.
  if TG_OP = 'UPDATE' and NEW.status = 'pending' then return NEW; end if;
  insert into public.booking_email_outbox(booking_ref,payload) values (
    NEW.booking_ref,
    jsonb_build_object('to',NEW.customer_email,'ref',NEW.booking_ref,
      'status',NEW.status,'date',NEW.date,'type',NEW.booking_type,
      'start_hour',NEW.start_hour,'end_hour',NEW.end_hour,'slots',NEW.slots,
      'total',NEW.total_amount,'payment',NEW.payment_method,
      'email_message',coalesce(left((select value #>> '{}' from public.settings
        where key='email_' || NEW.status || '_message'),case when NEW.status='cancelled' then 1080 else 1600 end),'Your booking status has been updated.') ||
        case when NEW.status='cancelled' and NEW.cancellation_reason is not null
          then E'\n\nReason: ' || NEW.cancellation_reason else '' end,
      'email_footer',left((select value #>> '{}' from public.settings
        where key='email_footer'),800))
  );
  return NEW;
end;
$$;

commit;
-- Incremental update AFTER the complete existing-site bundle already applied.
-- Does not change existing totals, payment proof paths or email history.
begin;
insert into public.settings(key,value) values
 ('courts_ready_from','"2026-12-08"'::jsonb), ('courts_ready_count','3'::jsonb)
on conflict(key) do update set value=excluded.value;
create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path='' as $$
 with config as (select jsonb_object_agg(key,value) as c from public.settings),
 effective as (
 select case when coalesce((c->>'promo_enabled')::boolean,false)
   and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
 then c || jsonb_build_object(
   'courts',coalesce(c->'promo_courts','2'::jsonb),'promo_active',true,
   'court_rate',c->'promo_court_rate','openplay_rate',c->'promo_openplay_rate',
   'court_open_hour',c->'promo_open_hour','court_close_hour',c->'promo_close_hour')
 else c end as c from config)
 select case when p_date >= (c->>'courts_ready_from')::date
 then c || jsonb_build_object('courts',c->'courts_ready_count') else c end from effective;
$$;
revoke all on function public.booking_config_for_date(date) from public;
commit;

-- December8 onwards: Courts1/3 rental, Court2 ONLY Open Play.
-- Existing booking totals and receipt files remain unchanged.
begin;
create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path='' as $$
 with config as (select jsonb_object_agg(key,value) as c from public.settings),
 effective as (
 select case when coalesce((c->>'promo_enabled')::boolean,false)
   and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
 then c || jsonb_build_object(
   'courts',coalesce(c->'promo_courts','2'::jsonb),'promo_active',true,
   'court_rate',c->'promo_court_rate','openplay_rate',c->'promo_openplay_rate',
   'court_open_hour',c->'promo_open_hour','court_close_hour',c->'promo_close_hour')
 else c end as c from config)
 select case when p_date >= (c->>'courts_ready_from')::date
 then c || jsonb_build_object('courts',c->'courts_ready_count','rental_courts_1_3',true) else c end from effective;
$$;
revoke all on function public.booking_config_for_date(date) from public;
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units numeric;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court<>1)
           or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court=2)
           or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::numeric = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;


commit;
-- Admin-only usage estimates. No file names, receipt paths or customer data returned.
begin;
create or replace function public.admin_usage_estimate()
returns jsonb language plpgsql security definer set search_path='' as $$
declare storage_bytes bigint; db_bytes bigint;
begin
 if not public.is_dnd_admin() then
   raise exception 'Admin access required' using errcode='42501';
 end if;
 -- All active Storage objects in this project, not just payment receipts.
 select coalesce(sum(case when metadata->>'size' ~ '^[0-9]{1,18}$'
   then (metadata->>'size')::bigint else 0 end),0)::bigint
 into storage_bytes from storage.objects;
 db_bytes := pg_database_size(current_database());
 return jsonb_build_object('storage_bytes',storage_bytes,'database_bytes',db_bytes,
   'storage_missing_sizes',(select count(*) from storage.objects
     where coalesce(metadata->>'size','') !~ '^[0-9]{1,18}$'),
   'checked_at',clock_timestamp());
end;
$$;
revoke all on function public.admin_usage_estimate() from public,anon;
grant execute on function public.admin_usage_estimate() to authenticated;
commit;
-- Customer-reported receipt time, NOT a verified/settled payment timestamp.
-- Null retained for historical bookings and older clients.
begin;
alter table public.bookings add column if not exists payment_reported_at timestamptz;
create or replace function public.validate_payment_reported_time()
returns trigger language plpgsql set search_path='' as $$
begin
 if NEW.payment_reported_at is not null and
   (NEW.payment_reported_at < timestamptz '2000-01-01 00:00:00+00'
    or NEW.payment_reported_at > clock_timestamp() + interval '5 minutes') then
   raise exception 'Invalid payment date/time' using errcode='22007';
 end if;
 return NEW;
end;
$$;
drop trigger if exists validate_payment_reported_time on public.bookings;
create trigger validate_payment_reported_time before insert or update of payment_reported_at
 on public.bookings for each row execute function public.validate_payment_reported_time();
commit;
-- New/edited customer mobiles: exactly 11 digits starting09.
-- Historical rows are not rewritten; status-only admin decisions still work.
begin;
create or replace function public.validate_customer_mobile()
returns trigger language plpgsql set search_path='' as $$
begin
 if TG_OP='UPDATE' then
   if NEW.mobile is not distinct from OLD.mobile then return NEW; end if;
 end if;
 if NEW.mobile is null or NEW.mobile !~ '^09[0-9]{9}$' then
   raise exception 'Mobile number must be 11 digits starting with09' using errcode='22023';
 end if;
 return NEW;
end;
$$;
drop trigger if exists validate_customer_mobile on public.bookings;
create trigger validate_customer_mobile before insert or update of mobile on public.bookings
 for each row execute function public.validate_customer_mobile();
commit;
-- Apply after pending incremental court/auth/payment updates. Existing rows retained.
begin;
insert into public.settings(key,value) values ('court_close_hour','23'::jsonb),('promo_close_hour','23'::jsonb),('payment_holds_enabled','true'::jsonb)
on conflict(key) do update set value=excluded.value;
create table if not exists public.booking_payment_holds(
 id uuid primary key default gen_random_uuid(), user_id uuid not null,
 date date not null, booking_type text not null check(booking_type in ('court','openplay')),
 slots jsonb not null, start_hour integer not null, end_hour numeric not null,
 pax integer not null default 0, expires_at timestamptz not null,
 created_at timestamptz not null default clock_timestamp(), consumed_ref text, released_at timestamptz
);
create index if not exists booking_payment_holds_active on public.booking_payment_holds(date,expires_at);
alter table public.booking_payment_holds enable row level security;
revoke all on public.booking_payment_holds from anon,authenticated;
alter table public.bookings add column if not exists payment_hold_id uuid;
alter table public.bookings add column if not exists booker_id uuid;
create or replace function public.reserve_payment_hold(p_date date,p_type text,p_slots jsonb,p_start integer,p_end numeric,p_pax integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cfg jsonb; uid uuid := auth.uid(); item jsonb; c integer; h integer; used integer; hid uuid; deadline timestamptz;
 local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
 if uid is null or coalesce(auth.jwt()->'app_metadata'->>'provider','')<>'google' or not exists(select 1 from auth.users where id=uid and email_confirmed_at is not null) then raise exception 'SIGN_IN_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 if p_date is null or p_date<local_now::date or p_date>local_now::date+365 or p_type is null or p_type not in ('court','openplay') then raise exception 'BOOKING_INVALID'; end if;
 cfg:=public.booking_config_for_date(p_date);
 -- Repeated requests reuse the same hold, never extend its payment deadline.
 select id,expires_at into hid,deadline from public.booking_payment_holds
 where user_id=uid and date=p_date and booking_type=p_type and slots=p_slots
 and start_hour=p_start and end_hour=p_end and pax=coalesce(p_pax,0)
 and released_at is null and consumed_ref is null and expires_at>clock_timestamp() limit 1;
 if hid is not null then return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp()); end if;
 if exists(select 1 from public.booking_payment_holds where user_id=uid and released_at is null and consumed_ref is null and expires_at>clock_timestamp()) then raise exception 'ACTIVE_HOLD_EXISTS: finish or release your current hold first'; end if;
 if p_type='court' then
   if p_slots is null or jsonb_typeof(p_slots)<>'array' or jsonb_array_length(p_slots) not between 1 and 100 then raise exception 'BOOKING_INVALID'; end if;
   if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(p_slots) s)<>jsonb_array_length(p_slots) then raise exception 'BOOKING_INVALID'; end if;
   for item in select * from jsonb_array_elements(p_slots) loop
     if coalesce(item->>'court','')!~'^[0-9]+$' or coalesce(item->>'hour','')!~'^[0-9]+$' then raise exception 'BOOKING_INVALID'; end if;
     c:=(item->>'court')::integer;h:=(item->>'hour')::integer;
     if c<1 or c>(cfg->>'courts')::int or h<(cfg->>'court_open_hour')::numeric or h+1>(cfg->>'court_close_hour')::numeric
       or (p_date=local_now::date and h<=extract(hour from local_now))
       or (coalesce((cfg->>'promo_active')::boolean,false) and c<>1)
       or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c=2)
       or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c in(2,3) and h>=(cfg->>'open_hour')::int)
       then raise exception 'BOOKING_INVALID'; end if;
     if exists(select 1 from public.booking_slot_claims where date=p_date and court=c and hour=h) then raise exception 'SLOT_UNAVAILABLE'; end if;
     if exists(select 1 from public.booking_payment_holds ph cross join lateral jsonb_array_elements(ph.slots) s
       where ph.date=p_date and ph.booking_type='court' and ph.released_at is null and ph.consumed_ref is null and ph.expires_at>clock_timestamp()
       and (s->>'court')::int=c and (s->>'hour')::int=h) then raise exception 'TEMPORARILY_HELD'; end if;
   end loop;
   if p_start is distinct from (select min((s->>'hour')::int) from jsonb_array_elements(p_slots) s) or p_end is distinct from (select max((s->>'hour')::int)+1 from jsonb_array_elements(p_slots) s) then raise exception 'BOOKING_INVALID'; end if;
 else
   if p_slots is distinct from '[]'::jsonb or p_pax is null or p_pax<1 or p_pax>(cfg->>'openplay_capacity')::int
     or not exists(select 1 from jsonb_array_elements(cfg->'openplay_sessions') s where (s->>'start_hour')::int=p_start and (s->>'end_hour')::numeric=p_end)
     or (p_date=local_now::date and p_start<=extract(hour from local_now)) then raise exception 'BOOKING_INVALID'; end if;
   select coalesce(sum(pax),0) into used from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled';
   used:=used+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and consumed_ref is null and released_at is null);
   if used+p_pax>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
 end if;
 deadline:=clock_timestamp()+interval '3 minutes';
 insert into public.booking_payment_holds(user_id,date,booking_type,slots,start_hour,end_hour,pax,expires_at)
 values(uid,p_date,p_type,p_slots,p_start,p_end,coalesce(p_pax,0),deadline) returning id into hid;
 return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp());
end;
$$;
create or replace function public.release_payment_hold(p_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'SIGN_IN_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 update public.booking_payment_holds set released_at=clock_timestamp() where id=p_id and user_id=auth.uid() and consumed_ref is null;
end;
$$;
drop function if exists public.payment_hold_availability(date);
create or replace function public.payment_hold_availability(p_date date)
returns table(booking_type text,slots jsonb,start_hour integer,end_hour numeric,pax integer,expires_at timestamptz,is_own boolean)
language sql stable security definer set search_path='' as $$
 select h.booking_type,h.slots,h.start_hour,h.end_hour,h.pax,h.expires_at,(h.user_id=auth.uid()) from public.booking_payment_holds h
 where auth.uid() is not null and h.date=p_date and h.expires_at>clock_timestamp() and h.consumed_ref is null and h.released_at is null;
$$;
create or replace function public.my_payment_hold()
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',id,'expires_at',expires_at,'server_now',clock_timestamp())
 from public.booking_payment_holds where user_id=auth.uid() and consumed_ref is null and released_at is null
 and expires_at>clock_timestamp() order by created_at desc limit 1;
$$;
revoke all on function public.my_payment_hold() from public,anon;
grant execute on function public.my_payment_hold() to authenticated;
create or replace function public.consume_payment_hold()
returns trigger language plpgsql security definer set search_path='' as $$
declare h public.booking_payment_holds;
begin
 if not coalesce((select (value #>> '{}')::boolean from public.settings where key='payment_holds_enabled'),false) then return NEW; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into h from public.booking_payment_holds where id=NEW.payment_hold_id for update;
 if h.id is null or NEW.booker_id is distinct from h.user_id or h.expires_at<=clock_timestamp() or h.released_at is not null or h.consumed_ref is not null then raise exception 'HOLD_EXPIRED_OR_INVALID'; end if;
 if NEW.date is distinct from h.date or NEW.booking_type is distinct from h.booking_type or NEW.slots is distinct from h.slots or NEW.start_hour is distinct from h.start_hour or NEW.end_hour is distinct from h.end_hour or (NEW.booking_type='openplay' and NEW.pax is distinct from h.pax) then raise exception 'HOLD_SELECTION_CHANGED'; end if;
 update public.booking_payment_holds set consumed_ref=NEW.booking_ref where id=h.id;
 return NEW;
end;
$$;
drop trigger if exists a_consume_payment_hold on public.bookings;
create trigger a_consume_payment_hold before insert on public.bookings for each row execute function public.consume_payment_hold();
revoke all on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) from public,anon;
revoke all on function public.release_payment_hold(uuid) from public,anon;
revoke all on function public.payment_hold_availability(date) from public,anon;
revoke all on function public.consume_payment_hold() from public;
grant execute on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer),public.release_payment_hold(uuid),public.payment_hold_availability(date) to authenticated;
commit;

-- Owner-approved rental extension: last slot 23:00–24:00, all play dates.
-- Open Play remains 18:00–23:00. Existing bookings and prices unchanged.
begin;
insert into public.settings(key,value) values
 ('court_close_hour','24'::jsonb),
 ('promo_close_hour','24'::jsonb)
on conflict(key) do update set value=excluded.value;
commit;

-- Attendance is independent of booking/payment status; never releases a slot.
create table if not exists public.booking_attendance_events (
 id uuid primary key default gen_random_uuid(),
 booking_id uuid not null references public.bookings(id),
 attendance text not null check(attendance in ('not_checked','checked_in','no_show')),
 reason text not null check(length(reason) between 5 and 380),
 marked_by uuid not null,
 marked_at timestamptz not null default clock_timestamp()
);
alter table public.booking_attendance_events enable row level security;
revoke all on public.booking_attendance_events from anon,authenticated;
grant select on public.booking_attendance_events to authenticated;
drop policy if exists "admins read attendance" on public.booking_attendance_events;
create policy "admins read attendance" on public.booking_attendance_events for select to authenticated using (public.is_dnd_admin());
create or replace function public.admin_mark_attendance(p_booking_id uuid,p_attendance text,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare b public.bookings; current_status text;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into b from public.bookings where id=p_booking_id for update;
 if b.id is null or b.status<>'confirmed' then raise exception 'CONFIRMED_BOOKING_REQUIRED'; end if;
 if p_attendance not in ('not_checked','checked_in','no_show') or p_attendance is null or p_reason is null or length(trim(p_reason)) not between 5 and 380 then raise exception 'INVALID_ATTENDANCE'; end if;
 if p_attendance='no_show' and (b.date+b.start_hour*interval '1 hour') > (clock_timestamp() at time zone 'Asia/Manila') then raise exception 'BOOKING_NOT_STARTED'; end if;
 select attendance into current_status from public.booking_attendance_events where booking_id=b.id order by marked_at desc,id desc limit 1;
 if coalesce(current_status,'not_checked')=p_attendance then raise exception 'ATTENDANCE_UNCHANGED'; end if;
 insert into public.booking_attendance_events(booking_id,attendance,reason,marked_by) values(b.id,p_attendance,trim(p_reason),auth.uid());
end; $$;
revoke all on function public.admin_mark_attendance(uuid,text,text) from public,anon;
grant execute on function public.admin_mark_attendance(uuid,text,text) to authenticated;

insert into public.settings(key,value) values ('venue_reschedule_enabled','false'::jsonb) on conflict(key) do nothing;
-- One venue-initiated cycle per booking, with two separately bounded notification jobs.
create table if not exists public.booking_reschedules (
 id uuid primary key default gen_random_uuid(), booking_id uuid not null unique references public.bookings(id),
 customer_id uuid not null, reason text not null check(length(reason) between 5 and 380),
 state text not null default 'invited' check(state in ('invited','proposed','approved','declined')),
 original jsonb not null, proposal jsonb, invited_by uuid not null, invited_at timestamptz not null default clock_timestamp(),
 player_confirmed_at timestamptz, decided_by uuid, decided_at timestamptz, decision_reason text
);
create table if not exists public.reschedule_email_outbox (
 id uuid primary key default gen_random_uuid(), reschedule_id uuid not null references public.booking_reschedules(id),
 event text not null check(event in ('invitation','decision')), payload jsonb not null,
 state text not null default 'pending' check(state in ('pending','sending','sent','failed')),
 created_at timestamptz not null default clock_timestamp(), unique(reschedule_id,event)
);
alter table public.booking_reschedules enable row level security;
alter table public.reschedule_email_outbox enable row level security;
revoke all on public.booking_reschedules,public.reschedule_email_outbox from anon,authenticated;
grant select on public.booking_reschedules,public.reschedule_email_outbox to authenticated;
drop policy if exists "admins read reschedule notifications" on public.reschedule_email_outbox;
create policy "admins read reschedule notifications" on public.reschedule_email_outbox for select to authenticated using(public.is_dnd_admin());
drop policy if exists "admin reschedule history" on public.booking_reschedules;
create policy "admin reschedule history" on public.booking_reschedules for select to authenticated using(public.is_dnd_admin());

create or replace function public.queue_reschedule_email(p_id uuid,p_event text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; message text;
begin
 select * into r from public.booking_reschedules where id=p_id;
 select * into b from public.bookings where id=r.booking_id;
 message:=case when p_event='invitation' then 'The venue needs to coordinate a replacement schedule. Reason: '||r.reason||E'\nSign in with the same Google account you used to book: https://dinksndrinks.vercel.app/reschedule?id='||r.id::text||E'\nYour schedule has NOT changed. A proposal does not reserve a replacement slot. Do not send another payment.'
 else 'Reschedule decision: '||r.state||'. '||coalesce(r.decision_reason,'')||case when r.state='approved' then E'\nYour replacement schedule is now confirmed below.' else E'\nYour original booking has not been moved. Contact our team to coordinate.' end end;
 insert into public.reschedule_email_outbox(reschedule_id,event,payload) values(r.id,p_event,jsonb_build_object(
 'to',b.customer_email,'ref',b.booking_ref,'status',b.status,'type',b.booking_type,'payment',b.payment_method,
 'date',b.date,'start_hour',b.start_hour,'end_hour',b.end_hour,'slots',b.slots,'total',b.total_amount,
 'name',b.customer_name,'email_message',message,'kind',case when p_event='invitation' then 'reschedule_invitation' else 'reschedule_decision' end,
 'reschedule_url','https://dinksndrinks.vercel.app/reschedule?id='||r.id::text)) on conflict(reschedule_id,event) do nothing;
end; $$;
revoke all on function public.queue_reschedule_email(uuid,text) from public,anon,authenticated;

create or replace function public.admin_invite_reschedule(p_booking_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare b public.bookings; rid uuid;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 if not coalesce((select (value #>> '{}')::boolean from public.settings where key='venue_reschedule_enabled'),false) then raise exception 'RESCHEDULE_ROLLOUT_NOT_ENABLED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into b from public.bookings where id=p_booking_id for update;
 if b.id is null or b.status<>'confirmed' or b.booker_id is null or b.customer_email is null then raise exception 'CONFIRMED_GOOGLE_BOOKING_REQUIRED'; end if;
 if p_reason is null or length(trim(p_reason)) not between 5 and 380 then raise exception 'REASON_REQUIRED'; end if;
 select id into rid from public.booking_reschedules where booking_id=b.id;
 if rid is not null then return rid; end if;
 insert into public.booking_reschedules(booking_id,customer_id,reason,original,invited_by)
 values(b.id,b.booker_id,trim(p_reason),jsonb_build_object('date',b.date,'slots',b.slots,'start_hour',b.start_hour,'end_hour',b.end_hour,'pax',b.pax,'total',b.total_amount,'court_amount',b.court_amount,'paddle_amount',b.paddle_amount),auth.uid()) returning id into rid;
 perform public.queue_reschedule_email(rid,'invitation'); return rid;
end; $$;

create or replace function public.my_reschedule(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings;
begin
 select * into r from public.booking_reschedules where id=p_id and customer_id=auth.uid();
 if r.id is null or not coalesce(auth.jwt()->'app_metadata'->>'provider'='google',false) then raise exception 'BOOKING_ACCOUNT_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id;
 return jsonb_build_object('id',r.id,'ref',b.booking_ref,'type',b.booking_type,'pax',b.pax,'state',r.state,'reason',r.reason,'original',r.original,'proposal',r.proposal,'decision_reason',r.decision_reason,'current_status',b.status,'current_date',b.date,'current_slots',b.slots);
end; $$;

create or replace function public.propose_reschedule(p_id uuid,p_date date,p_court integer,p_start integer)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; cfg jsonb; n integer; proposed_slots jsonb; finish numeric; base numeric; paddles numeric;
begin
 perform pg_advisory_xact_lock(20261102,4);
 perform public.my_reschedule(p_id);
 select * into r from public.booking_reschedules where id=p_id for update;
 select * into b from public.bookings where id=r.booking_id for update;
 if r.state<>'invited' or b.status<>'confirmed' then raise exception 'INVITATION_NOT_OPEN'; end if;
 if p_date is null or p_date<(clock_timestamp() at time zone 'Asia/Manila')::date or p_date>(clock_timestamp() at time zone 'Asia/Manila')::date+365 then raise exception 'INVALID_DATE'; end if;
 cfg:=public.booking_config_for_date(p_date);
 if b.booking_type='court' then
  n:=jsonb_array_length(b.slots);
  if n<1 or p_court is null or p_court<1 or p_court>(cfg->>'courts')::int or p_court=2 or (coalesce((cfg->>'promo_active')::boolean,false) and p_court<>1) or p_start is null or p_start<(cfg->>'court_open_hour')::int or p_start+n>(cfg->>'court_close_hour')::int then raise exception 'INVALID_SELECTION'; end if;
  select jsonb_agg(jsonb_build_object('court',p_court,'hour',h)) into proposed_slots from generate_series(p_start,p_start+n-1) h;
  finish:=p_start+n;base:=n*(cfg->>'court_rate')::numeric;
 else
  proposed_slots:='[]'::jsonb;
  p_start:=(cfg->'openplay_sessions'->0->>'start_hour')::int;
  finish:=(cfg->'openplay_sessions'->0->>'end_hour')::numeric;
  base:=b.pax*(cfg->>'openplay_rate')::numeric;
 end if;
 if p_date=(clock_timestamp() at time zone 'Asia/Manila')::date and p_start<=extract(hour from clock_timestamp() at time zone 'Asia/Manila') then raise exception 'INVALID_SELECTION'; end if;
 paddles:=b.paddle_qty*(cfg->>'paddle_rate')::numeric*case when cfg->>'paddle_per'='hour' then case when b.booking_type='court' then n else finish-p_start end else 1 end;
 -- Preserve verified payment and revenue; do not silently reprice or charge the customer.
 if base is distinct from b.court_amount or paddles is distinct from b.paddle_amount then raise exception 'RATE_DIFFERENCE_CONTACT_TEAM'; end if;
 if p_date=b.date and proposed_slots=b.slots and p_start=b.start_hour and finish=b.end_hour then raise exception 'CHOOSE_DIFFERENT_SCHEDULE'; end if;
 if b.booking_type='court' then
  if exists(select 1 from public.booking_slot_claims c cross join lateral jsonb_array_elements(proposed_slots) s where c.date=p_date and c.booking_id<>b.id and c.court=(s->>'court')::int and c.hour=(s->>'hour')::int) then raise exception 'SLOT_UNAVAILABLE'; end if;
  if exists(select 1 from public.booking_payment_holds h cross join lateral jsonb_array_elements(h.slots) hs cross join lateral jsonb_array_elements(proposed_slots) ps where h.date=p_date and h.booking_type='court' and h.expires_at>clock_timestamp() and h.released_at is null and h.consumed_ref is null and hs=ps) then raise exception 'SLOT_TEMPORARILY_HELD'; end if;
 else
  if b.pax+(select coalesce(sum(pax),0) from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled' and id<>b.id)+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and released_at is null and consumed_ref is null)>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
 end if;
 update public.booking_reschedules set proposal=jsonb_build_object('date',p_date,'slots',proposed_slots,'start_hour',p_start,'end_hour',finish),state='proposed',player_confirmed_at=clock_timestamp() where id=p_id;
end; $$;

create or replace function public.admin_decide_reschedule(p_id uuid,p_approve boolean,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; target_date date; target_slots jsonb; target_start integer; target_end numeric; held integer; cfg jsonb;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 if p_reason is null or length(trim(p_reason)) not between 5 and 380 or p_approve is null then raise exception 'REASON_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into r from public.booking_reschedules where id=p_id for update;
 if r.id is null or r.state<>'proposed' or r.player_confirmed_at is null then raise exception 'PLAYER_CONFIRMATION_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id for update;
 if b.status<>'confirmed' or b.booker_id is distinct from r.customer_id or b.pax is distinct from (r.original->>'pax')::int or b.date::text<>r.original->>'date' or b.slots<>r.original->'slots' or b.start_hour<>(r.original->>'start_hour')::int or b.end_hour<>(r.original->>'end_hour')::numeric or b.total_amount<>(r.original->>'total')::numeric then raise exception 'ORIGINAL_BOOKING_CHANGED'; end if;
 if p_approve then
  target_date:=(r.proposal->>'date')::date;target_slots:=r.proposal->'slots';target_start:=(r.proposal->>'start_hour')::int;target_end:=(r.proposal->>'end_hour')::numeric;
  if b.booking_type='court' then
   if exists(select 1 from public.booking_payment_holds h cross join lateral jsonb_array_elements(h.slots) hs cross join lateral jsonb_array_elements(target_slots) ts where h.date=target_date and h.booking_type='court' and h.expires_at>clock_timestamp() and h.released_at is null and h.consumed_ref is null and hs=ts) then raise exception 'SLOT_TEMPORARILY_HELD'; end if;
  else
   cfg:=public.booking_config_for_date(target_date);
   select coalesce(sum(pax),0) into held from public.booking_payment_holds where date=target_date and booking_type='openplay' and start_hour=target_start and expires_at>clock_timestamp() and released_at is null and consumed_ref is null;
   if held+b.pax+(select coalesce(sum(pax),0) from public.bookings where date=target_date and booking_type='openplay' and start_hour=target_start and status<>'cancelled' and id<>b.id)>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  -- Existing booking safety/claims triggers revalidate date, court, prices and conflicts atomically.
  update public.bookings set date=target_date,slots=target_slots,start_hour=target_start,end_hour=target_end where id=b.id;
 end if;
 update public.booking_reschedules set state=case when p_approve then 'approved' else 'declined' end,decided_by=auth.uid(),decided_at=clock_timestamp(),decision_reason=trim(p_reason) where id=p_id;
 perform public.queue_reschedule_email(p_id,'decision');
end; $$;

revoke all on function public.admin_invite_reschedule(uuid,text),public.my_reschedule(uuid),public.propose_reschedule(uuid,date,integer,integer),public.admin_decide_reschedule(uuid,boolean,text) from public,anon;
grant execute on function public.admin_invite_reschedule(uuid,text),public.my_reschedule(uuid),public.propose_reschedule(uuid,date,integer,integer),public.admin_decide_reschedule(uuid,boolean,text) to authenticated;
-- Only the server-side service_role can lease/read/finish notification jobs.
grant all on public.reschedule_email_outbox to service_role;
create or replace function public.claim_reschedule_emails()
returns setof public.reschedule_email_outbox language sql security definer set search_path='' as $$
 update public.reschedule_email_outbox set state='sending' where id in (
 select id from public.reschedule_email_outbox where state='pending' order by created_at for update skip locked limit 5
 ) returning *;
$$;
revoke all on function public.claim_reschedule_emails() from public,anon,authenticated;
grant execute on function public.claim_reschedule_emails() to service_role;

-- One bottle per approved venue-rescheduled booking, not per player.
create table if not exists public.reschedule_water_events (
 id uuid primary key default gen_random_uuid(), reschedule_id uuid not null references public.booking_reschedules(id),
 given boolean not null, reason text not null check(length(reason) between 5 and 380),
 marked_by uuid not null, marked_at timestamptz not null default clock_timestamp()
);
alter table public.reschedule_water_events enable row level security;
revoke all on public.reschedule_water_events from anon,authenticated;
grant select on public.reschedule_water_events to authenticated;
drop policy if exists "admins read water history" on public.reschedule_water_events;
create policy "admins read water history" on public.reschedule_water_events for select to authenticated using(public.is_dnd_admin());
create or replace function public.admin_mark_reschedule_water(p_id uuid,p_given boolean,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; last_given boolean; attendance_status text;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 if p_given is null or p_reason is null or length(trim(p_reason)) not between 5 and 380 then raise exception 'REASON_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into r from public.booking_reschedules where id=p_id for update;
 if r.id is null or r.state<>'approved' then raise exception 'APPROVED_RESCHEDULE_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id for update;
 select given into last_given from public.reschedule_water_events where reschedule_id=p_id order by marked_at desc,id desc limit 1;
 if coalesce(last_given,false)=p_given then raise exception 'WATER_ALREADY_RECORDED'; end if;
 if p_given then
  if b.status<>'confirmed' or b.date<>(clock_timestamp() at time zone 'Asia/Manila')::date then raise exception 'REPLACEMENT_SESSION_TODAY_REQUIRED'; end if;
  select attendance into attendance_status from public.booking_attendance_events where booking_id=b.id order by marked_at desc,id desc limit 1;
  if attendance_status is distinct from 'checked_in' then raise exception 'CHECK_IN_FIRST'; end if;
 end if;
 insert into public.reschedule_water_events(reschedule_id,given,reason,marked_by) values(p_id,p_given,trim(p_reason),auth.uid());
end; $$;
revoke all on function public.admin_mark_reschedule_water(uuid,boolean,text) from public,anon;
grant execute on function public.admin_mark_reschedule_water(uuid,boolean,text) to authenticated;

create or replace function public.queue_reschedule_email(p_id uuid,p_event text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; message text;
begin
 select * into r from public.booking_reschedules where id=p_id;
 select * into b from public.bookings where id=r.booking_id;
 message:=case when p_event='invitation' then 'We sincerely apologize. Due to a venue-side issue or unforeseen circumstance, we are unable to accommodate your original schedule. We understand you set aside time for your game and are sorry for the inconvenience. Reason: '||r.reason||E'\nSign in with the same Google account you used to book: https://dinksndrinks.vercel.app/reschedule?id='||r.id::text||E'\nWe will not move your booking without your confirmation. Please choose a replacement schedule using the link above. No additional rescheduling payment is required. Your schedule has NOT changed. A proposal does not reserve a replacement slot. As a small gesture of apology, one complimentary bottle of water is available per booking when you attend your approved replacement session. Show your booking reference to our staff. Do not send another payment.'
 else 'Reschedule decision: '||r.state||'. '||coalesce(r.decision_reason,'')||case when r.state='approved' then E'\nYour replacement schedule is now confirmed below. We apologize again for the inconvenience. One complimentary bottle of water is available for this booking at your approved replacement session. Please show your booking reference to our staff. No additional rescheduling payment is required.' else E'\nYour original booking has not been moved. Contact our team to coordinate.' end end;
 insert into public.reschedule_email_outbox(reschedule_id,event,payload) values(r.id,p_event,jsonb_build_object(
 'to',b.customer_email,'ref',b.booking_ref,'status',b.status,'type',b.booking_type,'payment',b.payment_method,
 'date',b.date,'start_hour',b.start_hour,'end_hour',b.end_hour,'slots',b.slots,'total',b.total_amount,
 'name',b.customer_name,'email_message',message,'kind',case when p_event='invitation' then 'reschedule_invitation' else 'reschedule_decision' end,
 'reschedule_url','https://dinksndrinks.vercel.app/reschedule?id='||r.id::text)) on conflict(reschedule_id,event) do nothing;
end; $$;
revoke all on function public.queue_reschedule_email(uuid,text) from public,anon,authenticated;


create or replace function public.my_reschedule(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings;
begin
 select * into r from public.booking_reschedules where id=p_id and customer_id=auth.uid();
 if r.id is null or not coalesce(auth.jwt()->'app_metadata'->>'provider'='google',false) then raise exception 'BOOKING_ACCOUNT_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id;
 return jsonb_build_object('id',r.id,'ref',b.booking_ref,'type',b.booking_type,'pax',b.pax,'state',r.state,'reason',r.reason,'original',r.original,'proposal',r.proposal,'decision_reason',r.decision_reason,'current_status',b.status,'current_date',b.date,'current_slots',b.slots,'water_offer',r.state='approved','water_given',coalesce((select given from public.reschedule_water_events where reschedule_id=r.id order by marked_at desc,id desc limit 1),false));
end; $$;

-- Recurring Thursday 6:00–8:00 PM block (court rentals 18:00–20:00 closed; Thursday Open Play 20:00–23:00).
-- Existing bookings, payment amounts, receipt proofs and outbox records remain unchanged.
begin;

do $$
begin
  if exists (
    select 1 from public.bookings b
    where b.status <> 'cancelled'
      and b.date >= (clock_timestamp() at time zone 'Asia/Manila')::date
      and extract(dow from b.date) = 4
      and (
        (b.booking_type = 'court' and exists (
          select 1 from jsonb_array_elements(b.slots) s
          where (s->>'hour')::int in (18, 19)
        ))
        or (b.booking_type = 'openplay' and b.start_hour < 20)
      )
  ) then
    raise exception 'EXISTING_THURSDAY_EVENING_BOOKINGS: review uncancelled Thursday 6-8 PM bookings before applying block';
  end if;
end $$;

insert into public.settings(key, value)
values ('thursday_blocked_hours', '[18, 19]'::jsonb)
on conflict(key) do update set value = excluded.value;

create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path = '' as $$
  with config as (select jsonb_object_agg(key, value) as c from public.settings),
  promo as (
    select case when coalesce((c->>'promo_enabled')::boolean, false)
      and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
    then c || jsonb_build_object(
      'courts', coalesce(c->'promo_courts', '2'::jsonb), 'promo_active', true,
      'court_rate', c->'promo_court_rate', 'openplay_rate', c->'promo_openplay_rate',
      'court_open_hour', c->'promo_open_hour', 'court_close_hour', c->'promo_close_hour')
    else c end as c from config
  ),
  dated as (
    select case when p_date >= (c->>'courts_ready_from')::date
    then c || jsonb_build_object('courts', c->'courts_ready_count', 'rental_courts_1_3', true)
    else c end as c from promo
  ),
  thursday_calc as (
    select c,
      case when extract(dow from p_date) = 4
        then coalesce(c->'thursday_blocked_hours', '[18, 19]'::jsonb)
        else '[]'::jsonb end as blocked
    from dated
  )
  select case when jsonb_array_length(blocked) > 0 then
    c || jsonb_build_object(
      'thursday_active', true,
      'blocked_hours', blocked,
      'open_hour', coalesce((
        select min(h) from generate_series((c->>'open_hour')::int, 24) h
        where not exists (select 1 from jsonb_array_elements_text(blocked) bh where bh::int = h)
      ), 24),
      'openplay_sessions', coalesce((
        select jsonb_agg(s || jsonb_build_object('start_hour', adj.next_start))
        from jsonb_array_elements(coalesce(c->'openplay_sessions', '[]'::jsonb)) s
        cross join lateral (
          select min(h) as next_start
          from generate_series((s->>'start_hour')::int, 24) h
          where not exists (select 1 from jsonb_array_elements_text(blocked) bh where bh::int = h)
        ) adj
        where adj.next_start is not null and (s->>'end_hour')::numeric > adj.next_start
      ), '[]'::jsonb)
    )
  else
    c || jsonb_build_object('thursday_active', false, 'blocked_hours', '[]'::jsonb)
  end
  from thursday_calc;
$$;
revoke all on function public.booking_config_for_date(date) from public;

create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units numeric;
  base numeric;
  paddles numeric;
  expected numeric;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  -- Serialize capacity decisions, cancellations and admin edits in one order.
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  -- Cancelling must always be possible, even after prices/hours change.
  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  -- Confirming an existing reservation does not reprice historical bookings.
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;
  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1) then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or exists (select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours', '[]'::jsonb)) bh where bh::int = hour)
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court<>1)
           or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court=2)
           or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::numeric = NEW.end_hour
       ) or (NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;
  paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
    * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
  expected := base + paddles;
  -- Reject changed/tampered totals instead of silently charging a different price.
  if base is null or paddles is null or base < 0 or paddles < 0 or expected <= 0
     or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.total_amount <> expected then
    raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  -- Claims are inserted by the AFTER trigger, after the parent row exists.
  return NEW;
end;
$$;
revoke all on function public.enforce_booking_safety() from public;

create or replace function public.reserve_payment_hold(p_date date, p_type text, p_slots jsonb, p_start integer, p_end numeric, p_pax integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; uid uuid := auth.uid(); item jsonb; c integer; h integer; used integer; hid uuid; deadline timestamptz;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  if uid is null or coalesce(auth.jwt()->'app_metadata'->>'provider','')<>'google' or not exists(select 1 from auth.users where id=uid and email_confirmed_at is not null) then raise exception 'SIGN_IN_REQUIRED'; end if;
  perform pg_advisory_xact_lock(20261102,4);
  if p_date is null or p_date<local_now::date or p_date>local_now::date+365 or p_type is null or p_type not in ('court','openplay') then raise exception 'BOOKING_INVALID'; end if;
  cfg:=public.booking_config_for_date(p_date);
  -- Repeated requests reuse the same hold, never extend its payment deadline.
  select id,expires_at into hid,deadline from public.booking_payment_holds
  where user_id=uid and date=p_date and booking_type=p_type and slots=p_slots
  and start_hour=p_start and end_hour=p_end and pax=coalesce(p_pax,0)
  and released_at is null and consumed_ref is null and expires_at>clock_timestamp() limit 1;
  if hid is not null then return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp()); end if;
  if exists(select 1 from public.booking_payment_holds where user_id=uid and released_at is null and consumed_ref is null and expires_at>clock_timestamp()) then raise exception 'ACTIVE_HOLD_EXISTS: finish or release your current hold first'; end if;
  if p_type='court' then
    if p_slots is null or jsonb_typeof(p_slots)<>'array' or jsonb_array_length(p_slots) not between 1 and 100 then raise exception 'BOOKING_INVALID'; end if;
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(p_slots) s)<>jsonb_array_length(p_slots) then raise exception 'BOOKING_INVALID'; end if;
    for item in select * from jsonb_array_elements(p_slots) loop
      if coalesce(item->>'court','')!~'^[0-9]+$' or coalesce(item->>'hour','')!~'^[0-9]+$' then raise exception 'BOOKING_INVALID'; end if;
      c:=(item->>'court')::integer;h:=(item->>'hour')::integer;
      if c<1 or c>(cfg->>'courts')::int or h<(cfg->>'court_open_hour')::numeric or h+1>(cfg->>'court_close_hour')::numeric
        or exists(select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours','[]'::jsonb)) bh where bh::int=h)
        or (p_date=local_now::date and h<=extract(hour from local_now))
        or (coalesce((cfg->>'promo_active')::boolean,false) and c<>1)
        or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c=2)
        or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c in(2,3) and h>=(cfg->>'open_hour')::int)
        then raise exception 'BOOKING_INVALID'; end if;
      if exists(select 1 from public.booking_slot_claims where date=p_date and court=c and hour=h) then raise exception 'SLOT_UNAVAILABLE'; end if;
      if exists(select 1 from public.booking_payment_holds ph cross join lateral jsonb_array_elements(ph.slots) s
        where ph.date=p_date and ph.booking_type='court' and ph.released_at is null and ph.consumed_ref is null and ph.expires_at>clock_timestamp()
        and (s->>'court')::int=c and (s->>'hour')::int=h) then raise exception 'TEMPORARILY_HELD'; end if;
    end loop;
    if p_start is distinct from (select min((s->>'hour')::int) from jsonb_array_elements(p_slots) s) or p_end is distinct from (select max((s->>'hour')::int)+1 from jsonb_array_elements(p_slots) s) then raise exception 'BOOKING_INVALID'; end if;
  else
    if p_slots is distinct from '[]'::jsonb or p_pax is null or p_pax<1 or p_pax>(cfg->>'openplay_capacity')::int
      or not exists(select 1 from jsonb_array_elements(cfg->'openplay_sessions') s where (s->>'start_hour')::int=p_start and (s->>'end_hour')::numeric=p_end)
      or (p_date=local_now::date and p_start<=extract(hour from local_now)) then raise exception 'BOOKING_INVALID'; end if;
    select coalesce(sum(pax),0) into used from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled';
    used:=used+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and consumed_ref is null and released_at is null);
    if used+p_pax>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  deadline:=clock_timestamp()+interval '3 minutes';
  insert into public.booking_payment_holds(user_id,date,booking_type,slots,start_hour,end_hour,pax,expires_at)
  values(uid,p_date,p_type,p_slots,p_start,p_end,coalesce(p_pax,0),deadline) returning id into hid;
  return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp());
end;
$$;
revoke all on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) from public,anon;
grant execute on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) to authenticated;

create or replace function public.propose_reschedule(p_id uuid, p_date date, p_court integer, p_start integer)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.booking_reschedules; b public.bookings; cfg jsonb; n integer; proposed_slots jsonb; finish numeric; base numeric; paddles numeric;
begin
  perform pg_advisory_xact_lock(20261102,4);
  perform public.my_reschedule(p_id);
  select * into r from public.booking_reschedules where id=p_id for update;
  select * into b from public.bookings where id=r.booking_id for update;
  if r.state<>'invited' or b.status<>'confirmed' then raise exception 'INVITATION_NOT_OPEN'; end if;
  if p_date is null or p_date<(clock_timestamp() at time zone 'Asia/Manila')::date or p_date>(clock_timestamp() at time zone 'Asia/Manila')::date+365 then raise exception 'INVALID_DATE'; end if;
  cfg:=public.booking_config_for_date(p_date);
  if b.booking_type='court' then
    n:=jsonb_array_length(b.slots);
    if n<1 or p_court is null or p_court<1 or p_court>(cfg->>'courts')::int or p_court=2
      or (coalesce((cfg->>'promo_active')::boolean,false) and p_court<>1)
      or p_start is null or p_start<(cfg->>'court_open_hour')::int or p_start+n>(cfg->>'court_close_hour')::int
      or exists(select 1 from generate_series(p_start,p_start+n-1) h join jsonb_array_elements_text(coalesce(cfg->'blocked_hours','[]'::jsonb)) bh on bh::int=h)
    then raise exception 'INVALID_SELECTION'; end if;
    select jsonb_agg(jsonb_build_object('court',p_court,'hour',h)) into proposed_slots from generate_series(p_start,p_start+n-1) h;
    finish:=p_start+n;base:=n*(cfg->>'court_rate')::numeric;
  else
    if jsonb_array_length(coalesce(cfg->'openplay_sessions','[]'::jsonb))<1 then raise exception 'INVALID_SELECTION'; end if;
    proposed_slots:='[]'::jsonb;
    p_start:=(cfg->'openplay_sessions'->0->>'start_hour')::int;
    finish:=(cfg->'openplay_sessions'->0->>'end_hour')::numeric;
    base:=b.pax*(cfg->>'openplay_rate')::numeric;
  end if;
  if p_date=(clock_timestamp() at time zone 'Asia/Manila')::date and p_start<=extract(hour from clock_timestamp() at time zone 'Asia/Manila') then raise exception 'INVALID_SELECTION'; end if;
  paddles:=b.paddle_qty*(cfg->>'paddle_rate')::numeric*case when cfg->>'paddle_per'='hour' then case when b.booking_type='court' then n else finish-p_start end else 1 end;
  -- Preserve verified payment and revenue; do not silently reprice or charge the customer.
  if base is distinct from b.court_amount or paddles is distinct from b.paddle_amount then raise exception 'RATE_DIFFERENCE_CONTACT_TEAM'; end if;
  if p_date=b.date and proposed_slots=b.slots and p_start=b.start_hour and finish=b.end_hour then raise exception 'CHOOSE_DIFFERENT_SCHEDULE'; end if;
  if b.booking_type='court' then
    if exists(select 1 from public.booking_slot_claims c cross join lateral jsonb_array_elements(proposed_slots) s where c.date=p_date and c.booking_id<>b.id and c.court=(s->>'court')::int and c.hour=(s->>'hour')::int) then raise exception 'SLOT_UNAVAILABLE'; end if;
    if exists(select 1 from public.booking_payment_holds h cross join lateral jsonb_array_elements(h.slots) hs cross join lateral jsonb_array_elements(proposed_slots) ps where h.date=p_date and h.booking_type='court' and h.expires_at>clock_timestamp() and h.released_at is null and h.consumed_ref is null and hs=ps) then raise exception 'SLOT_TEMPORARILY_HELD'; end if;
  else
    if b.pax+(select coalesce(sum(pax),0) from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled' and id<>b.id)+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and released_at is null and consumed_ref is null)>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  update public.booking_reschedules set proposal=jsonb_build_object('date',p_date,'slots',proposed_slots,'start_hour',p_start,'end_hour',finish),state='proposed',player_confirmed_at=clock_timestamp() where id=p_id;
end;
$$;
revoke all on function public.propose_reschedule(uuid,date,integer,integer) from public,anon;
grant execute on function public.propose_reschedule(uuid,date,integer,integer) to authenticated;

commit;

-- Reopen Thursday 6:00–8:00 PM across court rentals and Open Play (18:00–23:00).
-- Existing bookings, payment amounts, receipt proofs and outbox records remain unchanged.
begin;

insert into public.settings(key, value)
values ('thursday_blocked_hours', '[]'::jsonb)
on conflict(key) do update set value = excluded.value;

create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path = '' as $$
  with config as (select jsonb_object_agg(key, value) as c from public.settings),
  promo as (
    select case when coalesce((c->>'promo_enabled')::boolean, false)
      and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
    then c || jsonb_build_object(
      'courts', coalesce(c->'promo_courts', '2'::jsonb), 'promo_active', true,
      'court_rate', c->'promo_court_rate', 'openplay_rate', c->'promo_openplay_rate',
      'court_open_hour', c->'promo_open_hour', 'court_close_hour', c->'promo_close_hour')
    else c end as c from config
  ),
  dated as (
    select case when p_date >= (c->>'courts_ready_from')::date
    then c || jsonb_build_object('courts', c->'courts_ready_count', 'rental_courts_1_3', true)
    else c end as c from promo
  ),
  thursday_calc as (
    select c,
      case when extract(dow from p_date) = 4
        then coalesce(c->'thursday_blocked_hours', '[]'::jsonb)
        else '[]'::jsonb end as blocked
    from dated
  )
  select case when jsonb_array_length(blocked) > 0 then
    c || jsonb_build_object(
      'thursday_active', true,
      'blocked_hours', blocked,
      'open_hour', coalesce((
        select min(h) from generate_series((c->>'open_hour')::int, 24) h
        where not exists (select 1 from jsonb_array_elements_text(blocked) bh where bh::int = h)
      ), 24),
      'openplay_sessions', coalesce((
        select jsonb_agg(s || jsonb_build_object('start_hour', adj.next_start))
        from jsonb_array_elements(coalesce(c->'openplay_sessions', '[]'::jsonb)) s
        cross join lateral (
          select min(h) as next_start
          from generate_series((s->>'start_hour')::int, 24) h
          where not exists (select 1 from jsonb_array_elements_text(blocked) bh where bh::int = h)
        ) adj
        where adj.next_start is not null and (s->>'end_hour')::numeric > adj.next_start
      ), '[]'::jsonb)
    )
  else
    c || jsonb_build_object('thursday_active', false, 'blocked_hours', '[]'::jsonb)
  end
  from thursday_calc;
$$;
revoke all on function public.booking_config_for_date(date) from public;

commit;

-- Regular rates & equipment pricing effective December 08, 2026:
-- Court rental: ₱200/court/hour (5:00 AM–12:00 AM midnight)
-- Open Play: ₱150/player/session (6:00 PM–11:00 PM)
-- Paddle rental: ₱80 each (with free practice ball)
-- Tournament ball for sale: ₱120 each at the counter
-- Existing bookings, payment amounts, receipt proofs and outbox records remain unchanged.
begin;

insert into public.settings(key, value) values
  ('court_rate', '200'::jsonb),
  ('openplay_rate', '150'::jsonb),
  ('paddle_rate', '80'::jsonb),
  ('ball_rate', '120'::jsonb),
  ('court_open_hour', '5'::jsonb),
  ('court_close_hour', '24'::jsonb),
  ('settings_rev', '3'::jsonb)
on conflict(key) do update set value = excluded.value;

commit;

-- 1) 5:00–8:00 AM "With Breakfast (+₱150/order)" add-on
-- 2) Admin Booking Override / Schedule & Court Blocks (public.booking_blocks)
-- 3) Admin Direct Schedule Edit for Confirmed Bookings (public.booking_schedule_edits + admin_edit_booking_schedule)
begin;

insert into public.settings(key, value) values
  ('breakfast_rate', '150'::jsonb)
on conflict(key) do update set value = excluded.value;

alter table public.bookings
  add column if not exists with_breakfast boolean default false,
  add column if not exists breakfast_qty integer default 0,
  add column if not exists breakfast_amount numeric default 0;

alter table public.bookings
  alter column with_breakfast drop not null,
  alter column breakfast_qty drop not null,
  alter column breakfast_amount drop not null;

alter table public.bookings drop constraint if exists bookings_breakfast_check;
alter table public.bookings add constraint bookings_breakfast_check check (
  coalesce(breakfast_qty, 0) between 0 and 50
  and coalesce(breakfast_amount, 0) >= 0
  and ((not coalesce(with_breakfast, false) and coalesce(breakfast_qty, 0) = 0 and coalesce(breakfast_amount, 0) = 0) or (coalesce(with_breakfast, false) and coalesce(breakfast_qty, 0) >= 1))
);

-- Recreate public_availability view cleanly (keeps minimal public columns)
create or replace view public.public_availability with (security_invoker = false) as
  select booking_type, date, court_number, start_hour, end_hour, slots, pax, status
  from public.bookings;
grant select on public.public_availability to anon, authenticated;

-- Admin Schedule & Court Blocks (Booking Override)
create table if not exists public.booking_blocks (
  id uuid primary key default gen_random_uuid(),
  date date not null,
  start_hour integer not null check (start_hour between 0 and 23),
  end_hour integer not null check (end_hour between 1 and 24 and end_hour > start_hour),
  scope text not null check (scope in ('all', 'court_1', 'court_2', 'court_3', 'openplay')),
  reason text not null check (char_length(btrim(reason)) between 2 and 200),
  public_label text not null default 'Closed / Reserved' check (char_length(btrim(public_label)) between 2 and 40),
  active boolean not null default true,
  created_by uuid,
  created_email text,
  created_at timestamptz not null default clock_timestamp(),
  removed_by uuid,
  removed_at timestamptz
);
create index if not exists booking_blocks_date_active_idx on public.booking_blocks(date, active);
alter table public.booking_blocks enable row level security;
drop policy if exists "admins can read booking blocks" on public.booking_blocks;
create policy "admins can read booking blocks" on public.booking_blocks
  for select to authenticated using (public.is_dnd_admin());
grant select on public.booking_blocks to authenticated;

create or replace function public.is_slot_blocked_by_override(p_date date, p_type text, p_court integer, p_hour integer)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.booking_blocks b
    where b.date = p_date
      and b.active = true
      and p_hour >= b.start_hour
      and p_hour < b.end_hour
      and (
        (p_type = 'court' and (b.scope = 'all' or b.scope = ('court_' || p_court::text)))
        or (p_type = 'openplay' and b.scope in ('all', 'court_2', 'openplay'))
      )
  );
$$;
revoke all on function public.is_slot_blocked_by_override(date, text, integer, integer) from public;

create or replace function public.active_booking_blocks(p_date date)
returns table(scope text, start_hour integer, end_hour integer, label text)
language sql stable security definer set search_path = '' as $$
  select b.scope, b.start_hour, b.end_hour, b.public_label as label
  from public.booking_blocks b
  where b.date = p_date
    and b.active = true
    and p_date between ((clock_timestamp() at time zone 'Asia/Manila')::date - 30)
      and ((clock_timestamp() at time zone 'Asia/Manila')::date + 365)
  order by b.start_hour, b.scope;
$$;
revoke all on function public.active_booking_blocks(date) from public;
grant execute on function public.active_booking_blocks(date) to anon, authenticated;

create or replace function public.admin_create_booking_block(
  p_start_date date,
  p_end_date date,
  p_start_hour integer,
  p_end_hour integer,
  p_scope text,
  p_reason text,
  p_public_label text default 'Closed / Reserved'
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  d date;
  v_email text;
  v_label text := coalesce(nullif(btrim(p_public_label), ''), 'Closed / Reserved');
  v_created int := 0;
  v_overlaps jsonb;
  local_today date := (clock_timestamp() at time zone 'Asia/Manila')::date;
begin
  if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
  if p_start_date is null or p_end_date is null or p_end_date < p_start_date
     or p_start_date < local_today - 1 or p_end_date > local_today + 365
     or (p_end_date - p_start_date) > 60 then
    raise exception 'INVALID_DATE_RANGE';
  end if;
  if p_start_hour is null or p_end_hour is null or p_start_hour < 0 or p_start_hour > 23
     or p_end_hour <= p_start_hour or p_end_hour > 24 then
    raise exception 'INVALID_HOURS';
  end if;
  if p_scope is null or p_scope not in ('all', 'court_1', 'court_2', 'court_3', 'openplay') then
    raise exception 'INVALID_SCOPE';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 2 and 200
     or char_length(v_label) not between 2 and 40 or v_label ~ '[[:cntrl:]]' then
    raise exception 'REASON_REQUIRED';
  end if;

  perform pg_advisory_xact_lock(20261102, 4);
  select email into v_email from auth.users where id = auth.uid();

  for d in select gs::date from generate_series(p_start_date, p_end_date, interval '1 day') gs loop
    insert into public.booking_blocks(date, start_hour, end_hour, scope, reason, public_label, active, created_by, created_email)
    values (d, p_start_hour, p_end_hour, p_scope, btrim(p_reason), v_label, true, auth.uid(), v_email);
    v_created := v_created + 1;

    -- Expire/release any active unconsumed payment holds that overlap this new block.
    update public.booking_payment_holds ph
    set released_at = clock_timestamp()
    where ph.date = d
      and ph.released_at is null
      and ph.consumed_ref is null
      and ph.expires_at > clock_timestamp()
      and (
        (ph.booking_type = 'court' and exists (
          select 1 from jsonb_array_elements(ph.slots) s
          where (s->>'hour')::int >= p_start_hour and (s->>'hour')::int < p_end_hour
            and (p_scope = 'all' or p_scope = ('court_' || (s->>'court')))
        ))
        or (ph.booking_type = 'openplay' and p_scope in ('all', 'court_2', 'openplay')
            and ph.start_hour < p_end_hour and ph.end_hour > p_start_hour)
      );
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object(
    'booking_ref', b.booking_ref,
    'customer_name', b.customer_name,
    'date', b.date,
    'booking_type', b.booking_type,
    'start_hour', b.start_hour,
    'end_hour', b.end_hour,
    'status', b.status
  )), '[]'::jsonb)
  into v_overlaps
  from public.bookings b
  where b.date between p_start_date and p_end_date
    and b.status in ('pending', 'confirmed')
    and (
      (b.booking_type = 'court' and exists (
        select 1 from jsonb_array_elements(b.slots) s
        where (s->>'hour')::int >= p_start_hour and (s->>'hour')::int < p_end_hour
          and (p_scope = 'all' or p_scope = ('court_' || (s->>'court')))
      ))
      or (b.booking_type = 'openplay' and p_scope in ('all', 'court_2', 'openplay')
          and b.start_hour < p_end_hour and b.end_hour > p_start_hour)
    );

  return jsonb_build_object('created_count', v_created, 'overlapping_bookings', v_overlaps);
end;
$$;
revoke all on function public.admin_create_booking_block(date, date, integer, integer, text, text, text) from public, anon;
grant execute on function public.admin_create_booking_block(date, date, integer, integer, text, text, text) to authenticated;

create or replace function public.admin_remove_booking_block(p_block_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
  update public.booking_blocks
  set active = false, removed_by = auth.uid(), removed_at = clock_timestamp()
  where id = p_block_id and active = true;
end;
$$;
revoke all on function public.admin_remove_booking_block(uuid) from public, anon;
grant execute on function public.admin_remove_booking_block(uuid) to authenticated;

-- Update booking_config_for_date to include override_blocks and adjust Open Play sessions when blocked
create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path = '' as $$
  with config as (select jsonb_object_agg(key, value) as c from public.settings),
  promo as (
    select case when coalesce((c->>'promo_enabled')::boolean, false)
      and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
    then c || jsonb_build_object(
      'courts', coalesce(c->'promo_courts', '2'::jsonb), 'promo_active', true,
      'court_rate', c->'promo_court_rate', 'openplay_rate', c->'promo_openplay_rate',
      'court_open_hour', c->'promo_open_hour', 'court_close_hour', c->'promo_close_hour')
    else c end as c from config
  ),
  dated as (
    select case when p_date >= (c->>'courts_ready_from')::date
    then c || jsonb_build_object('courts', c->'courts_ready_count', 'rental_courts_1_3', true)
    else c end as c from promo
  ),
  thursday_calc as (
    select c,
      case when extract(dow from p_date) = 4
        then coalesce(c->'thursday_blocked_hours', '[]'::jsonb)
        else '[]'::jsonb end as blocked,
      coalesce((
        select jsonb_agg(jsonb_build_object('scope', b.scope, 'start_hour', b.start_hour, 'end_hour', b.end_hour, 'label', b.public_label) order by b.start_hour)
        from public.booking_blocks b
        where b.date = p_date and b.active = true
      ), '[]'::jsonb) as override_blocks
    from dated
  ),
  openplay_calc as (
    select c, blocked, override_blocks,
      coalesce((
        select jsonb_agg(s || jsonb_build_object('start_hour', span.min_h, 'end_hour', span.max_h + 1))
        from jsonb_array_elements(coalesce(c->'openplay_sessions', '[]'::jsonb)) s
        cross join lateral (
          select min(h) as min_h, max(h) as max_h, count(*)::int as cnt
          from generate_series((s->>'start_hour')::int, ceil((s->>'end_hour')::numeric)::int - 1) h
          where not exists (select 1 from jsonb_array_elements_text(blocked) bh where bh::int = h)
            and not public.is_slot_blocked_by_override(p_date, 'openplay', 2, h)
        ) span
        where span.cnt > 0 and (span.max_h - span.min_h + 1) = span.cnt
      ), '[]'::jsonb) as adj_sessions
    from thursday_calc
  )
  select c || jsonb_build_object(
    'thursday_active', jsonb_array_length(blocked) > 0,
    'blocked_hours', blocked,
    'override_blocks', override_blocks,
    'open_hour', coalesce((select (adj_sessions->0->>'start_hour')::int where jsonb_array_length(adj_sessions) > 0), (c->>'open_hour')::int),
    'openplay_sessions', adj_sessions
  )
  from openplay_calc;
$$;
revoke all on function public.booking_config_for_date(date) from public;

-- Surface active court blocks on Public Court View (/courts)
create or replace function public.court_board(p_date date)
returns table(court integer, hour integer, label text, booking_status text)
language sql stable security definer set search_path = '' as $$
  with booked as (
    select distinct (s.value->>'court')::integer as court, (s.value->>'hour')::integer as hour,
      case when b.status = 'confirmed' then coalesce(nullif(btrim(b.public_nickname), ''), 'Reserved')
        else 'Awaiting confirmation' end as label,
      b.status::text as booking_status
    from public.bookings b
    cross join lateral jsonb_array_elements(b.slots) s
    where b.date = p_date and b.booking_type = 'court' and b.status in ('pending','confirmed')
      and p_date between (now() at time zone 'Asia/Manila')::date - 30
        and (now() at time zone 'Asia/Manila')::date + 365
    union
    select b.court_number::integer, h::integer,
      case when b.status = 'confirmed' then coalesce(nullif(btrim(b.public_nickname), ''), 'Reserved')
        else 'Awaiting confirmation' end, b.status::text
    from public.bookings b cross join lateral generate_series(b.start_hour, b.end_hour::integer - 1) h
    where b.date = p_date and b.booking_type = 'court' and b.status in ('pending','confirmed')
      and jsonb_array_length(b.slots) = 0
      and p_date between (now() at time zone 'Asia/Manila')::date - 30
        and (now() at time zone 'Asia/Manila')::date + 365
  ),
  blocked_slots as (
    select distinct on (c, h)
      c as court, h as hour, blk.public_label as label, 'blocked'::text as booking_status
    from public.booking_blocks blk
    cross join generate_series(1, 3) c
    cross join lateral generate_series(blk.start_hour, blk.end_hour - 1) h
    where blk.date = p_date and blk.active = true
      and (blk.scope = 'all' or blk.scope = ('court_' || c::text))
      and p_date between (now() at time zone 'Asia/Manila')::date - 30
        and (now() at time zone 'Asia/Manila')::date + 365
      and not exists (select 1 from booked bk where bk.court = c and bk.hour = h)
    order by c, h, blk.created_at desc
  )
  select * from booked
  union all
  select * from blocked_slots;
$$;
revoke all on function public.court_board(date) from public;
grant execute on function public.court_board(date) to anon, authenticated;

-- Update enforce_booking_safety for breakfast add-on, override blocks, and admin schedule edits
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units numeric;
  base numeric;
  paddles numeric;
  breakfast numeric;
  expected numeric;
  has_morning boolean := false;
  is_admin_edit boolean := coalesce(current_setting('dnd.admin_schedule_edit', true), '') = 'true';
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;

  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  NEW.breakfast_qty := coalesce(NEW.breakfast_qty, 0);
  NEW.breakfast_amount := coalesce(NEW.breakfast_amount, 0);
  NEW.with_breakfast := NEW.breakfast_qty > 0;

  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1)
     or NEW.breakfast_qty not between 0 and 50 then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if hour in (5, 6, 7) then has_morning := true; end if;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or exists (select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours', '[]'::jsonb)) bh where bh::int = hour)
         or public.is_slot_blocked_by_override(NEW.date, 'court', court, hour)
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court<>1)
           or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court=2)
           or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (not is_admin_edit and NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    if NEW.breakfast_qty > 0 and not has_morning and not is_admin_edit then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.breakfast_qty > 0 and not is_admin_edit then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::numeric = NEW.end_hour
       )
       or exists (
         select 1 from generate_series(NEW.start_hour, ceil(NEW.end_hour)::int - 1) gs_h
         where public.is_slot_blocked_by_override(NEW.date, 'openplay', 2, gs_h)
       )
       or (not is_admin_edit and NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;

  if not is_admin_edit then
    paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
      * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
    breakfast := NEW.breakfast_qty * coalesce((cfg->>'breakfast_rate')::numeric, 150);
    expected := base + paddles + breakfast;
    if base is null or paddles is null or breakfast is null or base < 0 or paddles < 0 or breakfast < 0 or expected <= 0
       or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.breakfast_amount <> breakfast or NEW.total_amount <> expected then
      raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
    end if;
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  return NEW;
end;
$$;
revoke all on function public.enforce_booking_safety() from public;

-- Update reserve_payment_hold to respect admin override blocks
create or replace function public.reserve_payment_hold(p_date date, p_type text, p_slots jsonb, p_start integer, p_end numeric, p_pax integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; uid uuid := auth.uid(); item jsonb; c integer; h integer; used integer; hid uuid; deadline timestamptz;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  if uid is null or coalesce(auth.jwt()->'app_metadata'->>'provider','')<>'google' or not exists(select 1 from auth.users where id=uid and email_confirmed_at is not null) then raise exception 'SIGN_IN_REQUIRED'; end if;
  perform pg_advisory_xact_lock(20261102,4);
  if p_date is null or p_date<local_now::date or p_date>local_now::date+365 or p_type is null or p_type not in ('court','openplay') then raise exception 'BOOKING_INVALID'; end if;
  cfg:=public.booking_config_for_date(p_date);
  select id,expires_at into hid,deadline from public.booking_payment_holds
  where user_id=uid and date=p_date and booking_type=p_type and slots=p_slots
  and start_hour=p_start and end_hour=p_end and pax=coalesce(p_pax,0)
  and released_at is null and consumed_ref is null and expires_at>clock_timestamp() limit 1;
  if hid is not null then return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp()); end if;
  if exists(select 1 from public.booking_payment_holds where user_id=uid and released_at is null and consumed_ref is null and expires_at>clock_timestamp()) then raise exception 'ACTIVE_HOLD_EXISTS: finish or release your current hold first'; end if;
  if p_type='court' then
    if p_slots is null or jsonb_typeof(p_slots)<>'array' or jsonb_array_length(p_slots) not between 1 and 100 then raise exception 'BOOKING_INVALID'; end if;
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(p_slots) s)<>jsonb_array_length(p_slots) then raise exception 'BOOKING_INVALID'; end if;
    for item in select * from jsonb_array_elements(p_slots) loop
      if coalesce(item->>'court','')!~'^[0-9]+$' or coalesce(item->>'hour','')!~'^[0-9]+$' then raise exception 'BOOKING_INVALID'; end if;
      c:=(item->>'court')::integer;h:=(item->>'hour')::integer;
      if c<1 or c>(cfg->>'courts')::int or h<(cfg->>'court_open_hour')::numeric or h+1>(cfg->>'court_close_hour')::numeric
        or exists(select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours','[]'::jsonb)) bh where bh::int=h)
        or public.is_slot_blocked_by_override(p_date,'court',c,h)
        or (p_date=local_now::date and h<=extract(hour from local_now))
        or (coalesce((cfg->>'promo_active')::boolean,false) and c<>1)
        or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c=2)
        or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c in(2,3) and h>=(cfg->>'open_hour')::int)
        then raise exception 'BOOKING_INVALID'; end if;
      if exists(select 1 from public.booking_slot_claims where date=p_date and court=c and hour=h) then raise exception 'SLOT_UNAVAILABLE'; end if;
      if exists(select 1 from public.booking_payment_holds ph cross join lateral jsonb_array_elements(ph.slots) s
        where ph.date=p_date and ph.booking_type='court' and ph.released_at is null and ph.consumed_ref is null and ph.expires_at>clock_timestamp()
        and (s->>'court')::int=c and (s->>'hour')::int=h) then raise exception 'TEMPORARILY_HELD'; end if;
    end loop;
    if p_start is distinct from (select min((s->>'hour')::int) from jsonb_array_elements(p_slots) s) or p_end is distinct from (select max((s->>'hour')::int)+1 from jsonb_array_elements(p_slots) s) then raise exception 'BOOKING_INVALID'; end if;
  else
    if p_slots is distinct from '[]'::jsonb or p_pax is null or p_pax<1 or p_pax>(cfg->>'openplay_capacity')::int
      or not exists(select 1 from jsonb_array_elements(cfg->'openplay_sessions') s where (s->>'start_hour')::int=p_start and (s->>'end_hour')::numeric=p_end)
      or exists(select 1 from generate_series(p_start, ceil(p_end)::int - 1) gs_h where public.is_slot_blocked_by_override(p_date,'openplay',2,gs_h))
      or (p_date=local_now::date and p_start<=extract(hour from local_now)) then raise exception 'BOOKING_INVALID'; end if;
    select coalesce(sum(pax),0) into used from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled';
    used:=used+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and consumed_ref is null and released_at is null);
    if used+p_pax>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  deadline:=clock_timestamp()+interval '3 minutes';
  insert into public.booking_payment_holds(user_id,date,booking_type,slots,start_hour,end_hour,pax,expires_at)
  values(uid,p_date,p_type,p_slots,p_start,p_end,coalesce(p_pax,0),deadline) returning id into hid;
  return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp());
end;
$$;
revoke all on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) from public,anon;
grant execute on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) to authenticated;

-- Update propose_reschedule to respect admin override blocks and breakfast morning rule
create or replace function public.propose_reschedule(p_id uuid, p_date date, p_court integer, p_start integer)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.booking_reschedules; b public.bookings; cfg jsonb; n integer; proposed_slots jsonb; finish numeric; base numeric; paddles numeric; breakfast numeric;
begin
  perform pg_advisory_xact_lock(20261102,4);
  perform public.my_reschedule(p_id);
  select * into r from public.booking_reschedules where id=p_id for update;
  select * into b from public.bookings where id=r.booking_id for update;
  if r.state<>'invited' or b.status<>'confirmed' then raise exception 'INVITATION_NOT_OPEN'; end if;
  if p_date is null or p_date<(clock_timestamp() at time zone 'Asia/Manila')::date or p_date>(clock_timestamp() at time zone 'Asia/Manila')::date+365 then raise exception 'INVALID_DATE'; end if;
  cfg:=public.booking_config_for_date(p_date);
  if b.booking_type='court' then
    n:=jsonb_array_length(b.slots);
    if n<1 or p_court is null or p_court<1 or p_court>(cfg->>'courts')::int or p_court=2
      or (coalesce((cfg->>'promo_active')::boolean,false) and p_court<>1)
      or p_start is null or p_start<(cfg->>'court_open_hour')::int or p_start+n>(cfg->>'court_close_hour')::int
      or exists(select 1 from generate_series(p_start,p_start+n-1) h join jsonb_array_elements_text(coalesce(cfg->'blocked_hours','[]'::jsonb)) bh on bh::int=h)
      or exists(select 1 from generate_series(p_start,p_start+n-1) h where public.is_slot_blocked_by_override(p_date,'court',p_court,h))
      or (b.with_breakfast and not exists(select 1 from generate_series(p_start,p_start+n-1) h where h in (5,6,7)))
    then raise exception 'INVALID_SELECTION'; end if;
    select jsonb_agg(jsonb_build_object('court',p_court,'hour',h)) into proposed_slots from generate_series(p_start,p_start+n-1) h;
    finish:=p_start+n;base:=n*(cfg->>'court_rate')::numeric;
  else
    if jsonb_array_length(coalesce(cfg->'openplay_sessions','[]'::jsonb))<1 then raise exception 'INVALID_SELECTION'; end if;
    proposed_slots:='[]'::jsonb;
    p_start:=(cfg->'openplay_sessions'->0->>'start_hour')::int;
    finish:=(cfg->'openplay_sessions'->0->>'end_hour')::numeric;
    base:=b.pax*(cfg->>'openplay_rate')::numeric;
  end if;
  if p_date=(clock_timestamp() at time zone 'Asia/Manila')::date and p_start<=extract(hour from clock_timestamp() at time zone 'Asia/Manila') then raise exception 'INVALID_SELECTION'; end if;
  paddles:=b.paddle_qty*(cfg->>'paddle_rate')::numeric*case when cfg->>'paddle_per'='hour' then case when b.booking_type='court' then n else finish-p_start end else 1 end;
  breakfast:=coalesce(b.breakfast_qty,0)*coalesce((cfg->>'breakfast_rate')::numeric,150);
  if base is distinct from b.court_amount or paddles is distinct from b.paddle_amount or breakfast is distinct from coalesce(b.breakfast_amount,0) then raise exception 'RATE_DIFFERENCE_CONTACT_TEAM'; end if;
  if p_date=b.date and proposed_slots=b.slots and p_start=b.start_hour and finish=b.end_hour then raise exception 'CHOOSE_DIFFERENT_SCHEDULE'; end if;
  if b.booking_type='court' then
    if exists(select 1 from public.booking_slot_claims c cross join lateral jsonb_array_elements(proposed_slots) s where c.date=p_date and c.booking_id<>b.id and c.court=(s->>'court')::int and c.hour=(s->>'hour')::int) then raise exception 'SLOT_UNAVAILABLE'; end if;
    if exists(select 1 from public.booking_payment_holds h cross join lateral jsonb_array_elements(h.slots) hs cross join lateral jsonb_array_elements(proposed_slots) ps where h.date=p_date and h.booking_type='court' and h.expires_at>clock_timestamp() and h.released_at is null and h.consumed_ref is null and hs=ps) then raise exception 'SLOT_TEMPORARILY_HELD'; end if;
  else
    if b.pax+(select coalesce(sum(pax),0) from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled' and id<>b.id)+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and released_at is null and consumed_ref is null)>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  update public.booking_reschedules set proposal=jsonb_build_object('date',p_date,'slots',proposed_slots,'start_hour',p_start,'end_hour',finish),state='proposed',player_confirmed_at=clock_timestamp() where id=p_id;
end;
$$;
revoke all on function public.propose_reschedule(uuid,date,integer,integer) from public,anon;
grant execute on function public.propose_reschedule(uuid,date,integer,integer) to authenticated;

-- Include breakfast add-on info in queued booking emails
create or replace function public.queue_booking_email()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  msg text;
begin
  if NEW.customer_email is null then return NEW; end if;
  if TG_OP = 'INSERT' and (
    (select count(*) from public.bookings where created_at > now()-interval '30 minutes'
      and (lower(customer_email) = lower(NEW.customer_email) or mobile = NEW.mobile)) > 3
  ) then raise exception using errcode='P0001', message='BOOKING_RATE_LIMIT'; end if;
  if TG_OP = 'UPDATE' and OLD.status = NEW.status then return NEW; end if;
  if (select count(*) from public.booking_email_outbox where booking_ref=NEW.booking_ref) >= 2
    then return NEW; end if;
  if TG_OP = 'UPDATE' and NEW.status = 'pending' then return NEW; end if;
  msg := left(coalesce((select value #>> '{}' from public.settings where key='email_' || NEW.status || '_message'), ''), 1450);
  if NEW.with_breakfast and NEW.breakfast_qty > 0 then
    msg := msg || E'\n\nMorning add-on: With Breakfast x' || NEW.breakfast_qty::text || ' (PHP ' || to_char(NEW.breakfast_amount, 'FM999999990.00') || ').';
  end if;
  insert into public.booking_email_outbox(booking_ref,payload) values (
    NEW.booking_ref,
    jsonb_build_object('to',NEW.customer_email,'ref',NEW.booking_ref,
      'status',NEW.status,'date',NEW.date,'type',NEW.booking_type,
      'start_hour',NEW.start_hour,'end_hour',NEW.end_hour,'slots',NEW.slots,
      'with_breakfast',NEW.with_breakfast,'breakfast_qty',NEW.breakfast_qty,'breakfast_amount',NEW.breakfast_amount,
      'total',NEW.total_amount,'payment',NEW.payment_method,
      'email_message',left(msg,1600),
      'email_footer',left((select value #>> '{}' from public.settings
        where key='email_footer'),800))
  );
  return NEW;
end;
$$;

-- Admin Direct Schedule Edit for Confirmed Bookings (audit log + atomic RPC)
create table if not exists public.booking_schedule_edits (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  edited_by uuid not null,
  edited_email text,
  edited_at timestamptz not null default clock_timestamp(),
  previous_schedule jsonb not null,
  new_schedule jsonb not null,
  reason text not null check (char_length(btrim(reason)) between 3 and 380)
);
create index if not exists booking_schedule_edits_booking_idx on public.booking_schedule_edits(booking_id, edited_at desc);
alter table public.booking_schedule_edits enable row level security;
drop policy if exists "admins can read schedule edits" on public.booking_schedule_edits;
create policy "admins can read schedule edits" on public.booking_schedule_edits
  for select to authenticated using (public.is_dnd_admin());
grant select on public.booking_schedule_edits to authenticated;

create or replace function public.admin_edit_booking_schedule(
  p_booking_id uuid,
  p_date date,
  p_slots jsonb,
  p_start integer,
  p_end numeric,
  p_reason text
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  b public.bookings;
  cfg jsonb;
  v_email text;
  v_slots jsonb;
  v_start integer;
  v_end numeric;
  v_court integer;
  prev_sched jsonb;
  new_sched jsonb;
  local_today date := (clock_timestamp() at time zone 'Asia/Manila')::date;
begin
  if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 380 then
    raise exception 'REASON_REQUIRED';
  end if;

  perform pg_advisory_xact_lock(20261102, 4);
  select * into b from public.bookings where id = p_booking_id for update;
  if b.id is null then raise exception 'BOOKING_NOT_FOUND'; end if;
  if b.status <> 'confirmed' then raise exception 'CONFIRMED_BOOKING_REQUIRED'; end if;
  if p_date is null or p_date < local_today or p_date > local_today + 365 then
    raise exception 'INVALID_DATE';
  end if;

  cfg := public.booking_config_for_date(p_date);

  if b.booking_type = 'court' then
    if p_slots is null or jsonb_typeof(p_slots) <> 'array'
       or jsonb_array_length(p_slots) <> jsonb_array_length(b.slots) then
      raise exception 'SAME_HOUR_COUNT_REQUIRED';
    end if;
    select jsonb_agg(jsonb_build_object('court', (s->>'court')::int, 'hour', (s->>'hour')::int)
             order by (s->>'court')::int, (s->>'hour')::int),
           min((s->>'hour')::int),
           max((s->>'hour')::int) + 1
      into v_slots, v_start, v_end
      from jsonb_array_elements(p_slots) s;
    v_court := (v_slots->0->>'court')::int;

    if exists (
      select 1 from public.booking_slot_claims c
      cross join lateral jsonb_array_elements(v_slots) s
      where c.date = p_date and c.booking_id <> b.id
        and c.court = (s->>'court')::int and c.hour = (s->>'hour')::int
    ) then
      raise exception 'SLOT_UNAVAILABLE';
    end if;
    if exists (
      select 1 from public.booking_payment_holds h
      cross join lateral jsonb_array_elements(h.slots) hs
      cross join lateral jsonb_array_elements(v_slots) ts
      where h.date = p_date and h.booking_type = 'court'
        and h.expires_at > clock_timestamp() and h.released_at is null and h.consumed_ref is null
        and (hs->>'court')::int = (ts->>'court')::int and (hs->>'hour')::int = (ts->>'hour')::int
    ) then
      raise exception 'SLOT_TEMPORARILY_HELD';
    end if;
  else
    if jsonb_array_length(coalesce(cfg->'openplay_sessions', '[]'::jsonb)) < 1 then
      raise exception 'OPENPLAY_UNAVAILABLE';
    end if;
    v_slots := '[]'::jsonb;
    v_court := null;
    v_start := coalesce(p_start, (cfg->'openplay_sessions'->0->>'start_hour')::int);
    v_end := coalesce(p_end, (cfg->'openplay_sessions'->0->>'end_hour')::numeric);
    if b.pax + (
      select coalesce(sum(pax), 0) from public.bookings
      where date = p_date and booking_type = 'openplay' and start_hour = v_start
        and status <> 'cancelled' and id <> b.id
    ) + (
      select coalesce(sum(pax), 0) from public.booking_payment_holds
      where date = p_date and booking_type = 'openplay' and start_hour = v_start
        and expires_at > clock_timestamp() and released_at is null and consumed_ref is null
    ) > (cfg->>'openplay_capacity')::int then
      raise exception 'OPENPLAY_FULL_OR_HELD';
    end if;
  end if;

  if p_date = b.date and v_slots = b.slots and v_start = b.start_hour and v_end = b.end_hour then
    raise exception 'CHOOSE_DIFFERENT_SCHEDULE';
  end if;

  prev_sched := jsonb_build_object('date', b.date, 'court_number', b.court_number, 'start_hour', b.start_hour, 'end_hour', b.end_hour, 'slots', b.slots);
  new_sched := jsonb_build_object('date', p_date, 'court_number', v_court, 'start_hour', v_start, 'end_hour', v_end, 'slots', v_slots);

  perform set_config('dnd.admin_schedule_edit', 'true', true);
  update public.bookings
  set date = p_date, court_number = v_court, start_hour = v_start, end_hour = v_end, slots = v_slots
  where id = b.id;

  select email into v_email from auth.users where id = auth.uid();
  insert into public.booking_schedule_edits(booking_id, edited_by, edited_email, previous_schedule, new_schedule, reason)
  values (b.id, auth.uid(), v_email, prev_sched, new_sched, btrim(p_reason));

  return new_sched;
end;
$$;
revoke all on function public.admin_edit_booking_schedule(uuid, date, jsonb, integer, numeric, text) from public, anon;
grant execute on function public.admin_edit_booking_schedule(uuid, date, jsonb, integer, numeric, text) to authenticated;

commit;


create or replace function public.admin_check_booking_block_conflicts(
  p_start_date date,
  p_end_date date,
  p_start_hour integer,
  p_end_hour integer,
  p_scope text
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_blocks jsonb;
  v_bookings jsonb;
  v_holds jsonb;
  local_today date := (clock_timestamp() at time zone 'Asia/Manila')::date;
begin
  if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
  if p_start_date is null or p_end_date is null or p_end_date < p_start_date
     or p_start_date < local_today - 1 or p_end_date > local_today + 365
     or (p_end_date - p_start_date) > 60 then
    raise exception 'INVALID_DATE_RANGE';
  end if;
  if p_start_hour is null or p_end_hour is null or p_start_hour < 0 or p_start_hour > 23
     or p_end_hour <= p_start_hour or p_end_hour > 24 then
    raise exception 'INVALID_HOURS';
  end if;
  if p_scope is null or p_scope not in ('all', 'court_1', 'court_2', 'court_3', 'openplay') then
    raise exception 'INVALID_SCOPE';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', blk.id,
    'date', blk.date,
    'start_hour', blk.start_hour,
    'end_hour', blk.end_hour,
    'scope', blk.scope,
    'public_label', blk.public_label,
    'reason', blk.reason
  ) order by blk.date, blk.start_hour), '[]'::jsonb)
  into v_blocks
  from public.booking_blocks blk
  where blk.active = true
    and blk.date between p_start_date and p_end_date
    and blk.start_hour < p_end_hour
    and blk.end_hour > p_start_hour
    and (
      p_scope = 'all'
      or blk.scope = 'all'
      or blk.scope = p_scope
      or (p_scope in ('court_2', 'openplay') and blk.scope in ('court_2', 'openplay'))
    );

  select coalesce(jsonb_agg(jsonb_build_object(
    'booking_ref', b.booking_ref,
    'customer_name', b.customer_name,
    'date', b.date,
    'booking_type', b.booking_type,
    'court_number', b.court_number,
    'slots', b.slots,
    'start_hour', b.start_hour,
    'end_hour', b.end_hour,
    'status', b.status
  ) order by b.date, b.start_hour), '[]'::jsonb)
  into v_bookings
  from public.bookings b
  where b.date between p_start_date and p_end_date
    and b.status in ('pending', 'confirmed')
    and (
      (b.booking_type = 'court' and jsonb_array_length(b.slots) > 0 and exists (
        select 1 from jsonb_array_elements(b.slots) s
        where (s->>'hour')::int >= p_start_hour and (s->>'hour')::int < p_end_hour
          and (p_scope = 'all' or p_scope = ('court_' || (s->>'court')))
      ))
      or (b.booking_type = 'court' and jsonb_array_length(b.slots) = 0
          and b.start_hour < p_end_hour and b.end_hour > p_start_hour
          and (p_scope = 'all' or p_scope = ('court_' || coalesce(b.court_number, 0)::text)))
      or (b.booking_type = 'openplay' and p_scope in ('all', 'court_2', 'openplay')
          and b.start_hour < p_end_hour and b.end_hour > p_start_hour)
    );

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', ph.date,
    'booking_type', ph.booking_type,
    'start_hour', ph.start_hour,
    'end_hour', ph.end_hour,
    'expires_at', ph.expires_at
  ) order by ph.date, ph.start_hour), '[]'::jsonb)
  into v_holds
  from public.booking_payment_holds ph
  where ph.date between p_start_date and p_end_date
    and ph.released_at is null
    and ph.consumed_ref is null
    and ph.expires_at > clock_timestamp()
    and (
      (ph.booking_type = 'court' and exists (
        select 1 from jsonb_array_elements(ph.slots) s
        where (s->>'hour')::int >= p_start_hour and (s->>'hour')::int < p_end_hour
          and (p_scope = 'all' or p_scope = ('court_' || (s->>'court')))
      ))
      or (ph.booking_type = 'openplay' and p_scope in ('all', 'court_2', 'openplay')
          and ph.start_hour < p_end_hour and ph.end_hour > p_start_hour)
    );

  return jsonb_build_object(
    'has_conflict', (jsonb_array_length(v_blocks) > 0 or jsonb_array_length(v_bookings) > 0 or jsonb_array_length(v_holds) > 0),
    'existing_blocks', v_blocks,
    'existing_bookings', v_bookings,
    'active_holds', v_holds
  );
end;
$$;
revoke all on function public.admin_check_booking_block_conflicts(date, date, integer, integer, text) from public, anon;
grant execute on function public.admin_check_booking_block_conflicts(date, date, integer, integer, text) to authenticated;

create or replace function public.admin_create_booking_block(
  p_start_date date,
  p_end_date date,
  p_start_hour integer,
  p_end_hour integer,
  p_scope text,
  p_reason text,
  p_public_label text default 'Closed / Reserved'
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  d date;
  v_email text;
  v_label text := coalesce(nullif(btrim(p_public_label), ''), 'Closed / Reserved');
  v_created int := 0;
  v_conflicts jsonb;
begin
  if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 2 and 200
     or char_length(v_label) not between 2 and 40 or v_label ~ '[[:cntrl:]]' then
    raise exception 'REASON_REQUIRED';
  end if;

  perform pg_advisory_xact_lock(20261102, 4);
  v_conflicts := public.admin_check_booking_block_conflicts(p_start_date, p_end_date, p_start_hour, p_end_hour, p_scope);

  if jsonb_array_length(coalesce(v_conflicts->'existing_bookings', '[]'::jsonb)) > 0 then
    raise exception 'BOOKING_CONFLICT';
  end if;
  if jsonb_array_length(coalesce(v_conflicts->'existing_blocks', '[]'::jsonb)) > 0 then
    raise exception 'BLOCK_CONFLICT';
  end if;
  if jsonb_array_length(coalesce(v_conflicts->'active_holds', '[]'::jsonb)) > 0 then
    raise exception 'HOLD_CONFLICT';
  end if;

  select email into v_email from auth.users where id = auth.uid();

  for d in select gs::date from generate_series(p_start_date, p_end_date, interval '1 day') gs loop
    insert into public.booking_blocks(date, start_hour, end_hour, scope, reason, public_label, active, created_by, created_email)
    values (d, p_start_hour, p_end_hour, p_scope, btrim(p_reason), v_label, true, auth.uid(), v_email);
    v_created := v_created + 1;
  end loop;

  return jsonb_build_object('created_count', v_created, 'overlapping_bookings', '[]'::jsonb);
end;
$$;
revoke all on function public.admin_create_booking_block(date, date, integer, integer, text, text, text) from public, anon;
grant execute on function public.admin_create_booking_block(date, date, integer, integer, text, text, text) to authenticated;



insert into public.settings(key, value) values
  ('close_hour', '24'::jsonb),
  ('openplay_min_players', '6'::jsonb),
  ('openplay_sessions', '[{"id":"openplay","label":"Open Play","start_hour":18,"end_hour":24}]'::jsonb),
  ('price_override_enabled', 'false'::jsonb),
  ('price_override_start', '"2026-12-08"'::jsonb),
  ('price_override_end', '""'::jsonb),
  ('price_override_court_rate', '200'::jsonb),
  ('price_override_openplay_rate', '150'::jsonb),
  ('price_override_paddle_rate', '80'::jsonb),
  ('price_override_breakfast_rate', '150'::jsonb),
  ('price_override_ball_rate', '120'::jsonb),
  ('settings_rev', '5'::jsonb)
on conflict(key) do update set value = excluded.value;

create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path = '' as $$
  with config as (select jsonb_object_agg(key, value) as c from public.settings),
  promo as (
    select case when coalesce((c->>'promo_enabled')::boolean, false)
      and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
    then c || jsonb_build_object(
      'courts', coalesce(c->'promo_courts', '2'::jsonb), 'promo_active', true,
      'court_rate', c->'promo_court_rate', 'openplay_rate', c->'promo_openplay_rate',
      'court_open_hour', c->'promo_open_hour', 'court_close_hour', c->'promo_close_hour')
    else c end as c from config
  ),
  dated as (
    select case when p_date >= (c->>'courts_ready_from')::date
    then c || jsonb_build_object('courts', c->'courts_ready_count', 'rental_courts_1_3', true)
    else c end as c from promo
  ),
  priced as (
    select case when coalesce((c->>'price_override_enabled')::boolean, false)
      and coalesce(c->>'price_override_start', '') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      and p_date >= (c->>'price_override_start')::date
      and (
        coalesce(c->>'price_override_end', '') = ''
        or (
          (c->>'price_override_end') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
          and p_date <= (c->>'price_override_end')::date
        )
      )
    then c || jsonb_build_object(
      'price_override_active', true,
      'court_rate', coalesce(c->'price_override_court_rate', c->'court_rate'),
      'openplay_rate', coalesce(c->'price_override_openplay_rate', c->'openplay_rate'),
      'paddle_rate', coalesce(c->'price_override_paddle_rate', c->'paddle_rate'),
      'breakfast_rate', coalesce(c->'price_override_breakfast_rate', c->'breakfast_rate'),
      'ball_rate', coalesce(c->'price_override_ball_rate', c->'ball_rate')
    )
    else c || jsonb_build_object('price_override_active', false) end as c
    from dated
  ),
  thursday_calc as (
    select c,
      case when extract(dow from p_date) = 4
        then coalesce(c->'thursday_blocked_hours', '[]'::jsonb)
        else '[]'::jsonb end as blocked,
      coalesce((
        select jsonb_agg(jsonb_build_object('scope', b.scope, 'start_hour', b.start_hour, 'end_hour', b.end_hour, 'label', b.public_label) order by b.start_hour)
        from public.booking_blocks b
        where b.date = p_date and b.active = true
      ), '[]'::jsonb) as override_blocks
    from priced
  ),
  openplay_calc as (
    select c, blocked, override_blocks,
      coalesce((
        select jsonb_agg(s || jsonb_build_object('start_hour', span.min_h, 'end_hour', span.max_h + 1))
        from jsonb_array_elements(coalesce(c->'openplay_sessions', '[]'::jsonb)) s
        cross join lateral (
          select min(h) as min_h, max(h) as max_h, count(*)::int as cnt
          from generate_series((s->>'start_hour')::int, ceil((s->>'end_hour')::numeric)::int - 1) h
          where not exists (select 1 from jsonb_array_elements_text(blocked) bh where bh::int = h)
            and not public.is_slot_blocked_by_override(p_date, 'openplay', 2, h)
        ) span
        where span.cnt > 0 and (span.max_h - span.min_h + 1) = span.cnt
      ), '[]'::jsonb) as adj_sessions
    from thursday_calc
  )
  select c || jsonb_build_object(
    'thursday_active', jsonb_array_length(blocked) > 0,
    'blocked_hours', blocked,
    'override_blocks', override_blocks,
    'open_hour', coalesce((select (adj_sessions->0->>'start_hour')::int where jsonb_array_length(adj_sessions) > 0), (c->>'open_hour')::int),
    'openplay_sessions', adj_sessions
  )
  from openplay_calc;
$$;
revoke all on function public.booking_config_for_date(date) from public;

create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units numeric;
  base numeric;
  paddles numeric;
  breakfast numeric;
  expected numeric;
  has_morning boolean := false;
  is_admin_edit boolean := coalesce(current_setting('dnd.admin_schedule_edit', true), '') = 'true';
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;

  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  NEW.breakfast_qty := coalesce(NEW.breakfast_qty, 0);
  NEW.breakfast_amount := coalesce(NEW.breakfast_amount, 0);
  NEW.with_breakfast := NEW.breakfast_qty > 0;

  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1)
     or NEW.breakfast_qty not between 0 and 50 then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if hour in (5, 6, 7) then has_morning := true; end if;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or exists (select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours', '[]'::jsonb)) bh where bh::int = hour)
         or public.is_slot_blocked_by_override(NEW.date, 'court', court, hour)
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court<>1)
           or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court=2 and hour >= (cfg->>'open_hour')::int and hour < coalesce((cfg->>'close_hour')::numeric, 24))
           or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int and hour < coalesce((cfg->>'close_hour')::numeric, 24)))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (not is_admin_edit and NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    if NEW.breakfast_qty > 0 and not has_morning and not is_admin_edit then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.breakfast_qty > 0 and not is_admin_edit then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::numeric = NEW.end_hour
       )
       or exists (
         select 1 from generate_series(NEW.start_hour, ceil(NEW.end_hour)::int - 1) gs_h
         where public.is_slot_blocked_by_override(NEW.date, 'openplay', 2, gs_h)
       )
       or (not is_admin_edit and NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;

  if not is_admin_edit then
    paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
      * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
    breakfast := NEW.breakfast_qty * coalesce((cfg->>'breakfast_rate')::numeric, 150);
    expected := base + paddles + breakfast;
    if base is null or paddles is null or breakfast is null or base < 0 or paddles < 0 or breakfast < 0 or expected <= 0
       or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.breakfast_amount <> breakfast or NEW.total_amount <> expected then
      raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
    end if;
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  return NEW;
end;
$$;
revoke all on function public.enforce_booking_safety() from public;

create or replace function public.reserve_payment_hold(p_date date, p_type text, p_slots jsonb, p_start integer, p_end numeric, p_pax integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; uid uuid := auth.uid(); item jsonb; c integer; h integer; used integer; hid uuid; deadline timestamptz;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  if uid is null or coalesce(auth.jwt()->'app_metadata'->>'provider','')<>'google' or not exists(select 1 from auth.users where id=uid and email_confirmed_at is not null) then raise exception 'SIGN_IN_REQUIRED'; end if;
  perform pg_advisory_xact_lock(20261102,4);
  if p_date is null or p_date<local_now::date or p_date>local_now::date+365 or p_type is null or p_type not in ('court','openplay') then raise exception 'BOOKING_INVALID'; end if;
  cfg:=public.booking_config_for_date(p_date);
  select id,expires_at into hid,deadline from public.booking_payment_holds
  where user_id=uid and date=p_date and booking_type=p_type and slots=p_slots
  and start_hour=p_start and end_hour=p_end and pax=coalesce(p_pax,0)
  and released_at is null and consumed_ref is null and expires_at>clock_timestamp() limit 1;
  if hid is not null then return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp()); end if;
  if exists(select 1 from public.booking_payment_holds where user_id=uid and released_at is null and consumed_ref is null and expires_at>clock_timestamp()) then raise exception 'ACTIVE_HOLD_EXISTS: finish or release your current hold first'; end if;
  if p_type='court' then
    if p_slots is null or jsonb_typeof(p_slots)<>'array' or jsonb_array_length(p_slots) not between 1 and 100 then raise exception 'BOOKING_INVALID'; end if;
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(p_slots) s)<>jsonb_array_length(p_slots) then raise exception 'BOOKING_INVALID'; end if;
    for item in select * from jsonb_array_elements(p_slots) loop
      if coalesce(item->>'court','')!~'^[0-9]+$' or coalesce(item->>'hour','')!~'^[0-9]+$' then raise exception 'BOOKING_INVALID'; end if;
      c:=(item->>'court')::integer;h:=(item->>'hour')::integer;
      if c<1 or c>(cfg->>'courts')::int or h<(cfg->>'court_open_hour')::numeric or h+1>(cfg->>'court_close_hour')::numeric
        or exists(select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours','[]'::jsonb)) bh where bh::int=h)
        or public.is_slot_blocked_by_override(p_date,'court',c,h)
        or (p_date=local_now::date and h<=extract(hour from local_now))
        or (coalesce((cfg->>'promo_active')::boolean,false) and c<>1)
        or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c=2 and h>=(cfg->>'open_hour')::int and h<coalesce((cfg->>'close_hour')::numeric,24))
        or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c in(2,3) and h>=(cfg->>'open_hour')::int and h<coalesce((cfg->>'close_hour')::numeric,24))
        then raise exception 'BOOKING_INVALID'; end if;
      if exists(select 1 from public.booking_slot_claims where date=p_date and court=c and hour=h) then raise exception 'SLOT_UNAVAILABLE'; end if;
      if exists(select 1 from public.booking_payment_holds ph cross join lateral jsonb_array_elements(ph.slots) s
        where ph.date=p_date and ph.booking_type='court' and ph.released_at is null and ph.consumed_ref is null and ph.expires_at>clock_timestamp()
        and (s->>'court')::int=c and (s->>'hour')::int=h) then raise exception 'TEMPORARILY_HELD'; end if;
    end loop;
    if p_start is distinct from (select min((s->>'hour')::int) from jsonb_array_elements(p_slots) s) or p_end is distinct from (select max((s->>'hour')::int)+1 from jsonb_array_elements(p_slots) s) then raise exception 'BOOKING_INVALID'; end if;
  else
    if p_slots is distinct from '[]'::jsonb or p_pax is null or p_pax<1 or p_pax>(cfg->>'openplay_capacity')::int
      or not exists(select 1 from jsonb_array_elements(cfg->'openplay_sessions') s where (s->>'start_hour')::int=p_start and (s->>'end_hour')::numeric=p_end)
      or exists(select 1 from generate_series(p_start, ceil(p_end)::int - 1) gs_h where public.is_slot_blocked_by_override(p_date,'openplay',2,gs_h))
      or (p_date=local_now::date and p_start<=extract(hour from local_now)) then raise exception 'BOOKING_INVALID'; end if;
    select coalesce(sum(pax),0) into used from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled';
    used:=used+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and consumed_ref is null and released_at is null);
    if used+p_pax>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  deadline:=clock_timestamp()+interval '3 minutes';
  insert into public.booking_payment_holds(user_id,date,booking_type,slots,start_hour,end_hour,pax,expires_at)
  values(uid,p_date,p_type,p_slots,p_start,p_end,coalesce(p_pax,0),deadline) returning id into hid;
  return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp());
end;
$$;
revoke all on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) from public,anon;
grant execute on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) to authenticated;

create or replace function public.propose_reschedule(p_id uuid, p_date date, p_court integer, p_start integer)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.booking_reschedules; b public.bookings; cfg jsonb; n integer; proposed_slots jsonb; finish numeric; base numeric; paddles numeric; breakfast numeric;
begin
  perform pg_advisory_xact_lock(20261102,4);
  perform public.my_reschedule(p_id);
  select * into r from public.booking_reschedules where id=p_id for update;
  select * into b from public.bookings where id=r.booking_id for update;
  if r.state<>'invited' or b.status<>'confirmed' then raise exception 'INVITATION_NOT_OPEN'; end if;
  if p_date is null or p_date<(clock_timestamp() at time zone 'Asia/Manila')::date or p_date>(clock_timestamp() at time zone 'Asia/Manila')::date+365 then raise exception 'INVALID_DATE'; end if;
  cfg:=public.booking_config_for_date(p_date);
  if b.booking_type='court' then
    n:=jsonb_array_length(b.slots);
    if n<1 or p_court is null or p_court<1 or p_court>(cfg->>'courts')::int
      or (coalesce((cfg->>'promo_active')::boolean,false) and p_court<>1)
      or (p_court=2 and exists(select 1 from generate_series(p_start,p_start+n-1) h where h>=(cfg->>'open_hour')::int and h<coalesce((cfg->>'close_hour')::numeric,24)))
      or p_start is null or p_start<(cfg->>'court_open_hour')::int or p_start+n>(cfg->>'court_close_hour')::int
      or exists(select 1 from generate_series(p_start,p_start+n-1) h join jsonb_array_elements_text(coalesce(cfg->'blocked_hours','[]'::jsonb)) bh on bh::int=h)
      or exists(select 1 from generate_series(p_start,p_start+n-1) h where public.is_slot_blocked_by_override(p_date,'court',p_court,h))
      or (b.with_breakfast and not exists(select 1 from generate_series(p_start,p_start+n-1) h where h in (5,6,7)))
    then raise exception 'INVALID_SELECTION'; end if;
    select jsonb_agg(jsonb_build_object('court',p_court,'hour',h)) into proposed_slots from generate_series(p_start,p_start+n-1) h;
    finish:=p_start+n;base:=n*(cfg->>'court_rate')::numeric;
  else
    if jsonb_array_length(coalesce(cfg->'openplay_sessions','[]'::jsonb))<1 then raise exception 'INVALID_SELECTION'; end if;
    proposed_slots:='[]'::jsonb;
    p_start:=(cfg->'openplay_sessions'->0->>'start_hour')::int;
    finish:=(cfg->'openplay_sessions'->0->>'end_hour')::numeric;
    base:=b.pax*(cfg->>'openplay_rate')::numeric;
  end if;
  if p_date=(clock_timestamp() at time zone 'Asia/Manila')::date and p_start<=extract(hour from clock_timestamp() at time zone 'Asia/Manila') then raise exception 'INVALID_SELECTION'; end if;
  paddles:=b.paddle_qty*(cfg->>'paddle_rate')::numeric*case when cfg->>'paddle_per'='hour' then case when b.booking_type='court' then n else finish-p_start end else 1 end;
  breakfast:=coalesce(b.breakfast_qty,0)*coalesce((cfg->>'breakfast_rate')::numeric,150);
  if base is distinct from b.court_amount or paddles is distinct from b.paddle_amount or breakfast is distinct from coalesce(b.breakfast_amount,0) then raise exception 'RATE_DIFFERENCE_CONTACT_TEAM'; end if;
  if p_date=b.date and proposed_slots=b.slots and p_start=b.start_hour and finish=b.end_hour then raise exception 'CHOOSE_DIFFERENT_SCHEDULE'; end if;
  if b.booking_type='court' then
    if exists(select 1 from public.booking_slot_claims c cross join lateral jsonb_array_elements(proposed_slots) s where c.date=p_date and c.booking_id<>b.id and c.court=(s->>'court')::int and c.hour=(s->>'hour')::int) then raise exception 'SLOT_UNAVAILABLE'; end if;
    if exists(select 1 from public.booking_payment_holds h cross join lateral jsonb_array_elements(h.slots) hs cross join lateral jsonb_array_elements(proposed_slots) ps where h.date=p_date and h.booking_type='court' and h.expires_at>clock_timestamp() and h.released_at is null and h.consumed_ref is null and hs=ps) then raise exception 'SLOT_TEMPORARILY_HELD'; end if;
  else
    if b.pax+(select coalesce(sum(pax),0) from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled' and id<>b.id)+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and released_at is null and consumed_ref is null)>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  update public.booking_reschedules set proposal=jsonb_build_object('date',p_date,'slots',proposed_slots,'start_hour',p_start,'end_hour',finish),state='proposed',player_confirmed_at=clock_timestamp() where id=p_id;
end;
$$;
revoke all on function public.propose_reschedule(uuid,date,integer,integer) from public,anon;
grant execute on function public.propose_reschedule(uuid,date,integer,integer) to authenticated;



create table if not exists public.openplay_walkins (
  date date primary key,
  walkin_pax integer not null default 0 check (walkin_pax between 0 and 100),
  note text not null default '' check (char_length(note) <= 200),
  updated_by uuid,
  updated_email text,
  updated_at timestamptz not null default clock_timestamp()
);
alter table public.openplay_walkins enable row level security;
drop policy if exists "admins can read openplay walkins" on public.openplay_walkins;
create policy "admins can read openplay walkins" on public.openplay_walkins
  for select to authenticated using (public.is_dnd_admin());
grant select on public.openplay_walkins to authenticated;

create or replace function public.openplay_walkin_count(p_date date)
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce((
    select w.walkin_pax
    from public.openplay_walkins w
    where w.date = p_date
      and p_date between ((clock_timestamp() at time zone 'Asia/Manila')::date - 30)
        and ((clock_timestamp() at time zone 'Asia/Manila')::date + 365)
  ), 0);
$$;
revoke all on function public.openplay_walkin_count(date) from public;
grant execute on function public.openplay_walkin_count(date) to anon, authenticated;

create or replace function public.admin_set_openplay_walkins(
  p_date date,
  p_walkin_pax integer,
  p_note text default ''
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  v_cap integer;
  v_min integer;
  v_online integer;
  v_holds integer;
  v_email text;
  local_today date := (clock_timestamp() at time zone 'Asia/Manila')::date;
begin
  if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
  if p_date is null or p_date < local_today - 7 or p_date > local_today + 365 then
    raise exception 'INVALID_DATE';
  end if;
  cfg := public.booking_config_for_date(p_date);
  v_cap := coalesce((cfg->>'openplay_capacity')::int, 24);
  v_min := coalesce((cfg->>'openplay_min_players')::int, 6);
  if p_walkin_pax is null or p_walkin_pax < 0 or p_walkin_pax > v_cap then
    raise exception 'INVALID_WALKIN_PAX';
  end if;
  if char_length(coalesce(p_note, '')) > 200 then
    raise exception 'NOTE_TOO_LONG';
  end if;

  perform pg_advisory_xact_lock(20261102, 4);

  select coalesce(sum(pax), 0)::int into v_online
  from public.bookings
  where date = p_date and booking_type = 'openplay' and status <> 'cancelled';

  select coalesce(sum(pax), 0)::int into v_holds
  from public.booking_payment_holds
  where date = p_date and booking_type = 'openplay'
    and expires_at > clock_timestamp() and consumed_ref is null and released_at is null;

  if v_online + v_holds + p_walkin_pax > v_cap then
    raise exception 'EXCEEDS_OPENPLAY_CAPACITY';
  end if;

  select email into v_email from auth.users where id = auth.uid();

  insert into public.openplay_walkins(date, walkin_pax, note, updated_by, updated_email, updated_at)
  values (p_date, p_walkin_pax, btrim(coalesce(p_note, '')), auth.uid(), v_email, clock_timestamp())
  on conflict(date) do update set
    walkin_pax = excluded.walkin_pax,
    note = excluded.note,
    updated_by = excluded.updated_by,
    updated_email = excluded.updated_email,
    updated_at = excluded.updated_at;

  return jsonb_build_object(
    'date', p_date,
    'walkin_pax', p_walkin_pax,
    'online_pax', v_online,
    'held_pax', v_holds,
    'total_pax', v_online + v_holds + p_walkin_pax,
    'min_players', v_min,
    'capacity', v_cap
  );
end;
$$;
revoke all on function public.admin_set_openplay_walkins(date, integer, text) from public, anon;
grant execute on function public.admin_set_openplay_walkins(date, integer, text) to authenticated;

create or replace function public.booking_config_for_date(p_date date)
returns jsonb language sql stable security definer set search_path = '' as $$
  with config as (select jsonb_object_agg(key, value) as c from public.settings),
  promo as (
    select case when coalesce((c->>'promo_enabled')::boolean, false)
      and p_date between (c->>'promo_start')::date and (c->>'promo_end')::date
    then c || jsonb_build_object(
      'courts', coalesce(c->'promo_courts', '2'::jsonb), 'promo_active', true,
      'court_rate', c->'promo_court_rate', 'openplay_rate', c->'promo_openplay_rate',
      'court_open_hour', c->'promo_open_hour', 'court_close_hour', c->'promo_close_hour')
    else c end as c from config
  ),
  dated as (
    select case when p_date >= (c->>'courts_ready_from')::date
    then c || jsonb_build_object('courts', c->'courts_ready_count', 'rental_courts_1_3', true)
    else c end as c from promo
  ),
  priced as (
    select case when coalesce((c->>'price_override_enabled')::boolean, false)
      and coalesce(c->>'price_override_start', '') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      and p_date >= (c->>'price_override_start')::date
      and (
        coalesce(c->>'price_override_end', '') = ''
        or (
          (c->>'price_override_end') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
          and p_date <= (c->>'price_override_end')::date
        )
      )
    then c || jsonb_build_object(
      'price_override_active', true,
      'court_rate', coalesce(c->'price_override_court_rate', c->'court_rate'),
      'openplay_rate', coalesce(c->'price_override_openplay_rate', c->'openplay_rate'),
      'paddle_rate', coalesce(c->'price_override_paddle_rate', c->'paddle_rate'),
      'breakfast_rate', coalesce(c->'price_override_breakfast_rate', c->'breakfast_rate'),
      'ball_rate', coalesce(c->'price_override_ball_rate', c->'ball_rate')
    )
    else c || jsonb_build_object('price_override_active', false) end as c
    from dated
  ),
  thursday_calc as (
    select c,
      case when extract(dow from p_date) = 4
        then coalesce(c->'thursday_blocked_hours', '[]'::jsonb)
        else '[]'::jsonb end as blocked,
      coalesce((
        select jsonb_agg(jsonb_build_object('scope', b.scope, 'start_hour', b.start_hour, 'end_hour', b.end_hour, 'label', b.public_label) order by b.start_hour)
        from public.booking_blocks b
        where b.date = p_date and b.active = true
      ), '[]'::jsonb) as override_blocks
    from priced
  ),
  openplay_calc as (
    select c, blocked, override_blocks,
      coalesce((
        select jsonb_agg(s || jsonb_build_object('start_hour', span.min_h, 'end_hour', span.max_h + 1))
        from jsonb_array_elements(coalesce(c->'openplay_sessions', '[]'::jsonb)) s
        cross join lateral (
          select min(h) as min_h, max(h) as max_h, count(*)::int as cnt
          from generate_series((s->>'start_hour')::int, ceil((s->>'end_hour')::numeric)::int - 1) h
          where not exists (select 1 from jsonb_array_elements_text(blocked) bh where bh::int = h)
            and not public.is_slot_blocked_by_override(p_date, 'openplay', 2, h)
        ) span
        where span.cnt > 0 and (span.max_h - span.min_h + 1) = span.cnt
      ), '[]'::jsonb) as adj_sessions
    from thursday_calc
  )
  select c || jsonb_build_object(
    'thursday_active', jsonb_array_length(blocked) > 0,
    'blocked_hours', blocked,
    'override_blocks', override_blocks,
    'openplay_walkin_pax', public.openplay_walkin_count(p_date),
    'open_hour', coalesce((select (adj_sessions->0->>'start_hour')::int where jsonb_array_length(adj_sessions) > 0), (c->>'open_hour')::int),
    'openplay_sessions', adj_sessions
  )
  from openplay_calc;
$$;
revoke all on function public.booking_config_for_date(date) from public;

create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units numeric;
  base numeric;
  paddles numeric;
  breakfast numeric;
  expected numeric;
  has_morning boolean := false;
  is_admin_edit boolean := coalesce(current_setting('dnd.admin_schedule_edit', true), '') = 'true';
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;

  NEW.customer_name := initcap(btrim(NEW.customer_name));
  if NEW.public_nickname is not null then NEW.public_nickname := initcap(btrim(NEW.public_nickname)); end if;
  NEW.breakfast_qty := coalesce(NEW.breakfast_qty, 0);
  NEW.breakfast_amount := coalesce(NEW.breakfast_amount, 0);
  NEW.with_breakfast := NEW.breakfast_qty > 0;

  if TG_OP = 'INSERT' and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.date < local_now::date or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$'
     or coalesce(length(NEW.notes),0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1)
     or NEW.breakfast_qty not between 0 and 50 then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref,'') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED'; end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int; hour := (slot->>'hour')::int;
      if hour in (5, 6, 7) then has_morning := true; end if;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or exists (select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours', '[]'::jsonb)) bh where bh::int = hour)
         or public.is_slot_blocked_by_override(NEW.date, 'court', court, hour)
         or ((coalesce((cfg->>'promo_active')::boolean,false) and court<>1)
           or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court=2 and hour >= (cfg->>'open_hour')::int and hour < coalesce((cfg->>'close_hour')::numeric, 24))
           or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and court in (2,3) and hour >= (cfg->>'open_hour')::int and hour < coalesce((cfg->>'close_hour')::numeric, 24)))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (not is_admin_edit and NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    if NEW.breakfast_qty > 0 and not has_morning and not is_admin_edit then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int)+1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.breakfast_qty > 0 and not is_admin_edit then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::numeric = NEW.end_hour
       )
       or exists (
         select 1 from generate_series(NEW.start_hour, ceil(NEW.end_hour)::int - 1) gs_h
         where public.is_slot_blocked_by_override(NEW.date, 'openplay', 2, gs_h)
       )
       or (not is_admin_edit and NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax),0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    used := used + public.openplay_walkin_count(NEW.date);
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;

  if not is_admin_edit then
    paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
      * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
    breakfast := NEW.breakfast_qty * coalesce((cfg->>'breakfast_rate')::numeric, 150);
    expected := base + paddles + breakfast;
    if base is null or paddles is null or breakfast is null or base < 0 or paddles < 0 or breakfast < 0 or expected <= 0
       or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.breakfast_amount <> breakfast or NEW.total_amount <> expected then
      raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
    end if;
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  return NEW;
end;
$$;
revoke all on function public.enforce_booking_safety() from public;

create or replace function public.reserve_payment_hold(p_date date, p_type text, p_slots jsonb, p_start integer, p_end numeric, p_pax integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; uid uuid := auth.uid(); item jsonb; c integer; h integer; used integer; hid uuid; deadline timestamptz;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  if uid is null or coalesce(auth.jwt()->'app_metadata'->>'provider','')<>'google' or not exists(select 1 from auth.users where id=uid and email_confirmed_at is not null) then raise exception 'SIGN_IN_REQUIRED'; end if;
  perform pg_advisory_xact_lock(20261102,4);
  if p_date is null or p_date<local_now::date or p_date>local_now::date+365 or p_type is null or p_type not in ('court','openplay') then raise exception 'BOOKING_INVALID'; end if;
  cfg:=public.booking_config_for_date(p_date);
  select id,expires_at into hid,deadline from public.booking_payment_holds
  where user_id=uid and date=p_date and booking_type=p_type and slots=p_slots
  and start_hour=p_start and end_hour=p_end and pax=coalesce(p_pax,0)
  and released_at is null and consumed_ref is null and expires_at>clock_timestamp() limit 1;
  if hid is not null then return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp()); end if;
  if exists(select 1 from public.booking_payment_holds where user_id=uid and released_at is null and consumed_ref is null and expires_at>clock_timestamp()) then raise exception 'ACTIVE_HOLD_EXISTS: finish or release your current hold first'; end if;
  if p_type='court' then
    if p_slots is null or jsonb_typeof(p_slots)<>'array' or jsonb_array_length(p_slots) not between 1 and 100 then raise exception 'BOOKING_INVALID'; end if;
    if (select count(distinct (s->>'court',s->>'hour')) from jsonb_array_elements(p_slots) s)<>jsonb_array_length(p_slots) then raise exception 'BOOKING_INVALID'; end if;
    for item in select * from jsonb_array_elements(p_slots) loop
      if coalesce(item->>'court','')!~'^[0-9]+$' or coalesce(item->>'hour','')!~'^[0-9]+$' then raise exception 'BOOKING_INVALID'; end if;
      c:=(item->>'court')::integer;h:=(item->>'hour')::integer;
      if c<1 or c>(cfg->>'courts')::int or h<(cfg->>'court_open_hour')::numeric or h+1>(cfg->>'court_close_hour')::numeric
        or exists(select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours','[]'::jsonb)) bh where bh::int=h)
        or public.is_slot_blocked_by_override(p_date,'court',c,h)
        or (p_date=local_now::date and h<=extract(hour from local_now))
        or (coalesce((cfg->>'promo_active')::boolean,false) and c<>1)
        or (coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c=2 and h>=(cfg->>'open_hour')::int and h<coalesce((cfg->>'close_hour')::numeric,24))
        or (not coalesce((cfg->>'promo_active')::boolean,false) and not coalesce((cfg->>'rental_courts_1_3')::boolean,false) and c in(2,3) and h>=(cfg->>'open_hour')::int and h<coalesce((cfg->>'close_hour')::numeric,24))
        then raise exception 'BOOKING_INVALID'; end if;
      if exists(select 1 from public.booking_slot_claims where date=p_date and court=c and hour=h) then raise exception 'SLOT_UNAVAILABLE'; end if;
      if exists(select 1 from public.booking_payment_holds ph cross join lateral jsonb_array_elements(ph.slots) s
        where ph.date=p_date and ph.booking_type='court' and ph.released_at is null and ph.consumed_ref is null and ph.expires_at>clock_timestamp()
        and (s->>'court')::int=c and (s->>'hour')::int=h) then raise exception 'TEMPORARILY_HELD'; end if;
    end loop;
    if p_start is distinct from (select min((s->>'hour')::int) from jsonb_array_elements(p_slots) s) or p_end is distinct from (select max((s->>'hour')::int)+1 from jsonb_array_elements(p_slots) s) then raise exception 'BOOKING_INVALID'; end if;
  else
    if p_slots is distinct from '[]'::jsonb or p_pax is null or p_pax<1 or p_pax>(cfg->>'openplay_capacity')::int
      or not exists(select 1 from jsonb_array_elements(cfg->'openplay_sessions') s where (s->>'start_hour')::int=p_start and (s->>'end_hour')::numeric=p_end)
      or exists(select 1 from generate_series(p_start, ceil(p_end)::int - 1) gs_h where public.is_slot_blocked_by_override(p_date,'openplay',2,gs_h))
      or (p_date=local_now::date and p_start<=extract(hour from local_now)) then raise exception 'BOOKING_INVALID'; end if;
    select coalesce(sum(pax),0) into used from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled';
    used:=used+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and consumed_ref is null and released_at is null)+public.openplay_walkin_count(p_date);
    if used+p_pax>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  deadline:=clock_timestamp()+interval '3 minutes';
  insert into public.booking_payment_holds(user_id,date,booking_type,slots,start_hour,end_hour,pax,expires_at)
  values(uid,p_date,p_type,p_slots,p_start,p_end,coalesce(p_pax,0),deadline) returning id into hid;
  return jsonb_build_object('id',hid,'expires_at',deadline,'server_now',clock_timestamp());
end;
$$;
revoke all on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) from public,anon;
grant execute on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) to authenticated;


-- 2026-12-01: Guest booking without Google Sign-In, optional mobile, removed public_nickname/email/notes requirement,
-- and Admin Player Booking via Override (admin_create_player_booking).

alter table public.bookings alter column mobile set default '';

create or replace function public.validate_customer_mobile()
returns trigger language plpgsql set search_path = '' as $$
begin
  NEW.mobile := coalesce(btrim(NEW.mobile), '');
  if TG_OP = 'UPDATE' and NEW.mobile is not distinct from OLD.mobile then
    return NEW;
  end if;
  if NEW.mobile <> '' and NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$' then
    raise exception 'Mobile number must be 11 digits starting with 09' using errcode = '22023';
  end if;
  return NEW;
end;
$$;

create or replace function public.queue_booking_email()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  msg text;
begin
  if NEW.customer_email is null or btrim(NEW.customer_email) = '' then return NEW; end if;
  if TG_OP = 'INSERT' and (
    (select count(*) from public.bookings where created_at > now() - interval '30 minutes'
      and (lower(customer_email) = lower(NEW.customer_email) or (NEW.mobile <> '' and mobile = NEW.mobile))) > 3
  ) then raise exception using errcode = 'P0001', message = 'BOOKING_RATE_LIMIT'; end if;
  if TG_OP = 'UPDATE' and OLD.status = NEW.status then return NEW; end if;
  if (select count(*) from public.booking_email_outbox where booking_ref = NEW.booking_ref) >= 2
    then return NEW; end if;
  if TG_OP = 'UPDATE' and NEW.status = 'pending' then return NEW; end if;
  msg := left(coalesce((select value #>> '{}' from public.settings where key = 'email_' || NEW.status || '_message'), ''), 1450);
  if NEW.with_breakfast and NEW.breakfast_qty > 0 then
    msg := msg || E'\n\nMorning add-on: With Breakfast x' || NEW.breakfast_qty::text || ' (PHP ' || to_char(NEW.breakfast_amount, 'FM999999990.00') || ').';
  end if;
  insert into public.booking_email_outbox(booking_ref, payload) values (
    NEW.booking_ref,
    jsonb_build_object('to', NEW.customer_email, 'ref', NEW.booking_ref,
      'status', NEW.status, 'date', NEW.date, 'type', NEW.booking_type,
      'start_hour', NEW.start_hour, 'end_hour', NEW.end_hour, 'slots', NEW.slots,
      'with_breakfast', NEW.with_breakfast, 'breakfast_qty', NEW.breakfast_qty, 'breakfast_amount', NEW.breakfast_amount,
      'total', NEW.total_amount, 'payment', NEW.payment_method,
      'email_message', left(msg, 1600),
      'email_footer', left((select value #>> '{}' from public.settings
        where key = 'email_footer'), 800))
  );
  return NEW;
end;
$$;
revoke all on function public.queue_booking_email() from public;

-- Show confirmed player Name on Public Court View when public_nickname is omitted
create or replace function public.court_board(p_date date)
returns table(court integer, hour integer, label text, booking_status text)
language sql stable security definer set search_path = '' as $$
  with booked as (
    select distinct (s.value->>'court')::integer as court, (s.value->>'hour')::integer as hour,
      case when b.status = 'confirmed'
        then coalesce(nullif(btrim(b.public_nickname), ''), nullif(btrim(b.customer_name), ''), 'Reserved')
        else 'Awaiting confirmation' end as label,
      b.status::text as booking_status
    from public.bookings b
    cross join lateral jsonb_array_elements(b.slots) s
    where b.date = p_date and b.booking_type = 'court' and b.status in ('pending', 'confirmed')
      and p_date between (now() at time zone 'Asia/Manila')::date - 30
        and (now() at time zone 'Asia/Manila')::date + 365
    union
    select b.court_number::integer, h::integer,
      case when b.status = 'confirmed'
        then coalesce(nullif(btrim(b.public_nickname), ''), nullif(btrim(b.customer_name), ''), 'Reserved')
        else 'Awaiting confirmation' end,
      b.status::text
    from public.bookings b
    cross join lateral generate_series(b.start_hour, b.end_hour::integer - 1) h
    where b.date = p_date and b.booking_type = 'court' and b.status in ('pending', 'confirmed')
      and jsonb_array_length(b.slots) = 0
      and p_date between (now() at time zone 'Asia/Manila')::date - 30
        and (now() at time zone 'Asia/Manila')::date + 365
  ),
  blocked_slots as (
    select distinct on (c, h)
      c as court, h as hour, blk.public_label as label, 'blocked'::text as booking_status
    from public.booking_blocks blk
    cross join generate_series(1, 3) c
    cross join lateral generate_series(blk.start_hour, blk.end_hour - 1) h
    where blk.date = p_date and blk.active = true
      and (blk.scope = 'all' or blk.scope = ('court_' || c::text))
      and p_date between (now() at time zone 'Asia/Manila')::date - 30
        and (now() at time zone 'Asia/Manila')::date + 365
      and not exists (select 1 from booked bk where bk.court = c and bk.hour = h)
    order by c, h, blk.created_at desc
  )
  select * from booked
  union all
  select * from blocked_slots;
$$;
revoke all on function public.court_board(date) from public;
grant execute on function public.court_board(date) to anon, authenticated;

-- Guest-compatible 3-minute payment holds (no Google sign-in required)
alter table public.booking_payment_holds alter column user_id drop not null;
alter table public.booking_payment_holds add column if not exists hold_token uuid;

drop function if exists public.reserve_payment_hold(date, text, jsonb, integer, numeric, integer, uuid);
create or replace function public.reserve_payment_hold(
  p_date date,
  p_type text,
  p_slots jsonb,
  p_start integer,
  p_end numeric,
  p_pax integer,
  p_hold_token uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  auth_uid uuid := auth.uid();
  owner_key uuid := coalesce(auth.uid(), p_hold_token, gen_random_uuid());
  item jsonb;
  c integer;
  h integer;
  used integer;
  hid uuid;
  deadline timestamptz;
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  perform pg_advisory_xact_lock(20261102, 4);
  if p_date is null or p_date < local_now::date or p_date > local_now::date + 365
     or p_type is null or p_type not in ('court', 'openplay') then
    raise exception 'BOOKING_INVALID';
  end if;
  cfg := public.booking_config_for_date(p_date);

  select id, expires_at into hid, deadline
  from public.booking_payment_holds
  where coalesce(hold_token, user_id) = owner_key
    and date = p_date and booking_type = p_type and slots = p_slots
    and start_hour = p_start and end_hour = p_end and pax = coalesce(p_pax, 0)
    and released_at is null and consumed_ref is null and expires_at > clock_timestamp()
  limit 1;
  if hid is not null then
    return jsonb_build_object('id', hid, 'hold_token', owner_key, 'expires_at', deadline, 'server_now', clock_timestamp());
  end if;

  if exists(
    select 1 from public.booking_payment_holds
    where coalesce(hold_token, user_id) = owner_key
      and released_at is null and consumed_ref is null and expires_at > clock_timestamp()
  ) then
    raise exception 'ACTIVE_HOLD_EXISTS: finish or release your current hold first';
  end if;

  if p_type = 'court' then
    if p_slots is null or jsonb_typeof(p_slots) <> 'array' or jsonb_array_length(p_slots) not between 1 and 100 then
      raise exception 'BOOKING_INVALID';
    end if;
    if (select count(distinct (s->>'court', s->>'hour')) from jsonb_array_elements(p_slots) s) <> jsonb_array_length(p_slots) then
      raise exception 'BOOKING_INVALID';
    end if;
    for item in select * from jsonb_array_elements(p_slots) loop
      if coalesce(item->>'court', '') !~ '^[0-9]+$' or coalesce(item->>'hour', '') !~ '^[0-9]+$' then
        raise exception 'BOOKING_INVALID';
      end if;
      c := (item->>'court')::integer;
      h := (item->>'hour')::integer;
      if c < 1 or c > (cfg->>'courts')::int
         or h < (cfg->>'court_open_hour')::numeric or h + 1 > (cfg->>'court_close_hour')::numeric
         or exists(select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours', '[]'::jsonb)) bh where bh::int = h)
         or public.is_slot_blocked_by_override(p_date, 'court', c, h)
         or (p_date = local_now::date and h <= extract(hour from local_now))
         or (coalesce((cfg->>'promo_active')::boolean, false) and c <> 1)
         or (coalesce((cfg->>'rental_courts_1_3')::boolean, false) and c = 2 and h >= (cfg->>'open_hour')::int and h < coalesce((cfg->>'close_hour')::numeric, 24))
         or (not coalesce((cfg->>'promo_active')::boolean, false) and not coalesce((cfg->>'rental_courts_1_3')::boolean, false) and c in (2, 3) and h >= (cfg->>'open_hour')::int and h < coalesce((cfg->>'close_hour')::numeric, 24))
      then
        raise exception 'BOOKING_INVALID';
      end if;
      if exists(select 1 from public.booking_slot_claims where date = p_date and court = c and hour = h) then
        raise exception 'SLOT_UNAVAILABLE';
      end if;
      if exists(
        select 1 from public.booking_payment_holds ph
        cross join lateral jsonb_array_elements(ph.slots) s
        where ph.date = p_date and ph.booking_type = 'court'
          and ph.released_at is null and ph.consumed_ref is null and ph.expires_at > clock_timestamp()
          and (s->>'court')::int = c and (s->>'hour')::int = h
      ) then
        raise exception 'TEMPORARILY_HELD';
      end if;
    end loop;
    if p_start is distinct from (select min((s->>'hour')::int) from jsonb_array_elements(p_slots) s)
       or p_end is distinct from (select max((s->>'hour')::int) + 1 from jsonb_array_elements(p_slots) s) then
      raise exception 'BOOKING_INVALID';
    end if;
  else
    if p_slots is distinct from '[]'::jsonb or p_pax is null or p_pax < 1 or p_pax > (cfg->>'openplay_capacity')::int
       or not exists(select 1 from jsonb_array_elements(cfg->'openplay_sessions') s where (s->>'start_hour')::int = p_start and (s->>'end_hour')::numeric = p_end)
       or exists(select 1 from generate_series(p_start, ceil(p_end)::int - 1) gs_h where public.is_slot_blocked_by_override(p_date, 'openplay', 2, gs_h))
       or (p_date = local_now::date and p_start <= extract(hour from local_now)) then
      raise exception 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax), 0) into used from public.bookings
      where date = p_date and booking_type = 'openplay' and start_hour = p_start and status <> 'cancelled';
    used := used + (
      select coalesce(sum(pax), 0) from public.booking_payment_holds
      where date = p_date and booking_type = 'openplay' and start_hour = p_start
        and expires_at > clock_timestamp() and consumed_ref is null and released_at is null
    ) + public.openplay_walkin_count(p_date);
    if used + p_pax > (cfg->>'openplay_capacity')::int then
      raise exception 'OPENPLAY_FULL_OR_HELD';
    end if;
  end if;

  deadline := clock_timestamp() + interval '3 minutes';
  insert into public.booking_payment_holds(user_id, hold_token, date, booking_type, slots, start_hour, end_hour, pax, expires_at)
  values (auth_uid, owner_key, p_date, p_type, p_slots, p_start, p_end, coalesce(p_pax, 0), deadline)
  returning id into hid;

  return jsonb_build_object('id', hid, 'hold_token', owner_key, 'expires_at', deadline, 'server_now', clock_timestamp());
end;
$$;
revoke all on function public.reserve_payment_hold(date, text, jsonb, integer, numeric, integer, uuid) from public;
grant execute on function public.reserve_payment_hold(date, text, jsonb, integer, numeric, integer, uuid) to anon, authenticated;

create or replace function public.reserve_payment_hold(
  p_date date,
  p_type text,
  p_slots jsonb,
  p_start integer,
  p_end numeric,
  p_pax integer
)
returns jsonb language sql security definer set search_path = '' as $$
  select public.reserve_payment_hold(p_date, p_type, p_slots, p_start, p_end, p_pax, null::uuid);
$$;
revoke all on function public.reserve_payment_hold(date, text, jsonb, integer, numeric, integer) from public;
grant execute on function public.reserve_payment_hold(date, text, jsonb, integer, numeric, integer) to anon, authenticated;

drop function if exists public.release_payment_hold(uuid, uuid);
create or replace function public.release_payment_hold(p_id uuid, p_hold_token uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(20261102, 4);
  update public.booking_payment_holds
  set released_at = clock_timestamp()
  where id = p_id and consumed_ref is null
    and (
      (auth.uid() is not null and user_id = auth.uid())
      or (p_hold_token is not null and hold_token = p_hold_token)
    );
end;
$$;
revoke all on function public.release_payment_hold(uuid, uuid) from public;
grant execute on function public.release_payment_hold(uuid, uuid) to anon, authenticated;

create or replace function public.release_payment_hold(p_id uuid)
returns void language sql security definer set search_path = '' as $$
  select public.release_payment_hold(p_id, null::uuid);
$$;
revoke all on function public.release_payment_hold(uuid) from public;
grant execute on function public.release_payment_hold(uuid) to anon, authenticated;

drop function if exists public.payment_hold_availability(date, uuid);
create or replace function public.payment_hold_availability(p_date date, p_hold_token uuid)
returns table(booking_type text, slots jsonb, start_hour integer, end_hour numeric, pax integer, expires_at timestamptz, is_own boolean)
language sql stable security definer set search_path = '' as $$
  select h.booking_type, h.slots, h.start_hour, h.end_hour, h.pax, h.expires_at,
    coalesce(
      (auth.uid() is not null and h.user_id = auth.uid())
      or (p_hold_token is not null and h.hold_token = p_hold_token),
      false
    ) as is_own
  from public.booking_payment_holds h
  where h.date = p_date
    and p_date between ((clock_timestamp() at time zone 'Asia/Manila')::date - 1)
      and ((clock_timestamp() at time zone 'Asia/Manila')::date + 365)
    and h.expires_at > clock_timestamp()
    and h.consumed_ref is null
    and h.released_at is null;
$$;
revoke all on function public.payment_hold_availability(date, uuid) from public;
grant execute on function public.payment_hold_availability(date, uuid) to anon, authenticated;

create or replace function public.payment_hold_availability(p_date date)
returns table(booking_type text, slots jsonb, start_hour integer, end_hour numeric, pax integer, expires_at timestamptz, is_own boolean)
language sql stable security definer set search_path = '' as $$
  select * from public.payment_hold_availability(p_date, null::uuid);
$$;
revoke all on function public.payment_hold_availability(date) from public;
grant execute on function public.payment_hold_availability(date) to anon, authenticated;

drop function if exists public.my_payment_hold(uuid);
create or replace function public.my_payment_hold(p_hold_token uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', id, 'hold_token', hold_token, 'expires_at', expires_at, 'server_now', clock_timestamp())
  from public.booking_payment_holds
  where (
    (auth.uid() is not null and user_id = auth.uid())
    or (p_hold_token is not null and hold_token = p_hold_token)
  )
    and consumed_ref is null and released_at is null
    and expires_at > clock_timestamp()
  order by created_at desc limit 1;
$$;
revoke all on function public.my_payment_hold(uuid) from public;
grant execute on function public.my_payment_hold(uuid) to anon, authenticated;

create or replace function public.my_payment_hold()
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.my_payment_hold(null::uuid);
$$;
revoke all on function public.my_payment_hold() from public;
grant execute on function public.my_payment_hold() to anon, authenticated;

create or replace function public.consume_payment_hold()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  h public.booking_payment_holds;
begin
  if coalesce(current_setting('dnd.admin_booking_override', true), '') = 'true' and NEW.payment_hold_id is null then
    return NEW;
  end if;
  if not coalesce((select (value #>> '{}')::boolean from public.settings where key = 'payment_holds_enabled'), false) then
    return NEW;
  end if;
  perform pg_advisory_xact_lock(20261102, 4);
  select * into h from public.booking_payment_holds where id = NEW.payment_hold_id for update;
  if h.id is null or h.expires_at <= clock_timestamp() or h.released_at is not null or h.consumed_ref is not null
     or (h.user_id is not null and NEW.booker_id is distinct from h.user_id) then
    raise exception 'HOLD_EXPIRED_OR_INVALID';
  end if;
  if NEW.date is distinct from h.date
     or NEW.booking_type is distinct from h.booking_type
     or NEW.slots is distinct from h.slots
     or NEW.start_hour is distinct from h.start_hour
     or NEW.end_hour is distinct from h.end_hour
     or (NEW.booking_type = 'openplay' and NEW.pax is distinct from h.pax) then
    raise exception 'HOLD_SELECTION_CHANGED';
  end if;
  update public.booking_payment_holds set consumed_ref = NEW.booking_ref where id = h.id;
  return NEW;
end;
$$;
revoke all on function public.consume_payment_hold() from public;

-- Update enforce_booking_safety for optional mobile and Admin booking override
create or replace function public.enforce_booking_safety()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  court int;
  hour int;
  n int;
  used int;
  units numeric;
  base numeric;
  paddles numeric;
  breakfast numeric;
  expected numeric;
  has_morning boolean := false;
  is_admin_edit boolean := coalesce(current_setting('dnd.admin_schedule_edit', true), '') = 'true';
  is_admin_override boolean := coalesce(current_setting('dnd.admin_booking_override', true), '') = 'true';
  local_now timestamp := clock_timestamp() at time zone 'Asia/Manila';
begin
  perform pg_advisory_xact_lock(20261102, 4);
  if TG_OP = 'DELETE' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    return OLD;
  end if;
  cfg := public.booking_config_for_date(NEW.date);

  if TG_OP = 'UPDATE' and NEW.status = 'cancelled' then
    if OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
      update public.booking_session_counts set players = players - OLD.pax
      where date = OLD.date and start_hour = OLD.start_hour;
    end if;
    delete from public.booking_slot_claims where booking_id = OLD.id;
    return NEW;
  end if;
  if TG_OP = 'UPDATE' and OLD.status <> 'cancelled'
     and (to_jsonb(NEW) - 'status') = (to_jsonb(OLD) - 'status') then
    return NEW;
  end if;

  NEW.customer_name := initcap(btrim(NEW.customer_name));
  NEW.mobile := coalesce(btrim(NEW.mobile), '');
  if NEW.public_nickname is not null then
    NEW.public_nickname := nullif(initcap(btrim(NEW.public_nickname)), '');
  end if;
  if NEW.customer_email is not null then
    NEW.customer_email := nullif(lower(btrim(NEW.customer_email)), '');
  end if;
  NEW.breakfast_qty := coalesce(NEW.breakfast_qty, 0);
  NEW.breakfast_amount := coalesce(NEW.breakfast_amount, 0);
  NEW.with_breakfast := NEW.breakfast_qty > 0;

  if TG_OP = 'INSERT' and not is_admin_override and NEW.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if TG_OP = 'INSERT' and is_admin_override and NEW.status not in ('pending', 'confirmed') then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if (not is_admin_override and NEW.date < local_now::date)
     or (is_admin_override and NEW.date < local_now::date - 7)
     or NEW.date > local_now::date + 365
     or length(trim(NEW.customer_name)) not between 2 and 120
     or (NEW.mobile <> '' and NEW.mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$')
     or coalesce(length(NEW.notes), 0) > 2000
     or NEW.paddle_qty not between 0 and 100
     or (not NEW.rent_paddle and NEW.paddle_qty <> 0)
     or (NEW.rent_paddle and NEW.paddle_qty < 1)
     or NEW.breakfast_qty not between 0 and 50 then
    raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
  end if;
  if not is_admin_override and NEW.payment_method = 'gcash' and (
    coalesce(NEW.gcash_ref, '') !~ '[0-9]{6}' or NEW.payment_proof_path is null
  ) then
    raise exception using errcode = 'P0001', message = 'PAYMENT_PROOF_REQUIRED';
  end if;

  if NEW.booking_type = 'court' then
    if jsonb_typeof(NEW.slots) <> 'array' or jsonb_array_length(NEW.slots) not between 1 and 100 then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    n := jsonb_array_length(NEW.slots);
    if (select count(distinct (s->>'court', s->>'hour')) from jsonb_array_elements(NEW.slots) s) <> n then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    for slot in select * from jsonb_array_elements(NEW.slots) loop
      if jsonb_typeof(slot->'court') <> 'number' or jsonb_typeof(slot->'hour') <> 'number'
         or (slot->>'court') !~ '^[0-9]+$' or (slot->>'hour') !~ '^[0-9]+$' then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
      court := (slot->>'court')::int;
      hour := (slot->>'hour')::int;
      if hour in (5, 6, 7) then has_morning := true; end if;
      if court is null or hour is null or court < 1 or court > (cfg->>'courts')::int
         or exists (select 1 from jsonb_array_elements_text(coalesce(cfg->'blocked_hours', '[]'::jsonb)) bh where bh::int = hour)
         or public.is_slot_blocked_by_override(NEW.date, 'court', court, hour)
         or ((coalesce((cfg->>'promo_active')::boolean, false) and court <> 1)
           or (coalesce((cfg->>'rental_courts_1_3')::boolean, false) and court = 2 and hour >= (cfg->>'open_hour')::int and hour < coalesce((cfg->>'close_hour')::numeric, 24))
           or (not coalesce((cfg->>'promo_active')::boolean, false) and not coalesce((cfg->>'rental_courts_1_3')::boolean, false) and court in (2, 3) and hour >= (cfg->>'open_hour')::int and hour < coalesce((cfg->>'close_hour')::numeric, 24)))
         or hour < (cfg->>'court_open_hour')::numeric or hour + 1 > (cfg->>'court_close_hour')::numeric
         or (not is_admin_edit and not is_admin_override and NEW.date = local_now::date and hour <= extract(hour from local_now)) then
        raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
      end if;
    end loop;
    if NEW.breakfast_qty > 0 and not has_morning and not is_admin_edit and not is_admin_override then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    NEW.court_number := (NEW.slots->0->>'court')::int;
    select min((s->>'hour')::int), max((s->>'hour')::int) + 1
      into NEW.start_hour, NEW.end_hour from jsonb_array_elements(NEW.slots) s;
    base := n * (cfg->>'court_rate')::numeric;
    units := n;
  else
    if NEW.breakfast_qty > 0 and not is_admin_edit and not is_admin_override then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    if NEW.pax is null or NEW.pax < 1 or NEW.pax > (cfg->>'openplay_capacity')::int
       or NEW.slots <> '[]'::jsonb or not exists (
         select 1 from jsonb_array_elements(cfg->'openplay_sessions') s
         where (s->>'start_hour')::int = NEW.start_hour and (s->>'end_hour')::numeric = NEW.end_hour
       )
       or exists (
         select 1 from generate_series(NEW.start_hour, ceil(NEW.end_hour)::int - 1) gs_h
         where public.is_slot_blocked_by_override(NEW.date, 'openplay', 2, gs_h)
       )
       or (not is_admin_edit and not is_admin_override and NEW.date = local_now::date and NEW.start_hour <= extract(hour from local_now)) then
      raise exception using errcode = 'P0001', message = 'BOOKING_INVALID';
    end if;
    select coalesce(sum(pax), 0) into used from public.bookings
      where date = NEW.date and booking_type = 'openplay' and start_hour = NEW.start_hour
      and status <> 'cancelled' and id <> NEW.id;
    used := used + public.openplay_walkin_count(NEW.date);
    if used + NEW.pax > (cfg->>'openplay_capacity')::int then
      raise exception using errcode = 'P0001', message = 'OPENPLAY_FULL';
    end if;
    NEW.court_number := null;
    base := NEW.pax * (cfg->>'openplay_rate')::numeric;
    units := NEW.end_hour - NEW.start_hour;
  end if;

  if not is_admin_edit and not is_admin_override then
    paddles := NEW.paddle_qty * (cfg->>'paddle_rate')::numeric
      * case when cfg->>'paddle_per' = 'hour' then units else 1 end;
    breakfast := NEW.breakfast_qty * coalesce((cfg->>'breakfast_rate')::numeric, 150);
    expected := base + paddles + breakfast;
    if base is null or paddles is null or breakfast is null or base < 0 or paddles < 0 or breakfast < 0 or expected <= 0
       or NEW.court_amount <> base or NEW.paddle_amount <> paddles or NEW.breakfast_amount <> breakfast or NEW.total_amount <> expected then
      raise exception using errcode = 'P0001', message = 'PRICE_CHANGED';
    end if;
  end if;

  if TG_OP = 'UPDATE' and OLD.booking_type = 'openplay' and OLD.status <> 'cancelled' then
    update public.booking_session_counts set players = players - OLD.pax
    where date = OLD.date and start_hour = OLD.start_hour;
  end if;
  delete from public.booking_slot_claims where booking_id = NEW.id;
  return NEW;
end;
$$;
revoke all on function public.enforce_booking_safety() from public;

-- Admin RPC: Book a player directly via Booking Override (Court Rental or Open Play)
create or replace function public.admin_create_player_booking(
  p_customer_name text,
  p_mobile text default '',
  p_date date default null,
  p_booking_type text default 'court',
  p_slots jsonb default '[]'::jsonb,
  p_pax integer default 2,
  p_rent_paddle boolean default false,
  p_paddle_qty integer default 0,
  p_with_breakfast boolean default false,
  p_breakfast_qty integer default 0,
  p_payment_mode text default 'counter',
  p_gcash_ref text default null,
  p_status text default 'confirmed',
  p_notes text default ''
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb;
  slot jsonb;
  v_court int;
  v_hour int;
  v_start int;
  v_end numeric;
  v_units numeric;
  v_court_amt numeric := 0;
  v_paddle_amt numeric := 0;
  v_breakfast_amt numeric := 0;
  v_total_amt numeric := 0;
  v_pay_method text;
  v_ref text;
  v_id uuid := gen_random_uuid();
  v_admin_email text;
  v_final_notes text;
  v_used int;
  v_mobile text := coalesce(btrim(p_mobile), '');
  local_today date := (clock_timestamp() at time zone 'Asia/Manila')::date;
begin
  if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
  if p_customer_name is null or char_length(btrim(p_customer_name)) not between 2 and 120 then
    raise exception 'INVALID_NAME';
  end if;
  if v_mobile <> '' and v_mobile !~ '^(09[0-9]{9}|[+]639[0-9]{9})$' then
    raise exception 'INVALID_MOBILE';
  end if;
  if p_date is null or p_date < local_today - 7 or p_date > local_today + 365 then
    raise exception 'INVALID_DATE';
  end if;
  if p_booking_type not in ('court', 'openplay') then
    raise exception 'INVALID_TYPE';
  end if;
  if p_payment_mode not in ('counter', 'gcash', 'free') then
    raise exception 'INVALID_PAYMENT_MODE';
  end if;
  if p_status not in ('confirmed', 'pending') then
    raise exception 'INVALID_STATUS';
  end if;

  perform pg_advisory_xact_lock(20261102, 4);
  cfg := public.booking_config_for_date(p_date);

  if p_booking_type = 'court' then
    if p_slots is null or jsonb_typeof(p_slots) <> 'array' or jsonb_array_length(p_slots) not between 1 and 24 then
      raise exception 'INVALID_SLOTS';
    end if;
    for slot in select * from jsonb_array_elements(p_slots) loop
      v_court := (slot->>'court')::int;
      v_hour := (slot->>'hour')::int;
      if public.is_slot_blocked_by_override(p_date, 'court', v_court, v_hour) then
        raise exception 'BLOCK_CONFLICT';
      end if;
      if exists (select 1 from public.booking_slot_claims where date = p_date and court = v_court and hour = v_hour) then
        raise exception 'SLOT_UNAVAILABLE';
      end if;
      if exists (
        select 1 from public.booking_payment_holds ph
        cross join lateral jsonb_array_elements(ph.slots) s
        where ph.date = p_date and ph.booking_type = 'court'
          and ph.released_at is null and ph.consumed_ref is null and ph.expires_at > clock_timestamp()
          and (s->>'court')::int = v_court and (s->>'hour')::int = v_hour
      ) then
        raise exception 'HOLD_CONFLICT';
      end if;
    end loop;
    select min((s->>'hour')::int), max((s->>'hour')::int) + 1
      into v_start, v_end from jsonb_array_elements(p_slots) s;
    v_units := jsonb_array_length(p_slots);
    v_court_amt := v_units * (cfg->>'court_rate')::numeric;
  else
    if jsonb_array_length(coalesce(cfg->'openplay_sessions', '[]'::jsonb)) = 0 then
      raise exception 'BLOCK_CONFLICT';
    end if;
    v_start := (cfg->'openplay_sessions'->0->>'start_hour')::int;
    v_end := (cfg->'openplay_sessions'->0->>'end_hour')::numeric;
    if p_pax is null or p_pax < 1 or p_pax > (cfg->>'openplay_capacity')::int then
      raise exception 'INVALID_PAX';
    end if;
    select coalesce(sum(pax), 0) into v_used from public.bookings
      where date = p_date and booking_type = 'openplay' and start_hour = v_start and status <> 'cancelled';
    v_used := v_used + (
      select coalesce(sum(pax), 0) from public.booking_payment_holds
      where date = p_date and booking_type = 'openplay' and start_hour = v_start
        and expires_at > clock_timestamp() and consumed_ref is null and released_at is null
    ) + public.openplay_walkin_count(p_date);
    if v_used + p_pax > (cfg->>'openplay_capacity')::int then
      raise exception 'OPENPLAY_FULL';
    end if;
    v_units := v_end - v_start;
    v_court_amt := p_pax * (cfg->>'openplay_rate')::numeric;
  end if;

  if coalesce(p_rent_paddle, false) and coalesce(p_paddle_qty, 0) > 0 then
    v_paddle_amt := p_paddle_qty * (cfg->>'paddle_rate')::numeric
      * case when cfg->>'paddle_per' = 'hour' then v_units else 1 end;
  end if;
  if coalesce(p_with_breakfast, false) and coalesce(p_breakfast_qty, 0) > 0 then
    v_breakfast_amt := p_breakfast_qty * coalesce((cfg->>'breakfast_rate')::numeric, 150);
  end if;

  if p_payment_mode = 'free' then
    v_court_amt := 0;
    v_paddle_amt := 0;
    v_breakfast_amt := 0;
    v_total_amt := 0;
    v_pay_method := 'counter';
  else
    v_total_amt := v_court_amt + v_paddle_amt + v_breakfast_amt;
    v_pay_method := p_payment_mode;
  end if;

  select email into v_admin_email from auth.users where id = auth.uid();
  v_final_notes := btrim(coalesce(p_notes, ''));
  v_final_notes := left(
    '[Admin Override' || case when p_payment_mode = 'free' then ' · Free/Comp' else '' end
    || coalesce(' by ' || v_admin_email, '') || ']'
    || case when v_final_notes <> '' then ' ' || v_final_notes else '' end,
    2000
  );

  v_ref := 'DND-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));

  perform set_config('dnd.admin_booking_override', 'true', true);

  insert into public.bookings(
    id, booking_ref, customer_name, public_nickname, customer_email, mobile,
    booking_type, date, court_number, start_hour, end_hour, slots, pax,
    rent_paddle, paddle_qty, with_breakfast, breakfast_qty,
    court_amount, paddle_amount, breakfast_amount, total_amount,
    payment_method, gcash_ref, status, notes, booker_id
  ) values (
    v_id, v_ref, initcap(btrim(p_customer_name)), null, null, v_mobile,
    p_booking_type, p_date,
    case when p_booking_type = 'court' then (p_slots->0->>'court')::int else null end,
    v_start, v_end,
    case when p_booking_type = 'court' then p_slots else '[]'::jsonb end,
    case when p_booking_type = 'openplay' then p_pax else nullif(coalesce(p_pax, 0), 0) end,
    coalesce(p_rent_paddle, false) and coalesce(p_paddle_qty, 0) > 0,
    case when coalesce(p_rent_paddle, false) then greatest(coalesce(p_paddle_qty, 0), 0) else 0 end,
    coalesce(p_with_breakfast, false) and coalesce(p_breakfast_qty, 0) > 0,
    case when coalesce(p_with_breakfast, false) then greatest(coalesce(p_breakfast_qty, 0), 0) else 0 end,
    v_court_amt, v_paddle_amt, v_breakfast_amt, v_total_amt,
    v_pay_method,
    case when v_pay_method = 'gcash' then nullif(btrim(coalesce(p_gcash_ref, '')), '') else null end,
    p_status, v_final_notes, auth.uid()
  );

  return jsonb_build_object(
    'id', v_id,
    'booking_ref', v_ref,
    'status', p_status,
    'total_amount', v_total_amt,
    'date', p_date,
    'booking_type', p_booking_type,
    'start_hour', v_start,
    'end_hour', v_end
  );
end;
$$;
revoke all on function public.admin_create_player_booking(text, text, date, text, jsonb, integer, boolean, integer, boolean, integer, text, text, text, text) from public, anon;
grant execute on function public.admin_create_player_booking(text, text, date, text, jsonb, integer, boolean, integer, boolean, integer, text, text, text, text) to authenticated;
