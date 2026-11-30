-- Owner chose 11:00 PM, replacing the earlier 11:30 PM proposal.
-- Preserve existing reservations and totals; only new booking settings change.
begin;
insert into public.settings(key,value) values
 ('close_hour','23'::jsonb),
 ('promo_close_hour','23'::jsonb),
 ('openplay_sessions','[{"id":"openplay","label":"Open Play","start_hour":18,"end_hour":23}]'::jsonb)
on conflict(key) do update set value=excluded.value;
commit;
