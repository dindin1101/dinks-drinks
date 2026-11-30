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
