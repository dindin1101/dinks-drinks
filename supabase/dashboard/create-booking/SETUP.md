> Latest rollout: see PAYMENT-HOLD-ROLLOUT.md. New bookings now require a server-issued 3-minute payment hold; deploy pending SQL, function and frontend together. Earlier no-hold notes below are historical.

# Dashboard: one-file create-booking

The adjacent index.ts is COMPLETE: endpoint plus email helper. Copy the ENTIRE file into the existing Supabase Edge Function create-booking / index.ts. No file2.ts or import edits are required. Existing file2.ts can remain unused. Do not paste this Markdown file into the editor.

Deploy updates, then verify JWT is OFF for create-booking. Preserve existing secrets: SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are platform server-side configuration; BOOKING_ORIGIN must be https://dinksndrinks.vercel.app. Keep existing BOOKING_EMAIL_SECRET and BOOKING_EMAIL_URL unchanged. Never put secret values in chat or website JS. Honeypot only; no CAPTCHA keys required.

This standalone copy is generated from supabase/functions/create-booking/index.ts and _shared/booking-email.ts. The repository's standard deployment files retain their usual shared import. Regenerate the Dashboard copy whenever those files change.

The owner already ran the complete existing-site SQL successfully. Do NOT rerun that bundle for the new court-readiness decision. Run only supabase/updates/20261103_three_courts_dec8.sql next: two ready courts Dec1–7, three from Dec8 by play date. From Dec8, Courts1/3 are rentals and Court2 only is Open Play (no Court2 rental). This requires matching website changes before the grid displays the third court as ready.

Receipts: private Supabase Storage bucket payment-proofs, with the matching path in bookings.payment_proof_path. Admins use 60-second signed URLs. No Drive integration. A successful deployment alone does not prove live receipt upload/view works. Check a real saved GCash booking's path and exact matching Storage object. Older counter bookings have no receipt. If the new private image preview fails, check admin login/approved email and object existence; do not make the bucket public. Customer payment date/time fields remain unimplemented.

After create-booking is deployed, update and redeploy the existing Apps Script web app with integrations/google-apps-script/Code.gs for the logo email design. SQL and Edge deployment do not redeploy Apps Script.
