-- PENDING ONLY: AFTER the complete existing-site update the owner already ran.
-- Updates017-022. Do NOT rerun the complete bundle.
-- Coordinate a maintenance window: this enables mandatory holds for new bookings.
-- Deploy matching Google customer frontend + create-booking after this succeeds.
-- Each section has its own transaction; stop on any error.
-- Existing bookings/payments/receipts are not deleted or repriced.

-- SOURCE: 20261103_three_courts_dec8.sql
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


-- SOURCE: 20261103_admin_usage.sql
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


-- SOURCE: 20261103_payment_reported_time.sql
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


-- SOURCE: 20261103_customer_mobile.sql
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


-- SOURCE: 20261103_three_minute_payment_holds.sql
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


