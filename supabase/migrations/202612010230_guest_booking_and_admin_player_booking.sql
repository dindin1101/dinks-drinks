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
