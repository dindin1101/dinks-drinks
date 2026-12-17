// Test-only external dependency. No npm/build step for the static website.
const ts = require(process.env.TYPESCRIPT_MODULE || "typescript");
const fs = require("node:fs"), vm = require("node:vm"), assert = require("node:assert/strict");
(async () => {
  let handler, inserted = 0, lastRow;
  const env = { BOOKING_ORIGIN: "https://dinksndrinks.vercel.app", SUPABASE_URL: "test", SUPABASE_SERVICE_ROLE_KEY: "test-only" };
  const source = fs.readFileSync("supabase/functions/create-booking/index.ts", "utf8").replace(/^import .*;$/gm, "");
  const js = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
  vm.runInNewContext(js, {
    Deno: { env: { get: n => env[n] }, serve: fn => { handler = fn; } },
    Response, URLSearchParams, AbortSignal, TextDecoder, Uint8Array,
    console: { warn: () => {} },
    fetch: async () => { throw Error("Google CAPTCHA must not be called"); },
    createClient: () => ({
      from: () => ({ insert: async row => { inserted++; lastRow = row; return { error: null }; } })
    }),
    EdgeRuntime: { waitUntil: () => {} },
    sendBookingEmails: async () => {}
  });

  const booking = {
    payment_hold_id: "22222222-2222-4222-8222-222222222222",
    customer_name: "juan dela cruz",
    mobile: "",
    booking_ref: "DND-TEST",
    date: "2026-12-10",
    booking_type: "court",
    payment_method: "counter",
    slots: [{ court: 1, hour: 8 }]
  };

  async function call(b = booking, protection = { website: "" }, origin = env.BOOKING_ORIGIN) {
    return handler(new Request(env.BOOKING_ORIGIN + "/booking", {
      method: "POST",
      headers: { origin },
      body: JSON.stringify({ booking: b, protection })
    }));
  }

  // Honeypot & origin checks
  assert.equal((await call(booking, { website: "spam.example" })).status, 400);
  assert.equal((await call(booking, null)).status, 400);
  assert.equal((await call(booking, { website: "" }, "https://wrong.example")).status, 403);
  assert.equal(inserted, 0);

  // Guest booking WITHOUT Google login, WITHOUT email/nickname/notes, and WITH blank optional mobile succeeds!
  assert.equal((await call()).status, 200);
  assert.equal(inserted, 1);
  assert.equal(lastRow.customer_name, "Juan Dela Cruz");
  assert.equal(lastRow.mobile, "");
  assert.equal(lastRow.public_nickname, null);
  assert.equal(lastRow.customer_email, null);
  assert.equal(lastRow.booker_id, null);
  assert.equal(lastRow.status, "pending");

  // Guest booking WITH valid 11-digit mobile also succeeds
  assert.equal((await call({ ...booking, mobile: "09171234567" })).status, 200);
  assert.equal(lastRow.mobile, "09171234567");

  // Non-empty invalid mobile is rejected
  assert.equal((await call({ ...booking, mobile: "+639171234567" })).status, 400);
  assert.equal((await call({ ...booking, mobile: "12345" })).status, 400);

  console.log("PASS: guest booking without Google sign-in, optional mobile, no nickname/email/notes required, honeypot and origin checks");
})().catch(e => { console.error(e); process.exitCode = 1; });
