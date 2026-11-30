# Current owner choice: silent honeypot, no CAPTCHA

Owner explicitly chose honeypot-only again. This supersedes all earlier v3/v2
rollout instructions. Current frontend and create-booking neither require nor
request CAPTCHA tokens or keys. No Google CAPTCHA script/widget/badge is loaded.
This is not equivalent to invisible reCAPTCHA or human verification.

The hidden website field must exist and stay blank, checked on browser read and
immediately before submission and checked independently in the server function.
Database per-email/mobile throttling, fixed status allowlist, input/proof/price
validation, court claims and capacity checks remain. Origin checking remains but
is not authentication: non-browser clients can forge Origin. Bots can bypass a
honeypot and rotate identities. No IP/WAF/verified-email/slot-hold protection is
claimed. Monitor pending bookings and mail quota during controlled soft launch.

Deploy create-booking BEFORE the frontend: older clients with an extra CAPTCHA
token+blank honeypot are accepted by the new function. New clients will fail
against an OLD function still requiring CAPTCHA. Keep Dashboard helper import
./file2.ts, JWT OFF, BOOKING_ORIGIN and email secrets unchanged. No new CAPTCHA
setup or secret changes needed. Leave old keys alone until no other app uses them.

The promo/rates/half-hour SQL and latest Apps Script/email helper update are STILL
required independently. Removing CAPTCHA does not fix a paused Supabase project,
network/login failure or an unrelated missing email. See SOFT-OPENING-SETUP.md.
