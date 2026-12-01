# Admin queue, attendance and venue reschedule rollout

## Included
- Pending / Confirmed / Cancelled / All filters inside Booking Queue. Existing date/type/search filters combine with status. Confirmed revenue today uses Philippine today, not all future bookings.
- Checked in / No-show / correction for confirmed bookings; reason, staff ID and PHT timestamp history. Attendance never releases a slot, changes payment or sends emails. No automatic grace-period policy is introduced. Cancelled records remain visible.
- One venue-initiated reschedule cycle per confirmed Google-owned booking. Same customer Google UID required. Original schedule/payment snapshot retained. Customer explicitly proposes and consents; original schedule stays unchanged until admin approves. Existing atomic booking validation plus active payment hold checks protect final approval.
- Separate maximum one invitation and one final decision email per reschedule cycle, explicitly approved by user. Original two booking-email cap unchanged. Failed/uncertain attempts are not automatically resent. No 50% fee, refund processing, expiry or forfeiture.

## Production rollout order (do not enable invitation dispatch early)
1. Apply `supabase/updates/20261103_booking_attendance.sql` and then `supabase/updates/20261103_venue_reschedule.sql` as migrations. Both are repeat-safe. Reschedule invitations are disabled by default via `venue_reschedule_enabled=false`. Do NOT rerun the older complete/pending bundles; they can reset hours.
2. Update the existing Apps Script with the complete `integrations/google-apps-script/Code.gs` source, preserving setup functions/properties/secrets. Deploy > Manage deployments > Edit existing Web app deployment > New version > Deploy. Keep the SAME deployment URL and existing business sender. The assistant cannot perform this Google-console step through the Supabase connector. Do not enable invitations until updated template is deployed: the old sender can mislabel them as booking confirmations.
3. Deploy `supabase/functions/send-reschedule-emails/index.ts` as `send-reschedule-emails`, JWT gateway OFF (the function validates the actual user and admin allowlist). Reuse existing BOOKING_ORIGIN, BOOKING_EMAIL_URL, BOOKING_EMAIL_SECRET and Supabase secrets. Never paste secrets into chat. This standalone function has no local imports.
4. Review/merge this PR and wait for production Vercel success. Confirm `/reschedule` loads. Customer OAuth uses the already-allowed `/booking?reschedule=...` callback, then routes to `/reschedule`; no new Google client is needed. Booking updates still use Google account email; support FAQ uses Facebook/phone.
5. After steps 1–4, enable invitations with:
```sql
insert into public.settings(key,value) values ('venue_reschedule_enabled','true'::jsonb)
on conflict(key) do update set value=excluded.value;
```
6. Controlled test with an actual approved admin and a consenting customer account: confirm > invite > verify actual invitation inbox > sign in as wrong customer (denied) > correct customer proposes > admin approves > verify old claims released/new claims taken > verify decision inbox. No real GCash payment, fake customer receipt or edits to real customer bookings for testing. Check receipt flow separately.

## Current MVP limits
- Existing legacy bookings without `booker_id` cannot receive a same-account invitation. Do not guess/link an identity by email alone.
- Same session and player count for Open Play; same number of rental hours moved together onto one rental court. A replacement with different rates/equipment pricing is rejected (`RATE_DIFFERENCE_CONTACT_TEAM`) instead of silently charging/repricing or overstating revenue. Promo-to-regular credits and split-court replacements need a separate accounting enhancement.
- Proposals check availability but do not hold the new slot while awaiting admin approval. Approval rechecks atomically; if unavailable, original booking is unchanged. No automatic new payment is requested.
- Invitation does not close/block a damaged court or cancel the original booking. Coordinate venue closures separately; do not imply a court is blocked by an invitation.
- Only proposed requests can receive a final decision. One cycle; no automatic re-invites. Failed or uncertain email delivery needs manual review/direct customer contact using the secure link. A job stuck at `sending` is uncertain, not permission to resend.
- Attendance history currently loads the most recent 5,000 events; bookings load the existing 500-row list. Staff IDs identify actors without public exposure; full event reporting/export is a future improvement.
- Actual iPhone Safari OAuth and real inbox delivery require real-device/account testing. Unit/database tests are not a claim of production end-to-end readiness.

## Compact rows and complimentary water (follow-up)
- Desktop queue uses a compact overview row; phone layout wraps into a readable short card. `Manage / view details` expands contact/payment details and all existing actions. No booking action or historical timestamp is removed.
- Apply `supabase/updates/20261103_reschedule_water.sql` AFTER attendance and venue-reschedule migrations. This adds an admin-only append-only water ledger, same-account customer claim display, and the approved apology/water email content. It does not change already queued/sent email snapshots or add notification jobs.
- One complimentary bottle per approved venue-rescheduled booking, NOT per player. Only an admin can record it after actual handover, on the replacement play date, with current attendance `checked_in` and a confirmed booking. Repeated claims are rejected under the same transaction lock. Corrections require a reason and keep the original event. A correction is not authorization to give a second bottle.
- Admin path: Confirmed > Manage / view details > Venue reschedule / history > Mark water given. If not checked in, record arrival in the booking controls first. The customer cannot mark a claim; they can view claimed/unclaimed on the secure invitation page.
- Apology and water terms appear in newly queued invitation and approval email messages. Deploy the existing reschedule Apps Script/Edge setup as described above before enabling invitations. No extra "water claimed" email is sent. Already sent invitations are not resent or modified.
