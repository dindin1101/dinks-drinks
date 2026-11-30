> Latest rollout: see PAYMENT-HOLD-ROLLOUT.md. New bookings now require a server-issued 3-minute payment hold; deploy pending SQL, function and frontend together. Earlier no-hold notes below are historical.

# Customer Google booking rollout

Owner chose Google-only customer sign-in before the booking form. This is separate from the approved Google ADMIN allowlist. Any verified Google customer may book; this does NOT grant admin or receipt-reading permissions. No customer password/OTP service is introduced. Demo mode remains explicit and local only when Supabase is not configured; connection failure with live configuration is not treated as demo.

## Prerequisites and deploy

1. The owner already applied the complete existing-site SQL. Do not rerun it.
2. Apply pending incremental updates as applicable: three_courts_dec8, admin_usage, then `supabase/updates/20261103_payment_reported_time.sql` and `supabase/updates/20261103_customer_mobile.sql`. These last two add the customer-entered receipt timestamp and enforce 11-digit09 mobile numbers on new/edited records. Historical records remain untouched.
3. Supabase Authentication → Providers → Google: keep the existing working Google provider credentials. Do NOT change the provider callback URL or admin allowlist for customers.
4. Authentication → URL Configuration → Redirect URLs: allow `https://dinksndrinks.vercel.app/booking**` for the booking callback and its type/paddle query parameters. Keep existing admin redirect URLs. Never add broad unrelated hosts. Add a specific preview origin's booking path only if deliberately testing OAuth on that preview; BOOKING_ORIGIN must also match that environment, so the production endpoint intentionally rejects preview-origin submissions.
5. Coordinate deployment in a brief maintenance window: new frontend gate and new create-booking must both go live together. The new endpoint rejects anonymous/expired/non-Google sessions; an older public frontend will no longer submit successfully against it. New fields require SQL BEFORE the updated endpoint/frontend.
6. Replace the ENTIRE existing create-booking/index.ts with `supabase/dashboard/create-booking/index.ts` (standalone file, no file2.ts needed). Deploy; JWT gateway remains OFF because the function validates the Bearer token using Supabase Auth itself. Secrets stay private/unchanged. BOOKING_ORIGIN remains production URL. The standard CLI function includes the same auth guard.
7. Deploy the matching website. Test signed out → Google → verified identity → Continue to booking → readonly Google email → saved booking. Confirm unapproved customer accounts cannot access admin or other receipts. Check expired session returns sign-in error. Test Google account switching.

## Behavior

Paddle starts at1 on ordinary and paddle links; customer can change quantity. Mobile input accepts09 plus9 digits; formatting does NOT verify phone ownership. Google sign-in checks account access, not payment authenticity or deliverability guarantees. Server gets the verified email from Supabase Auth, ignoring form-supplied recipient changes. Existing honeypot/price/capacity/slot/proof checks remain. No booking history/account dashboard is introduced.

GCash step3 is receipt time, step4 receipt date, step5 proof upload. Stored as payment_reported_at UTC, displayed to admins in Asia/Manila and explicitly labelled customer-entered. It is not paid_at/settled_at, not verified, not auto-filled. New UI requires it; null is accepted for old records/clients. Future timestamps beyond5 minutes rejected. Original uploaded receipt remains private Supabase Storage. Payment timestamp is not added to existing queued emails.

No temporary payment hold exists: selecting a slot or signing in does not reserve it. Atomic slot claims prevent two saved active bookings for the same court/hour; Open Play capacity is checked server-side. Two customers can still pay before one loses the booking race. Staff must resolve unmatched payment using the receipt/reference; do not ask them to pay again. No auto-refund is implemented.

Tests are local/mocked; live OAuth redirect, mobile visual review, real receipt access and inbox delivery remain deployment QA tasks.
