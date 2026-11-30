# Soft opening: December 1–7, 2026

## What is implemented
- Promo selected by BOOKING/PLAY date, not date of payment/submission.
- Court PHP150 per court/hour; Open Play PHP100 per player/session. Regular
  rates automatically return for December8 onward (court250, Open Play150).
- Promo venue hours 16:00–23:30. Existing booking units are whole hours. Last
  full-hour rental is 22:00–23:00; the 23:00–23:30 portion is NOT offered/charged
  as a full hour. Half-hour sales/pricing remain pending owner confirmation.
- LATEST owner correction: TWO courts are ready. Court1 is private rental
  throughout the bookable venue hours; Court2 is Open Play18–23:30, never private
  rental during promo. No sharing/time split is needed on Court1. Court3 is
  unavailable until owner marks it ready (not automatically reopened Dec8).
  December8 restores regular rates/hours, NOT an unconfirmed third court.
- Supplied QR asset is byte-for-byte original, never regenerated/restyled. Native
  details panel is closed initially; click to view/scan loads it. Open/save link
  supports same-phone upload. Verify recipient/amount in GCash before real use;
  account ownership, scannability and automatic payment verification are NOT
  confirmed by embedding the image. No real payment is used in dry runs.
- Paddle80 and ball50 are NOT discounted. Ball remains a counter purchase.
- Date-specific rate notice/slot grid, announcement on Home and Booking.
- SQL computes date-specific rates/hours; tampered/out-of-window totals rejected.
- Existing bookings retain recorded amounts on confirmation/cancellation; no
  silent repricing/refunds. No automated new promo email blast is sent.
- LATEST owner choice: silent honeypot only, no CAPTCHA. No public/secret key or
  Google challenge is required. Filled/missing trap is rejected in browser/server.
  Identity-based DB throttles and price/capacity/claim checks remain. Bots can
  bypass honeypots/rotate identities, so monitor during soft launch.

## Required owner account setup (cannot be done from repository access)
1. No CAPTCHA registration, site key or secret setup is required anymore.
2. Keep BOOKING_ORIGIN=https://dinksndrinks.vercel.app. Do not change email secrets
   or Google OAuth credentials. Existing RECAPTCHA_* secrets are unused; no need
   to delete them during rollout (other integrations may use them).
3. Resolve the Supabase login connection incident first: check project Overview
   for Paused/Restoring; if healthy inspect browser HTTP/DNS/network failure.
4. In SQL Editor run supabase/updates/20261103_rates_and_promo.sql as one new query.
   It combines migration010+011+013+014 transactionally; do not rerun whole schema.sql.
   Future Court2/3 evening claims or promo rentals outside Court1 cause a preflight error for staff review, never
   automatic deletion/cancellation. Existing booking amounts are not rewritten.
5. Update create-booking/index.ts and email helper. For the Dashboard, index.ts
   imports ./file2.ts (contents from _shared/booking-email.ts). Keep JWT OFF.
6. Update send-booking-emails helper file2.ts too for the new diagnostic logs;
   it retains signed Google admin authorization. No change to email secrets.
7. Apps Script Code.gs: replace handler with current file and edit existing
   deployment to New version, same URL. This PR fixes email date/midnight format.
8. Deploy the updated create-booking BEFORE the frontend (it accepts old clients).
   Only merge/deploy frontend after SQL/backend/Apps Script are ready.
   Local tests are NOT proof of live Supabase availability or Gmail delivery.

## Email investigation
Existing Apps Script signed-mail tests pass locally, but latest live delivery is
not confirmed. Sender helper now logs safe setup/claim/send/state outcomes without
recipients, tokens, payloads or secret values. Watch create-booking and worker logs:
- setup unavailable -> check URL/secret privately (no values in log)
- unauthorized -> matching signing secrets/existing Apps Script deployment
- invalid -> payload validation/new handler version
- quota/busy -> retry same job later; never generate a fresh job to bypass cap
- uncertain/send_failed -> manual review in Apps Script; do not blindly resend
- sent -> sender acceptance, not proof of inbox delivery
Admin Retry queued emails still does not promise inbox delivery. No cron added.

Read-only SQL for staff (no email/address/payload exposure):
```sql
select booking_ref, payload->>'status' as email_type, state, attempts,
       created_at at time zone 'Asia/Manila' as created_ph
from public.booking_email_outbox order by created_at desc limit 10;
```

## Five deployment acceptance tests
1. Dec1 and Dec7 selected: court150/Open Play100, 4PM opening, displayed closing
   11:30PM, last rental22–23. Before4PM and23–24 rejected in frontend AND SQL.
2. Nov30/Dec8: regular250/150 and standard hours; stale promo/regular totals fail.
3. Promo Open Play: Court2,18–23:30, pax*100; simultaneous Court1 rental allowed; paddle80 extra.
4. No CAPTCHA checkbox/script/token required. Blank honeypot submits; filled or
   missing honeypot and invalid prices/conflicts/capacity remain rejected.
5. New OTC reference -> received email -> admin confirmed -> second email. Verify
   branded email, date, correct promo total, Inbox/Spam, public nickname only, no
   third notification on status toggles. Do not use real GCash for this test.

Modified files and full sources are in the PR; no static-host API routes or new
website build dependencies. Test-only PGlite/TypeScript remain outside repository.

## Owner links
Admin: https://dinksndrinks.vercel.app/dinteams/login (approved Google only).
Booking: https://dinksndrinks.vercel.app/booking
Public nicknames/schedule: https://dinksndrinks.vercel.app/courts
Approved users: lopezeden1101@gmail.com, dcchamie25@gmail.com,
rplopez.cpa@gmail.com (Google OAuth Testing also requires them as test users).
Do not expose credentials or request passwords/verification codes.

## Dry-run status
Code/mock tests pass, but not ready for a verified deployed end-to-end dry run
until combined SQL, Edge/helper/Apps Script and website rollout complete. Fresh OTC
test must appear in admin, conflict check must reject a second booking, confirm
must appear as public nickname only, and received+confirmed emails must arrive.
Recheck promo dates/both endpoints/Dec8 and reveal QR without making payment.
No prepayment hold or automatic payment-provider verification is implemented.

Migration013 supersedes the earlier single-court proposal in migration012. The
combined SQL intentionally skips012 so an otherwise-valid Court1 evening rental
does not fail an obsolete preflight. Do not apply012 separately for this rollout.

## Latest closing-time correction and login incident
Court2 Open Play now ends23:30 on promo AND regular dates. Start stays18:00
until owner explicitly changes it. Migration014 changes bookings.end_hour to
numeric (half-hour granularity), recreates ONLY the same minimal availability
view with existing public grants, and retains integer court rental slot claims.
Booking prices/Open Play capacity stay session-based; per-hour paddles correctly
use5.5 hours if enabled. Existing bookings retain their recorded end times.
Update Apps Script to the newest handler BEFORE accepting 23:30 bookings: the
old handler rejects non-integer end hours. New handler formats 11:30 PM exactly.
No imaginary midnight extension or full-hour rounding is used for Open Play.

Login screenshot shows a failure in the public /auth/v1/settings preflight,
before OAuth. It does not identify cause by itself. Owner must check Supabase
project Overview for Paused/Restoring status, then compare actual browser Network
status/error. Do NOT rotate OAuth client credentials or grant broad admin access.
Improved frontend messages distinguish HTTP401/403 API-key config, other HTTP
failures, network/DNS/timeout and OAuth-start failures. These messages do not
restore a paused project or prove connectivity has been fixed.

## Booking grid clarity
Court3 remains visible as a disabled Coming soon column instead of disappearing.
Only configured ready courts can be selected; the database still rejects Court3.
Court2 uses a separate Open Play style rather than falsely labeling it Booked.
The court panel includes a date-aware promo/regular price notice.
`node tests/booking-slot-grid.cjs` verifies Dec1/7 prices, Dec8 restoration,
Court2 allocation, disabled Court3 cells and closing-hour boundaries.
