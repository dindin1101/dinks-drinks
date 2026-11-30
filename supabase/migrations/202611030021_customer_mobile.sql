-- New/edited customer mobiles: exactly 11 digits starting09.
-- Historical rows are not rewritten; status-only admin decisions still work.
begin;
create or replace function public.validate_customer_mobile()
returns trigger language plpgsql set search_path='' as $$
begin
 if TG_OP='UPDATE' then
   if NEW.mobile is not distinct from OLD.mobile then return NEW; end if;
 end if;
 if NEW.mobile is null or NEW.mobile !~ '^09[0-9]{9}$' then
   raise exception 'Mobile number must be 11 digits starting with09' using errcode='22023';
 end if;
 return NEW;
end;
$$;
drop trigger if exists validate_customer_mobile on public.bookings;
create trigger validate_customer_mobile before insert or update of mobile on public.bookings
 for each row execute function public.validate_customer_mobile();
commit;
