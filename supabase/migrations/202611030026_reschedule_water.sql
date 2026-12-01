-- One bottle per approved venue-rescheduled booking, not per player.
create table if not exists public.reschedule_water_events (
 id uuid primary key default gen_random_uuid(), reschedule_id uuid not null references public.booking_reschedules(id),
 given boolean not null, reason text not null check(length(reason) between 5 and 380),
 marked_by uuid not null, marked_at timestamptz not null default clock_timestamp()
);
alter table public.reschedule_water_events enable row level security;
revoke all on public.reschedule_water_events from anon,authenticated;
grant select on public.reschedule_water_events to authenticated;
drop policy if exists "admins read water history" on public.reschedule_water_events;
create policy "admins read water history" on public.reschedule_water_events for select to authenticated using(public.is_dnd_admin());
create or replace function public.admin_mark_reschedule_water(p_id uuid,p_given boolean,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; last_given boolean; attendance_status text;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 if p_given is null or p_reason is null or length(trim(p_reason)) not between 5 and 380 then raise exception 'REASON_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into r from public.booking_reschedules where id=p_id for update;
 if r.id is null or r.state<>'approved' then raise exception 'APPROVED_RESCHEDULE_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id for update;
 select given into last_given from public.reschedule_water_events where reschedule_id=p_id order by marked_at desc,id desc limit 1;
 if coalesce(last_given,false)=p_given then raise exception 'WATER_ALREADY_RECORDED'; end if;
 if p_given then
  if b.status<>'confirmed' or b.date<>(clock_timestamp() at time zone 'Asia/Manila')::date then raise exception 'REPLACEMENT_SESSION_TODAY_REQUIRED'; end if;
  select attendance into attendance_status from public.booking_attendance_events where booking_id=b.id order by marked_at desc,id desc limit 1;
  if attendance_status is distinct from 'checked_in' then raise exception 'CHECK_IN_FIRST'; end if;
 end if;
 insert into public.reschedule_water_events(reschedule_id,given,reason,marked_by) values(p_id,p_given,trim(p_reason),auth.uid());
end; $$;
revoke all on function public.admin_mark_reschedule_water(uuid,boolean,text) from public,anon;
grant execute on function public.admin_mark_reschedule_water(uuid,boolean,text) to authenticated;

create or replace function public.queue_reschedule_email(p_id uuid,p_event text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; message text;
begin
 select * into r from public.booking_reschedules where id=p_id;
 select * into b from public.bookings where id=r.booking_id;
 message:=case when p_event='invitation' then 'We sincerely apologize. Due to a venue-side issue or unforeseen circumstance, we are unable to accommodate your original schedule. We understand you set aside time for your game and are sorry for the inconvenience. Reason: '||r.reason||E'\nSign in with the same Google account you used to book: https://dinksndrinks.vercel.app/reschedule?id='||r.id::text||E'\nWe will not move your booking without your confirmation. Please choose a replacement schedule using the link above. No additional rescheduling payment is required. Your schedule has NOT changed. A proposal does not reserve a replacement slot. As a small gesture of apology, one complimentary bottle of water is available per booking when you attend your approved replacement session. Show your booking reference to our staff. Do not send another payment.'
 else 'Reschedule decision: '||r.state||'. '||coalesce(r.decision_reason,'')||case when r.state='approved' then E'\nYour replacement schedule is now confirmed below. We apologize again for the inconvenience. One complimentary bottle of water is available for this booking at your approved replacement session. Please show your booking reference to our staff. No additional rescheduling payment is required.' else E'\nYour original booking has not been moved. Contact our team to coordinate.' end end;
 insert into public.reschedule_email_outbox(reschedule_id,event,payload) values(r.id,p_event,jsonb_build_object(
 'to',b.customer_email,'ref',b.booking_ref,'status',b.status,'type',b.booking_type,'payment',b.payment_method,
 'date',b.date,'start_hour',b.start_hour,'end_hour',b.end_hour,'slots',b.slots,'total',b.total_amount,
 'name',b.customer_name,'email_message',message,'kind',case when p_event='invitation' then 'reschedule_invitation' else 'reschedule_decision' end,
 'reschedule_url','https://dinksndrinks.vercel.app/reschedule?id='||r.id::text)) on conflict(reschedule_id,event) do nothing;
end; $$;
revoke all on function public.queue_reschedule_email(uuid,text) from public,anon,authenticated;


create or replace function public.my_reschedule(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings;
begin
 select * into r from public.booking_reschedules where id=p_id and customer_id=auth.uid();
 if r.id is null or not coalesce(auth.jwt()->'app_metadata'->>'provider'='google',false) then raise exception 'BOOKING_ACCOUNT_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id;
 return jsonb_build_object('id',r.id,'ref',b.booking_ref,'type',b.booking_type,'pax',b.pax,'state',r.state,'reason',r.reason,'original',r.original,'proposal',r.proposal,'decision_reason',r.decision_reason,'current_status',b.status,'current_date',b.date,'current_slots',b.slots,'water_offer',r.state='approved','water_given',coalesce((select given from public.reschedule_water_events where reschedule_id=r.id order by marked_at desc,id desc limit 1),false));
end; $$;

