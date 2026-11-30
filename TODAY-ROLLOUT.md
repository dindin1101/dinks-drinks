# Complete existing-site rollout

This is for the existing Dinks & Drinks production database, which already has bookings and the email setup through migration005. It is not a new database or a copy/export of production data. No live SQL/deployment has been performed by the agent.

## 1. Database — do this first

1. Back up/export the existing database before running updates.
2. Open your existing Supabase project → SQL Editor → New query.
3. Copy the ENTIRE contents of `supabase/updates/20261103_complete_existing_site_update.sql` and Run.
4. Stop if any section returns an error; send the error text (no secrets). Do not cancel bookings or edit constraints to force success. Earlier sections may already have committed; the combined file is tested for reapplication.
5. Do not run schema.sql or migration012. This file already contains updates006–011 and013–016 in order; no need to run the three smaller update files separately.

Intentional setting changes: regular rental250/hour, Open Play150/person, paddle80, ball purchase50 counter-only; two ready courts; Dec1–7,2026 rental150/hour and Open Play100/person, venue16–23; Open Play18–23 on promo and regular dates. Existing booking totals/times/proofs and outbox history are retained. Custom unrelated settings are preserved. Court3 remains unavailable until staff marks ready.

Database safeguards can stop the update if existing future court claims conflict with the new allocation. Review those reservations with staff rather than bypassing the safeguard.

## 2. Supabase create-booking Edge Function

Deploy the latest `supabase/functions/create-booking/index.ts` using the existing project/configuration, before releasing the new frontend. Use the existing local helper `supabase/functions/_shared/booking-email.ts` as required by the project's function import (Dashboard deployments historically use the helper filename file2.ts). Keep existing secrets private and unchanged. Follow NO-CAPTCHA-UPDATE.md for the exact deployed-file instructions. No CAPTCHA keys are needed. This SQL file does NOT deploy functions.

## 3. Apps Script — logo/email design

1. Open the existing booking-email Apps Script project under the business email account. Do not create a new email service.
2. Replace Code.gs with the full contents of `integrations/google-apps-script/Code.gs`.
3. Save → Deploy → Manage deployments → Edit (pencil) on the existing web app → Version: New version → Deploy.
4. Keep the current deployment URL, permissions, and BOOKING_EMAIL_SECRET unchanged. Do not paste secrets into chat.
5. If prompted, review authorization with the business account.

The design includes a centered Dinks & Drinks logo, white header, status indicator, reference, booking detail table, payment safety notice and Facebook help. A plain-text alternative remains. Logo images load from the production website; some email clients block external images, so the brand name remains visible as text. Updating Code.gs without redeploying the web app will NOT update live emails.

## 4. Website

PR6 must still be merged and the production deployment verified. A pushed branch/preview is not the production deployment. Verify backend steps first.

## 5. Small controlled test

Use your own test email and no real payment. Confirm the booking is saved, email arrives with logo/help link, receipt remains admin-only, and rejecting a test booking includes the entered reason in its first decision email. Test the receipt flow only with an appropriately labelled non-sensitive test image; never treat it as real verified payment. Maximum two email jobs/reference remains in force, including failed/uncertain jobs. No third email after a later status change. Contact the customer directly if the cap is exhausted.

Not included: Google Drive receipt integration or customer payment date/time fields. Receipts remain in private Supabase Storage. No real inbox/deployment verification has yet been performed for this update.
