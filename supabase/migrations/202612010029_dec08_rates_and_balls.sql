-- Regular rates & equipment pricing effective December 08, 2026:
-- Court rental: ₱200/court/hour (5:00 AM–12:00 AM midnight)
-- Open Play: ₱150/player/session (6:00 PM–11:00 PM)
-- Paddle rental: ₱80 each (with free practice ball)
-- Tournament ball for sale: ₱120 each at the counter
-- Existing bookings, payment amounts, receipt proofs and outbox records remain unchanged.
begin;

insert into public.settings(key, value) values
  ('court_rate', '200'::jsonb),
  ('openplay_rate', '150'::jsonb),
  ('paddle_rate', '80'::jsonb),
  ('ball_rate', '120'::jsonb),
  ('court_open_hour', '5'::jsonb),
  ('court_close_hour', '24'::jsonb),
  ('settings_rev', '3'::jsonb)
on conflict(key) do update set value = excluded.value;

commit;
