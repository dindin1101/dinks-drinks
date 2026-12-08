begin;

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

commit;
