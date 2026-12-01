insert into public.settings(key,value) values ('venue_reschedule_enabled','false'::jsonb) on conflict(key) do nothing;
-- One venue-initiated cycle per booking, with two separately bounded notification jobs.
create table if not exists public.booking_reschedules (
 id uuid primary key default gen_random_uuid(), booking_id uuid not null unique references public.bookings(id),
 customer_id uuid not null, reason text not null check(length(reason) between 5 and 380),
 state text not null default 'invited' check(state in ('invited','proposed','approved','declined')),
 original jsonb not null, proposal jsonb, invited_by uuid not null, invited_at timestamptz not null default clock_timestamp(),
 player_confirmed_at timestamptz, decided_by uuid, decided_at timestamptz, decision_reason text
);
create table if not exists public.reschedule_email_outbox (
 id uuid primary key default gen_random_uuid(), reschedule_id uuid not null references public.booking_reschedules(id),
 event text not null check(event in ('invitation','decision')), payload jsonb not null,
 state text not null default 'pending' check(state in ('pending','sending','sent','failed')),
 created_at timestamptz not null default clock_timestamp(), unique(reschedule_id,event)
);
alter table public.booking_reschedules enable row level security;
alter table public.reschedule_email_outbox enable row level security;
revoke all on public.booking_reschedules,public.reschedule_email_outbox from anon,authenticated;
grant select on public.booking_reschedules,public.reschedule_email_outbox to authenticated;
drop policy if exists "admins read reschedule notifications" on public.reschedule_email_outbox;
create policy "admins read reschedule notifications" on public.reschedule_email_outbox for select to authenticated using(public.is_dnd_admin());
drop policy if exists "admin reschedule history" on public.booking_reschedules;
create policy "admin reschedule history" on public.booking_reschedules for select to authenticated using(public.is_dnd_admin());

create or replace function public.queue_reschedule_email(p_id uuid,p_event text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; message text;
begin
 select * into r from public.booking_reschedules where id=p_id;
 select * into b from public.bookings where id=r.booking_id;
 message:=case when p_event='invitation' then 'The venue needs to coordinate a replacement schedule. Reason: '||r.reason||E'\nSign in with the same Google account you used to book: https://dinksndrinks.vercel.app/reschedule?id='||r.id::text||E'\nYour schedule has NOT changed. A proposal does not reserve a replacement slot. Do not send another payment.'
 else 'Reschedule decision: '||r.state||'. '||coalesce(r.decision_reason,'')||case when r.state='approved' then E'\nYour replacement schedule is now confirmed below.' else E'\nYour original booking has not been moved. Contact our team to coordinate.' end end;
 insert into public.reschedule_email_outbox(reschedule_id,event,payload) values(r.id,p_event,jsonb_build_object(
 'to',b.customer_email,'ref',b.booking_ref,'status',b.status,'type',b.booking_type,'payment',b.payment_method,
 'date',b.date,'start_hour',b.start_hour,'end_hour',b.end_hour,'slots',b.slots,'total',b.total_amount,
 'name',b.customer_name,'email_message',message,'kind',case when p_event='invitation' then 'reschedule_invitation' else 'reschedule_decision' end,
 'reschedule_url','https://dinksndrinks.vercel.app/reschedule?id='||r.id::text)) on conflict(reschedule_id,event) do nothing;
end; $$;
revoke all on function public.queue_reschedule_email(uuid,text) from public,anon,authenticated;

create or replace function public.admin_invite_reschedule(p_booking_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare b public.bookings; rid uuid;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 if not coalesce((select (value #>> '{}')::boolean from public.settings where key='venue_reschedule_enabled'),false) then raise exception 'RESCHEDULE_ROLLOUT_NOT_ENABLED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into b from public.bookings where id=p_booking_id for update;
 if b.id is null or b.status<>'confirmed' or b.booker_id is null or b.customer_email is null then raise exception 'CONFIRMED_GOOGLE_BOOKING_REQUIRED'; end if;
 if p_reason is null or length(trim(p_reason)) not between 5 and 380 then raise exception 'REASON_REQUIRED'; end if;
 select id into rid from public.booking_reschedules where booking_id=b.id;
 if rid is not null then return rid; end if;
 insert into public.booking_reschedules(booking_id,customer_id,reason,original,invited_by)
 values(b.id,b.booker_id,trim(p_reason),jsonb_build_object('date',b.date,'slots',b.slots,'start_hour',b.start_hour,'end_hour',b.end_hour,'pax',b.pax,'total',b.total_amount,'court_amount',b.court_amount,'paddle_amount',b.paddle_amount),auth.uid()) returning id into rid;
 perform public.queue_reschedule_email(rid,'invitation'); return rid;
end; $$;

create or replace function public.my_reschedule(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings;
begin
 select * into r from public.booking_reschedules where id=p_id and customer_id=auth.uid();
 if r.id is null or not coalesce(auth.jwt()->'app_metadata'->>'provider'='google',false) then raise exception 'BOOKING_ACCOUNT_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id;
 return jsonb_build_object('id',r.id,'ref',b.booking_ref,'type',b.booking_type,'pax',b.pax,'state',r.state,'reason',r.reason,'original',r.original,'proposal',r.proposal,'decision_reason',r.decision_reason,'current_status',b.status,'current_date',b.date,'current_slots',b.slots);
end; $$;

create or replace function public.propose_reschedule(p_id uuid,p_date date,p_court integer,p_start integer)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; cfg jsonb; n integer; proposed_slots jsonb; finish numeric; base numeric; paddles numeric;
begin
 perform pg_advisory_xact_lock(20261102,4);
 perform public.my_reschedule(p_id);
 select * into r from public.booking_reschedules where id=p_id for update;
 select * into b from public.bookings where id=r.booking_id for update;
 if r.state<>'invited' or b.status<>'confirmed' then raise exception 'INVITATION_NOT_OPEN'; end if;
 if p_date is null or p_date<(clock_timestamp() at time zone 'Asia/Manila')::date or p_date>(clock_timestamp() at time zone 'Asia/Manila')::date+365 then raise exception 'INVALID_DATE'; end if;
 cfg:=public.booking_config_for_date(p_date);
 if b.booking_type='court' then
  n:=jsonb_array_length(b.slots);
  if n<1 or p_court is null or p_court<1 or p_court>(cfg->>'courts')::int or p_court=2 or (coalesce((cfg->>'promo_active')::boolean,false) and p_court<>1) or p_start is null or p_start<(cfg->>'court_open_hour')::int or p_start+n>(cfg->>'court_close_hour')::int then raise exception 'INVALID_SELECTION'; end if;
  select jsonb_agg(jsonb_build_object('court',p_court,'hour',h)) into proposed_slots from generate_series(p_start,p_start+n-1) h;
  finish:=p_start+n;base:=n*(cfg->>'court_rate')::numeric;
 else
  proposed_slots:='[]'::jsonb;
  p_start:=(cfg->'openplay_sessions'->0->>'start_hour')::int;
  finish:=(cfg->'openplay_sessions'->0->>'end_hour')::numeric;
  base:=b.pax*(cfg->>'openplay_rate')::numeric;
 end if;
 if p_date=(clock_timestamp() at time zone 'Asia/Manila')::date and p_start<=extract(hour from clock_timestamp() at time zone 'Asia/Manila') then raise exception 'INVALID_SELECTION'; end if;
 paddles:=b.paddle_qty*(cfg->>'paddle_rate')::numeric*case when cfg->>'paddle_per'='hour' then case when b.booking_type='court' then n else finish-p_start end else 1 end;
 -- Preserve verified payment and revenue; do not silently reprice or charge the customer.
 if base is distinct from b.court_amount or paddles is distinct from b.paddle_amount then raise exception 'RATE_DIFFERENCE_CONTACT_TEAM'; end if;
 if p_date=b.date and proposed_slots=b.slots and p_start=b.start_hour and finish=b.end_hour then raise exception 'CHOOSE_DIFFERENT_SCHEDULE'; end if;
 if b.booking_type='court' then
  if exists(select 1 from public.booking_slot_claims c cross join lateral jsonb_array_elements(proposed_slots) s where c.date=p_date and c.booking_id<>b.id and c.court=(s->>'court')::int and c.hour=(s->>'hour')::int) then raise exception 'SLOT_UNAVAILABLE'; end if;
  if exists(select 1 from public.booking_payment_holds h cross join lateral jsonb_array_elements(h.slots) hs cross join lateral jsonb_array_elements(proposed_slots) ps where h.date=p_date and h.booking_type='court' and h.expires_at>clock_timestamp() and h.released_at is null and h.consumed_ref is null and hs=ps) then raise exception 'SLOT_TEMPORARILY_HELD'; end if;
 else
  if b.pax+(select coalesce(sum(pax),0) from public.bookings where date=p_date and booking_type='openplay' and start_hour=p_start and status<>'cancelled' and id<>b.id)+(select coalesce(sum(pax),0) from public.booking_payment_holds where date=p_date and booking_type='openplay' and start_hour=p_start and expires_at>clock_timestamp() and released_at is null and consumed_ref is null)>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
 end if;
 update public.booking_reschedules set proposal=jsonb_build_object('date',p_date,'slots',proposed_slots,'start_hour',p_start,'end_hour',finish),state='proposed',player_confirmed_at=clock_timestamp() where id=p_id;
end; $$;

create or replace function public.admin_decide_reschedule(p_id uuid,p_approve boolean,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.booking_reschedules; b public.bookings; target_date date; target_slots jsonb; target_start integer; target_end numeric; held integer; cfg jsonb;
begin
 if not public.is_dnd_admin() then raise exception 'ADMIN_REQUIRED'; end if;
 if p_reason is null or length(trim(p_reason)) not between 5 and 380 or p_approve is null then raise exception 'REASON_REQUIRED'; end if;
 perform pg_advisory_xact_lock(20261102,4);
 select * into r from public.booking_reschedules where id=p_id for update;
 if r.id is null or r.state<>'proposed' or r.player_confirmed_at is null then raise exception 'PLAYER_CONFIRMATION_REQUIRED'; end if;
 select * into b from public.bookings where id=r.booking_id for update;
 if b.status<>'confirmed' or b.booker_id is distinct from r.customer_id or b.pax is distinct from (r.original->>'pax')::int or b.date::text<>r.original->>'date' or b.slots<>r.original->'slots' or b.start_hour<>(r.original->>'start_hour')::int or b.end_hour<>(r.original->>'end_hour')::numeric or b.total_amount<>(r.original->>'total')::numeric then raise exception 'ORIGINAL_BOOKING_CHANGED'; end if;
 if p_approve then
  target_date:=(r.proposal->>'date')::date;target_slots:=r.proposal->'slots';target_start:=(r.proposal->>'start_hour')::int;target_end:=(r.proposal->>'end_hour')::numeric;
  if b.booking_type='court' then
   if exists(select 1 from public.booking_payment_holds h cross join lateral jsonb_array_elements(h.slots) hs cross join lateral jsonb_array_elements(target_slots) ts where h.date=target_date and h.booking_type='court' and h.expires_at>clock_timestamp() and h.released_at is null and h.consumed_ref is null and hs=ts) then raise exception 'SLOT_TEMPORARILY_HELD'; end if;
  else
   cfg:=public.booking_config_for_date(target_date);
   select coalesce(sum(pax),0) into held from public.booking_payment_holds where date=target_date and booking_type='openplay' and start_hour=target_start and expires_at>clock_timestamp() and released_at is null and consumed_ref is null;
   if held+b.pax+(select coalesce(sum(pax),0) from public.bookings where date=target_date and booking_type='openplay' and start_hour=target_start and status<>'cancelled' and id<>b.id)>(cfg->>'openplay_capacity')::int then raise exception 'OPENPLAY_FULL_OR_HELD'; end if;
  end if;
  -- Existing booking safety/claims triggers revalidate date, court, prices and conflicts atomically.
  update public.bookings set date=target_date,slots=target_slots,start_hour=target_start,end_hour=target_end where id=b.id;
 end if;
 update public.booking_reschedules set state=case when p_approve then 'approved' else 'declined' end,decided_by=auth.uid(),decided_at=clock_timestamp(),decision_reason=trim(p_reason) where id=p_id;
 perform public.queue_reschedule_email(p_id,'decision');
end; $$;

revoke all on function public.admin_invite_reschedule(uuid,text),public.my_reschedule(uuid),public.propose_reschedule(uuid,date,integer,integer),public.admin_decide_reschedule(uuid,boolean,text) from public,anon;
grant execute on function public.admin_invite_reschedule(uuid,text),public.my_reschedule(uuid),public.propose_reschedule(uuid,date,integer,integer),public.admin_decide_reschedule(uuid,boolean,text) to authenticated;
-- Only the server-side service_role can lease/read/finish notification jobs.
grant all on public.reschedule_email_outbox to service_role;
create or replace function public.claim_reschedule_emails()
returns setof public.reschedule_email_outbox language sql security definer set search_path='' as $$
 update public.reschedule_email_outbox set state='sending' where id in (
 select id from public.reschedule_email_outbox where state='pending' order by created_at for update skip locked limit 5
 ) returning *;
$$;
revoke all on function public.claim_reschedule_emails() from public,anon,authenticated;
grant execute on function public.claim_reschedule_emails() to service_role;
