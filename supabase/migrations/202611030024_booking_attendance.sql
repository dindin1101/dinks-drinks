-- Attendance is independent of booking/payment status; never releases a slot.
create table if not exists public.booking_attendance_events (
 id uuid primary key default gen_random_uuid(),
 booking_id uuid not null references public.bookings(id),
 attendance text not null check(attendance in ('not_checked','checked_in','no_show')),
 reason text not null check(length(reason) between 5 and 380),
 marked_by uuid not null,
 marked_at timestamptz not null default clock_timestamp()
);
alter table public.booking_attendance_events enable row level security;
revoke all on public.booking_attendance_events from anon,authenticated;
grant select on public.booking_attendance_events to authenticated;
drop policy if exists "admins read attendance" on public.booking_attendance_events;
create policy "admins read attendance" on public.booking_attendance_events for select to authenticated using (public.is_dnd_admin());
create or replace function public.admin_mark_attendance(p_booking_id uuid,p_attendance text,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare b public.bookings; current_status text;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into b from public.bookings where id=p_booking_id for update;
 if b.id is null or b.status<>'confirmed' then raise exception 'CONFIRMED_BOOKING_REQUIRED'; end if;
 if p_attendance not in ('not_checked','checked_in','no_show') or p_attendance is null or p_reason is null or length(trim(p_reason)) not between 5 and 380 then raise exception 'INVALID_ATTENDANCE'; end if;
 if p_attendance='no_show' and (b.date+b.start_hour*interval '1 hour') > (clock_timestamp() at time zone 'Asia/Manila') then raise exception 'BOOKING_NOT_STARTED'; end if;
 select attendance into current_status from public.booking_attendance_events where booking_id=b.id order by marked_at desc,id desc limit 1;
 if coalesce(current_status,'not_checked')=p_attendance then raise exception 'ATTENDANCE_UNCHANGED'; end if;
 insert into public.booking_attendance_events(booking_id,attendance,reason,marked_by) values(b.id,p_attendance,trim(p_reason),auth.uid());
end; $$;
revoke all on function public.admin_mark_attendance(uuid,text,text) from public,anon;
grant execute on function public.admin_mark_attendance(uuid,text,text) to authenticated;
