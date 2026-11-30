-- COMPLETE EXISTING-SITE UPDATE: 006-011,013-016. Obsolete012 excluded.
-- Requires existing booking/email setup through005. NOT for a blank database.
-- Back up first. Each section is transactional; stop on ANY error.
-- No bookings deleted; rate/hour settings intentionally change to approved values.
-- Existing totals/proofs/email history are preserved. No Drive integration.

-- SOURCE: supabase/updates/20261103_existing_site_update.sql
-- Dinks & Drinks: one-time existing-site update (006 through 009).
-- Paste this ENTIRE file into a NEW Supabase SQL Editor query and Run.
-- Requires the existing booking/email setup (migration005). Not the whole schema.
-- No bookings are deleted. Existing custom settings are preserved.
-- Excess old pending email jobs after two per booking are stopped, not deleted.
-- Full names/contact/payment data are NEVER included in the public court board.
begin;
do $$
begin
  if to_regclass('public.booking_email_outbox') is null then
    raise exception 'Existing email setup (migration005) is required. No changes applied.';
  end if;
end;
$$;

-- ===== 202611030006_editable_email_messages.sql =====
-- Editable plain-text email messages. Preserves existing owner settings and queued emails.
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

-- ===== 202611030007_public_court_board.sql =====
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

-- ===== 202611030008_add_approved_admin.sql =====
-- Add owner-approved Google admin without granting access to arbitrary signups.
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

-- ===== 202611030009_limit_booking_emails.sql =====
-- At most two queued notification jobs per booking reference. Never delete the
-- outbox history to reset this limit. Existing delivered mail cannot be recalled.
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


-- SOURCE: supabase/updates/20261103_rates_and_promo.sql
begin;
-- Latest existing-site rollout:010+011+013+014+015 (skip obsolete012).

-- 202611030010_court_rates_and_hours.sql
-- Owner-requested rates and court allocation. Apply before website/Edge update.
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


-- 202611030011_soft_opening_promo.sql
-- December 1-7, 2026 soft-opening promo, selected by PLAY DATE, not payment date.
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


-- 202611030013_two_promo_courts.sql
-- Supersedes migration012's single-court proposal: TWO courts are ready.
-- Promo Court1 rental16-23 full hours, Court2 Open Play18-22; Court3 unavailable.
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


-- 202611030014_openplay_until_1130.sql
-- Open Play on Court2 ends23:30. Start remains18:00 pending owner instruction.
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


-- Final owner decision: whole-hour closing at 11 PM.
insert into public.settings(key,value) values
 ('close_hour','23'::jsonb),
 ('promo_close_hour','23'::jsonb),
 ('openplay_sessions','[{"id":"openplay","label":"Open Play","start_hour":18,"end_hour":23}]'::jsonb)
on conflict(key) do update set value=excluded.value;

commit;


-- SOURCE: supabase/updates/20261103_cancellation_reason.sql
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


