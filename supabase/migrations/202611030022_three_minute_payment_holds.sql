-- Apply after pending incremental court/auth/payment updates. Existing rows retained.
begin;
insert into public.settings(key,value) values ('court_close_hour','23'::jsonb),('promo_close_hour','23'::jsonb),('payment_holds_enabled','true'::jsonb)
on conflict(key) do update set value=excluded.value;
create table if not exists public.booking_payment_holds(
 id uuid primary key default gen_random_uuid(), user_id uuid not null,
 date date not null, booking_type text not null check(booking_type in ('court','openplay')),
 slots jsonb not null, start_hour integer not null, end_hour numeric not null,
 pax integer not null default 0, expires_at timestamptz not null,
 created_at timestamptz not null default clock_timestamp(), consumed_ref text, released_at timestamptz
);
create index if not exists booking_payment_holds_active on public.booking_payment_holds(date,expires_at);
alter table public.booking_payment_holds enable row level security;
revoke all on public.booking_payment_holds from anon,authenticated;
alter table public.bookings add column if not exists payment_hold_id uuid;
alter table public.bookings add column if not exists booker_id uuid;
create or replace function public.reserve_payment_hold(p_date date,p_type text,p_slots jsonb,p_start integer,p_end numeric,p_pax integer)
returns jsonb language plpgsql security definer set search_path='' as $$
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
create or replace function public.release_payment_hold(p_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'SIGN_IN_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 update public.booking_payment_holds set released_at=clock_timestamp() where id=p_id and user_id=auth.uid() and consumed_ref is null;
end;
$$;
drop function if exists public.payment_hold_availability(date);
create or replace function public.payment_hold_availability(p_date date)
returns table(booking_type text,slots jsonb,start_hour integer,end_hour numeric,pax integer,expires_at timestamptz,is_own boolean)
language sql stable security definer set search_path='' as $$
 select h.booking_type,h.slots,h.start_hour,h.end_hour,h.pax,h.expires_at,(h.user_id=auth.uid()) from public.booking_payment_holds h
 where auth.uid() is not null and h.date=p_date and h.expires_at>clock_timestamp() and h.consumed_ref is null and h.released_at is null;
$$;
create or replace function public.my_payment_hold()
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',id,'expires_at',expires_at,'server_now',clock_timestamp())
 from public.booking_payment_holds where user_id=auth.uid() and consumed_ref is null and released_at is null
 and expires_at>clock_timestamp() order by created_at desc limit 1;
$$;
revoke all on function public.my_payment_hold() from public,anon;
grant execute on function public.my_payment_hold() to authenticated;
create or replace function public.consume_payment_hold()
returns trigger language plpgsql security definer set search_path='' as $$
declare h public.booking_payment_holds;
begin
 if not coalesce((select (value #>> '{}')::boolean from public.settings where key='payment_holds_enabled'),false) then return NEW; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into h from public.booking_payment_holds where id=NEW.payment_hold_id for update;
 if h.id is null or NEW.booker_id is distinct from h.user_id or h.expires_at<=clock_timestamp() or h.released_at is not null or h.consumed_ref is not null then raise exception 'HOLD_EXPIRED_OR_INVALID'; end if;
 if NEW.date is distinct from h.date or NEW.booking_type is distinct from h.booking_type or NEW.slots is distinct from h.slots or NEW.start_hour is distinct from h.start_hour or NEW.end_hour is distinct from h.end_hour or (NEW.booking_type='openplay' and NEW.pax is distinct from h.pax) then raise exception 'HOLD_SELECTION_CHANGED'; end if;
 update public.booking_payment_holds set consumed_ref=NEW.booking_ref where id=h.id;
 return NEW;
end;
$$;
drop trigger if exists a_consume_payment_hold on public.bookings;
create trigger a_consume_payment_hold before insert on public.bookings for each row execute function public.consume_payment_hold();
revoke all on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer) from public,anon;
revoke all on function public.release_payment_hold(uuid) from public,anon;
revoke all on function public.payment_hold_availability(date) from public,anon;
revoke all on function public.consume_payment_hold() from public;
grant execute on function public.reserve_payment_hold(date,text,jsonb,integer,numeric,integer),public.release_payment_hold(uuid),public.payment_hold_availability(date) to authenticated;
commit;
