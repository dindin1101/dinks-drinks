import { createClient } from "npm:@supabase/supabase-js@2";

// Deploy --no-verify-jwt; validate the actual signed user below (not browser metadata).
Deno.serve(async (req: Request) => {
  const origin = Deno.env.get("BOOKING_ORIGIN") || "";
  const headers = { "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS", "Vary": "Origin" };
  const reply = (status: number) => Response.json({ok:status===200}, {status,headers});
  if (!origin || req.headers.get("origin") !== origin) return reply(403);
  if (req.method === "OPTIONS") return new Response(null,{headers});
  if (req.method !== "POST") return reply(405);
  try {
    const auth = req.headers.get("authorization") || "";
    const client = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {global:{headers:{Authorization:auth}}});
    const {data,error} = await client.auth.getUser();
    if (error || !data.user) return reply(401);
    const access = await client.rpc("is_dnd_admin");
    if (access.error || access.data !== true) return reply(403);
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: jobs, error: queueError } = await db.rpc("claim_reschedule_emails");
    if (queueError) throw queueError;
    for (const job of jobs || []) {
      let state = "failed";
      try {
        const secret = Deno.env.get("BOOKING_EMAIL_SECRET");
        const url = Deno.env.get("BOOKING_EMAIL_URL");
        if (!secret || !url || !/^https:\/\/script\.google\.com\/macros\/s\/[A-Za-z0-9_-]+\/exec$/.test(url)) throw new Error("Email configuration unavailable");
        const timestamp = Date.now();
        const payload = JSON.stringify({ ...job.payload, id: job.id, total: Number(job.payload.total) });
        const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), {name:"HMAC",hash:"SHA-256"}, false, ["sign"]);
        const signature = Array.from(new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(timestamp + "." + payload))), b=>b.toString(16).padStart(2,"0")).join("");
        const response = await fetch(url, {method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({timestamp,payload,signature}),signal:AbortSignal.timeout(15000)});
        const result = await response.json();
        if (response.ok && result.ok === true) state = "sent";
      } catch { /* Uncertain sends are not automatically retried. */ }
      const updated = await db.from("reschedule_email_outbox").update({state}).eq("id",job.id);
      if (updated.error) throw updated.error;
    }
    return reply(200);
  } catch { return reply(503); }
});
