# Three-minute hold rollout — not yet deployed

The owner approved a 3-minute payment window. December8 onward Courts1/3 rent, Court2 only Open Play; ALL dates close23:00, last whole-hour rental22–23. Existing reservations/totals are retained even if they predate the new hours.

## One pending SQL file

The owner has already applied the COMPLETE existing-site update successfully. Do not rerun that older bundle.

Use ONLY `supabase/updates/20261103_pending_after_complete.sql` for the currently pending incremental changes017–022 (court readiness/allocation, usage meter, customer-reported receipt time, mobile validation, payment holds and11PM close). This includes the smaller pending update files; don't apply them separately if running this combined file. Stop on any error; each section commits independently. Back up first. Reapplying is supported, but intentionally resets approved court readiness/hours settings; don't casually rerun after later owner changes.

New holds require verified Google users. Applying the hold section makes the DB require valid holds on NEW bookings, so the old public frontend/endpoint cannot keep accepting new bookings during the transition. Existing admin status-only confirmations/cancellations still work. Coordinate a maintenance window rather than claiming zero downtime.

## Deploy together

1. Configure production Google Auth booking redirects as documented in CUSTOMER-GOOGLE-SETUP.md. Keep admin Google provider/allowlist unchanged.
2. In a maintenance window run the pending-only SQL above.
3. Replace the existing create-booking/index.ts with the ENTIRE `supabase/dashboard/create-booking/index.ts` and deploy. It is a standalone file; no file2.ts is required. JWT gateway OFF, server validates Google Bearer session itself. Preserve BOOKING_ORIGIN=https://dinksndrinks.vercel.app and email secrets. The standard CLI function has the same logic.
4. Merge/deploy matching frontend. Verify deployment rather than treating push/merge as completion.
5. Deploy current Apps Script to its EXISTING web-app deployment for the logo email design. Keep URL and signing secret unchanged.
6. Run live QA with two different Google customer sessions, no real payment during the test. Confirm one winner on the same slot; other session sees temporary hold. Check Open Play places, expiry, saved pending status, private receipt viewing, rejection reasons/email, and capacity bars. Do not mark a dummy receipt as real payment. Browser OAuth/mobile visuals and real mail delivery still require live verification.

## Behavior and limits

- Server atomically reserves the entire court-slot selection or requested Open Play places for180 seconds; same request by same owner reuses the same deadline, never extends it. One active hold per account. All-or-nothing court selection, server-owned identity.
- No artificial10-second loading delay. GCash details appear only after success. Selection controls are locked during the hold, payment inputs remain editable. Payment date/time is customer-entered, not verification.
- Other customers' grid shows Temporarily held. Availability refreshes every15 seconds while the page is visible and not in a payment flow; it can be stale, so the server reserve check is authoritative. Expired rows are ignored immediately by server, no cron required, no automatic assignment to the next viewer.
- At30 seconds, warn not to start a new payment. At expiry, hide payment instructions and show do-not-pay-again/contact-team guidance with hold reference. Saving after expiry is rejected. Uploaded receipt is removed on failed insert as in the existing endpoint.
- Saving inside the window atomically consumes the hold and creates a pending reservation; it does NOT expire just because admin hasn't verified payment yet. A rejected insert rolls back hold consumption. Existing atomic court claims and capacity checks remain.
- Release is owner-only and asks the user to release only if unpaid. No automatic renewal. Selected-slot metadata is stored in sessionStorage (no receipt/name/email/token), so same-tab reload can resume the SAME unexpired server hold without extending it; server verifies its ownership. Losing that browser state may require contacting staff if already paid. One active hold per account also prevents a different tab claiming a second selection.
- Hold history remains private with RLS and no customer table access. Authenticated users see only held slot/session counts and whether a hold is their own, never another user's identifier/receipt. No admin dashboard hold-management feature is claimed.
- A three-minute deadline cannot prevent every manual GCash payment problem. Payment outside the browser, late payment, lost connectivity or stale saved QR can still produce an unmatched transfer. No automatic GCash verification, refund, or guarantee against all duplicate payments. Staff must resolve using receipt/reference; never tell a paid customer to pay again.
- Rejection dropdown offers missing/unreadable proof, unavailable slot, or other explanation. Every rejection includes: If you have already paid, please contact our team before making another payment. Max2 email jobs/reference unchanged.
- Demo mode has simulated holds explicitly labelled demo, no real QR/payment account shown; no actual court reservation.

## Tests

Local PGlite and JS mocks cover competing hold ownership, expiry, retries without renewal, active-hold limit, release ownership, private tables, consumed hold reuse, failed-price rollback, slot conflicts, Open Play held capacity, 11PM close, UI countdown/warning/expiry, customer Google gate/server identity, receipt-time/mobile, court grid, emails/QR and admin usage. These are not a production load test or a completed mobile/live inbox check.

## Homepage and Court View rollover

The duplicate homepage top promo banner and court-count welcome phrase have been removed. The Rates section keeps the single promo notice. Homepage rate cards and hero price chips use Asia/Manila calendar dates, switching to regular rates at Dec8 midnight. A visible open page checks the date each second; a background/suspended tab updates when visible again. No manual December8 settings edit is needed AFTER this rollout is installed.

Court View always renders at least3 cards. A not-ready Court3 is Coming soon with no expandable rental schedule. All cards reserve consistent heading/allocation rows to align court illustrations. Readiness and allocation use the SELECTED PLAY DATE: selecting Dec8 already shows all3 ready even before the real-world date. When showing Today by default, the board rolls to the new Manila date at midnight. An explicitly chosen past/future date is retained rather than overwritten. Court3 is a rental court fromDec8; Court2 remains Open Play only. No additional SQL is required specifically for these presentation/rollover fixes beyond the pending rollout file above.
