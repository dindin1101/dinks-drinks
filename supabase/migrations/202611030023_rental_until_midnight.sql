-- Owner-approved rental extension: last slot 23:00–24:00, all play dates.
-- Open Play remains 18:00–23:00. Existing bookings and prices unchanged.
begin;
insert into public.settings(key,value) values
 ('court_close_hour','24'::jsonb),
 ('promo_close_hour','24'::jsonb)
on conflict(key) do update set value=excluded.value;
commit;
