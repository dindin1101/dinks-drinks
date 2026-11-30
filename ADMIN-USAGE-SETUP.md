# Admin usage estimates

After the already-applied complete SQL bundle, run ONLY `supabase/updates/20261103_admin_usage.sql` to enable the dashboard meter. The separate December8 court update is still needed for the court allocation decision; this usage update does not apply it. Do not rerun the complete bundle to install this feature.

Deploy the matching dashboard HTML, CSS and admin-usage.js. Approved Google admins see File storage and Database usage bars. Usage loads once on dashboard entry and on Refresh; this is NOT a background monitoring service, email alert, upload quota reservation or automatic upgrade/deletion. Warnings appear at80%, urgent at90% of the displayed reference. Failure displays unavailable, not0%.

Storage sums metadata.size for all current Storage objects in this project. Files missing a recognized size are counted separately and trigger an underestimate warning. Database uses pg_database_size, which includes physical overhead and is not a precise billable/quota metric. Storage object metadata may lag; there is no bandwidth, cached egress, Edge quota, other project or organization-wide usage monitoring. Supabase Usage is authoritative.

Free-plan comparison is explicitly fixed to1,000,000,000 file bytes and500,000,000 database bytes. After upgrading, these remain FREE-PLAN REFERENCE bars, not the new plan's actual limits; update the reference implementation or use Supabase Usage. No guarantee about enforcement thresholds is made. The RPC is admin-checked and grants no anonymous access; it returns aggregate counts only. No credentials go into browser code.
