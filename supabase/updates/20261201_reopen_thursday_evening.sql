-- Incremental update for live Supabase SQL Editor:
-- Reopens every Thursday 6:00–8:00 PM across court rentals and restores Thursday Open Play to 6:00–11:00 PM (18:00–23:00).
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
