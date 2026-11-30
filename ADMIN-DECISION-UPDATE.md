# Admin decisions rollout

1. Apply the pending rates/promo production bundle if not already applied.
2. Run `supabase/updates/20261103_cancellation_reason.sql` AFTER that bundle (it replaces the email queue function with the reason-aware version). Do not rerun the whole schema on production.
3. Deploy the website changes only after this SQL succeeds. Existing required create-booking and Apps Script deployments from the earlier rollout still apply.

Pending bookings offer Confirm or Reject. Confirmed bookings offer Cancel. Rejection/cancellation requires a customer-visible 5–500 character reason, stored separately from customer notes and safely escaped on display/in emails. No delete or reset-to-pending action is offered. Receipt viewing remains available when a proof exists. Existing cancelled bookings need no retroactive reason.

The cancellation reason is included in the cancellation email snapshot. To preserve the current Apps Script 1600-character message limit, the configured cancellation introduction is bounded to 1080 characters, followed by the reason (up to 500). Other email messages retain their existing bound. This uses the existing signed email pipeline; it does not create a third email or bypass failed/uncertain jobs.

Maximum two jobs/reference, including failed/uncertain jobs: receipt plus first decision. If a later cancellation cannot email because that limit is already used, staff must contact the customer directly. Queued mail is not proof of inbox delivery. No Drive integration or payment date/time fields have been implemented in this change.
