begin;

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

commit;
