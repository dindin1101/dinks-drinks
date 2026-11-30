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
