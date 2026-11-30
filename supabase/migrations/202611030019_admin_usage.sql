-- Admin-only usage estimates. No file names, receipt paths or customer data returned.
begin;
create or replace function public.admin_usage_estimate()
returns jsonb language plpgsql security definer set search_path='' as $$
declare storage_bytes bigint; db_bytes bigint;
begin
 if not public.is_dnd_admin() then
   raise exception 'Admin access required' using errcode='42501';
 end if;
 -- All active Storage objects in this project, not just payment receipts.
 select coalesce(sum(case when metadata->>'size' ~ '^[0-9]{1,18}$'
   then (metadata->>'size')::bigint else 0 end),0)::bigint
 into storage_bytes from storage.objects;
 db_bytes := pg_database_size(current_database());
 return jsonb_build_object('storage_bytes',storage_bytes,'database_bytes',db_bytes,
   'storage_missing_sizes',(select count(*) from storage.objects
     where coalesce(metadata->>'size','') !~ '^[0-9]{1,18}$'),
   'checked_at',clock_timestamp());
end;
$$;
revoke all on function public.admin_usage_estimate() from public,anon;
grant execute on function public.admin_usage_estimate() to authenticated;
commit;
