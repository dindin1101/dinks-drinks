// DASHBOARD: Paste this ENTIRE file into create-booking/index.ts. No file2.ts needed.
// Public booking endpoint: JWT OFF. Honeypot + DB throttling and atomic validation.
import { createClient } from "npm:@supabase/supabase-js@2";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

Deno.serve(async (req: Request) => {
  const origin = Deno.env.get("BOOKING_ORIGIN") || "";
  const headers = { "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS", "Vary": "Origin" };
  const reply = (status: number, error?: string, code?: string) => Response.json(error ? { error, code } : { ok: true }, { status, headers });
  if (!origin || req.headers.get("origin") !== origin) return reply(403, "Origin not allowed");
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return reply(405, "Method not allowed");
  try {
    const text = await req.text();
    if (text.length > 1500000) return reply(413, "Request too large");
    const { booking: b, protection: p, proof } = JSON.parse(text);
    // Reject missing/filled honeypot. This is a basic bot trap, not a CAPTCHA.
    if (!p || p.website !== "") return reply(400, "Unable to submit this booking. Please refresh and try again.", "SPAM_CHECK_FAILED");
    if (!b || typeof b.customer_name !== "string" || !b.customer_name.trim() || b.customer_name.length > 120 || !/^(09\d{9}|\+639\d{9})$/.test(b.mobile) || !/^DND-[A-Z0-9]+$/.test(b.booking_ref) || !/^\d{4}-\d{2}-\d{2}$/.test(b.date) || !["court", "openplay"].includes(b.booking_type) || !["gcash", "counter"].includes(b.payment_method) || !Array.isArray(b.slots) || b.slots.length > 100 || (b.notes && (typeof b.notes !== "string" || b.notes.length > 2000))) return reply(400, "Invalid booking details");
    if (typeof b.customer_email !== "string" || b.customer_email.length > 254 || !/^[A-Za-z0-9._%+!\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$/.test(b.customer_email)) return reply(400, "Valid booking email required");
    if (typeof b.public_nickname !== "string" || b.public_nickname.trim().length < 2 || b.public_nickname.trim().length > 30 || /[\x00-\x1f\x7f]/.test(b.public_nickname)) return reply(400, "Public nickname required (2–30 characters)");
    function properName(value: string) {
      return value.trim().replace(/\s+/g, " ").toLocaleLowerCase().replace(/(^|[\s'-])([^\s'-])/g, (_, gap, letter) => gap + letter.toLocaleUpperCase());
    }
    b.customer_name = properName(b.customer_name);
    b.public_nickname = properName(b.public_nickname);
    b.customer_email = b.customer_email.trim().toLowerCase();
    // Optional for old clients; new frontend requires receipt time. Not payment verification.
    if (b.payment_reported_at != null) {
      if (typeof b.payment_reported_at !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/.test(b.payment_reported_at)) return reply(400, "Invalid payment date/time");
      const paid = Date.parse(b.payment_reported_at);
      if (!Number.isFinite(paid) || paid < Date.UTC(2000, 0, 1) || paid > Date.now() + 300000) return reply(400, "Invalid payment date/time");
    }
    // Explicit allowlist: never accept an incoming status, id or created_at timestamp.
    const fields = ["booking_ref", "customer_email", "customer_name", "public_nickname", "mobile", "booking_type", "date", "court_number", "start_hour", "end_hour", "slots", "pax", "rent_paddle", "paddle_qty", "court_amount", "paddle_amount", "total_amount", "payment_method", "gcash_ref", "payment_reported_at", "notes"];
    const row: Record<string, unknown> = { status: "pending" };
    for (const field of fields) row[field] = b[field];
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    // Verify Google identity server-side; never trust the form's email.
    const token = req.headers.get("authorization")?.match(/^Bearer (.+)$/i)?.[1];
    if (!token) return reply(401, "Sign in with Google before booking", "SIGN_IN_REQUIRED");
    const { data: identity, error: authError } = await db.auth.getUser(token);
    const user = identity?.user;
    if (authError || !user || !user.email || !user.email_confirmed_at || user.app_metadata?.provider !== "google") return reply(401, "Sign in with Google before booking", "SIGN_IN_REQUIRED");
    row.customer_email = user.email.trim().toLowerCase();
    row.booker_id = user.id;
    if (typeof b.payment_hold_id !== "string" || !/^[0-9a-f-]{36}$/i.test(b.payment_hold_id)) return reply(409, "Reserve your slot before making payment", "HOLD_REQUIRED");
    row.payment_hold_id = b.payment_hold_id;
    if (!/^09\d{9}$/.test(b.mobile)) return reply(400, "Mobile number must be 11 digits starting with 09");
    let proofPath: string | null = null;
    if (b.payment_method === "gcash") {
      if (!proof || !["image/jpeg", "image/png", "image/webp"].includes(proof.type) || typeof proof.data !== "string" || proof.data.length > 1398104) return reply(400, "Payment receipt required (maximum 1 MB)");
      let bytes: Uint8Array;
      try { bytes = Uint8Array.from(atob(proof.data), c => c.charCodeAt(0)); }
      catch { return reply(400, "Invalid receipt"); }
      const jpeg = bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255;
      const png = [137,80,78,71,13,10,26,10].every((v,i) => bytes[i] === v);
      const webp = new TextDecoder().decode(bytes.slice(0,4)) === "RIFF" && new TextDecoder().decode(bytes.slice(8,12)) === "WEBP";
      if (!bytes.length || bytes.length > 1048576 || !(proof.type === "image/jpeg" && jpeg || proof.type === "image/png" && png || proof.type === "image/webp" && webp)) return reply(400, "Invalid receipt image");
      const extension = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp" }[proof.type as string];
      proofPath = crypto.randomUUID() + "." + extension;
      const { error: uploadError } = await db.storage.from("payment-proofs").upload(proofPath, bytes, { contentType: proof.type, upsert: false });
      if (uploadError) return reply(503, "Could not upload receipt");
      row.payment_proof_path = proofPath;
    }
    const { error } = await db.from("bookings").insert(row);
    if (error && proofPath) await db.storage.from("payment-proofs").remove([proofPath]);
    if (error) {
      if (error.message.includes("HOLD_")) return reply(409, "Your payment hold expired or changed. Do not pay again if already paid; contact our team with your receipt and hold reference.", "HOLD_EXPIRED");
      if (error.message.includes("SLOT_UNAVAILABLE")) return reply(409, "That court slot was just booked. Choose another slot. If you already paid, contact us with your GCash reference before paying again.", "SLOT_UNAVAILABLE");
      if (error.message.includes("OPENPLAY_FULL")) return reply(409, "Open Play has just filled up. Choose another session. If you already paid, contact us with your GCash reference.", "OPENPLAY_FULL");
      if (error.message.includes("BOOKING_RATE_LIMIT")) return reply(429, "Too many recent bookings for this email or mobile. Please contact the team.", "BOOKING_RATE_LIMIT");
      if (error.message.includes("PRICE_CHANGED")) return reply(409, "Rates have changed. Refresh and review the total before continuing. If already paid, contact us first.", "PRICE_CHANGED");
      if (error.code === "23505") return reply(409, "This booking reference was already submitted. Contact the team with your reference before retrying or paying again.", "DUPLICATE_REFERENCE");
      return reply(400, "Booking details could not be accepted. Refresh and check your selection. If already paid, contact us before paying again.", "BOOKING_INVALID");
    }
    // Booking committed first; email is best-effort and may be retried from the outbox.
    EdgeRuntime.waitUntil(sendBookingEmails(db, b.booking_ref).catch(() => {}));
    return reply(200);
  } catch {
    return reply(400, "Could not process booking; please try again");
  }
});


// Never called with a browser-supplied recipient or message: jobs come from SQL.
async function sendBookingEmails(db: SupabaseClient, ref: string | null): Promise<void> {
  const secret = Deno.env.get("BOOKING_EMAIL_SECRET");
  const url = Deno.env.get("BOOKING_EMAIL_URL");
  if (!secret || !url || !/^https:\/\/script\.google\.com\/macros\/s\/[A-Za-z0-9_-]+\/exec$/.test(url)) {
    console.warn("Booking email setup unavailable", { hasSecret: !!secret, hasUrl: !!url });
    return;
  }
  const { data: jobs, error } = await db.rpc("claim_booking_emails", { p_ref: ref });
  if (error || !jobs) { console.warn("Booking email queue claim failed"); return; }
  console.info("Booking email queue claimed", { count: jobs.length });
  for (const job of jobs) {
    let state = job.attempts >= 5 ? "failed" : "pending";
    try {
      const payload = JSON.stringify({ ...job.payload, id: job.id, total: Number(job.payload.total) });
      const timestamp = Date.now();
      const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
      const signature = Array.from(new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(timestamp + "." + payload))), b => b.toString(16).padStart(2,"0")).join("");
      const response = await fetch(url, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ timestamp, payload, signature }), redirect: "follow",
        signal: AbortSignal.timeout(15000)
      });
      const result = await response.json();
      if (response.ok && result.ok === true) state = "sent";
      else if (["uncertain", "send_failed", "invalid", "unauthorized"].includes(result.error)) state = "failed";
      if (state !== "sent") console.warn("Booking email sender did not accept job", { id: job.id, code: ["uncertain", "send_failed", "invalid", "unauthorized", "quota", "busy"].includes(result.error) ? result.error : "sender_error" });
    } catch {
      console.warn("Booking email transport failed", { id: job.id });
      // Retrying uses the SAME event ID, so Apps Script can suppress duplicates.
    }
    const update = await db.from("booking_email_outbox").update({ state, available_at: new Date(Date.now()+300000).toISOString() }).eq("id",job.id);
    if (update.error) console.warn("Booking email queue state update failed", { id: job.id });
    else console.info("Booking email job processed", { id: job.id, state });
  }
}
