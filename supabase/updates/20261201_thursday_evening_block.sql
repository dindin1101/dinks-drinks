-- Incremental update for live Supabase SQL Editor:
-- Blocks every Thursday 6:00–8:00 PM across court rentals (18:00–20:00) and shifts Thursday Open Play to 8:00–11:00 PM (20:00–23:00) at existing session rates.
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
