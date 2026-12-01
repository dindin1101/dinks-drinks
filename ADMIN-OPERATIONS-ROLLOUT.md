# Admin operations rollout

This change adds Queue status filters and append-only attendance. It does NOT implement automated reschedule invitations or modify booking email limits.

1. Apply `supabase/updates/20261103_booking_attendance.sql` once using a migration. Safe to repeat. It only creates an attendance events table, admin-read policy and an admin-only RPC; it does not update or cancel bookings.
2. Deploy this branch through review/merge. Existing confirmation, rejection, receipt and cancellation actions remain unchanged.
3. Test as an approved Google admin: Pending, Confirmed, Cancelled and All filters; confirm a controlled booking and check it moves to Confirmed. Filters combine with date/type/search.
4. Mark arrival for a confirmed controlled booking, correct it with a reason, inspect history. No-show cannot be marked before the booking starts. No grace period, automatic absence, slot release, cancellation, payment change or extra emails are introduced.
5. If attendance storage is unavailable, show unavailable, not "absent". The booking queue still loads.
6. Real-device iPhone and real-account production smoke tests remain required. Do not submit fake payment receipts for live customer bookings.

## Reschedule scope still pending

Admin initiates for venue-side unforeseen events; customer must authenticate with the same booking Google account and agree to a replacement; admin finalizes only after atomic availability validation. Preserve payment and old/new schedule history. No customer fee, forfeiture or automatic migration of bookings is approved.

Email constraint: existing maximum two booking-email jobs/reference (including failed/uncertain) remains in force. Do not silently add a third email or a different outbox to bypass it. Obtain explicit approval for separately bounded reschedule invitations/decisions before implementing automated dispatch. Do not label an action "sent" without successful transport acceptance, and do not equate that with inbox delivery.
