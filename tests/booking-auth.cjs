const fs = require("node:fs");
const assert = require("node:assert/strict");

const html = fs.readFileSync("booking.html", "utf8");
assert(!html.includes('id="customerAuthGate"'), "Google sign-in gate must be removed from booking.html");
assert(!html.includes('id="customerGoogleBtn"'), "Google sign-in button must be removed from booking.html");
assert(html.includes('id="bookingApp" class="booking-layout"'), "bookingApp must be visible immediately");
assert(!html.includes('id="bookingApp" class="booking-layout" hidden'), "bookingApp must not be hidden behind auth gate");
assert(html.includes('<label for="custName">Name *</label>'), "Label should be Name *");
assert(!html.includes("Full name *"), "Full name * should be replaced with Name *");
assert(!html.includes('id="publicNickname"'), "publicNickname input must be removed");
assert(!html.includes('id="custEmail"'), "custEmail input must be removed");
assert(!html.includes('id="custNotes"'), "custNotes textarea must be removed");
assert(html.includes('<label for="custMobile">Mobile number (optional)</label>'), "Mobile number must be optional");
assert(!html.includes('id="paymentTime"'));
assert(!html.includes('id="paymentDate"'));
assert(html.includes("3️⃣ Upload proof of payment"));
console.log("PASS: guest booking form open without Google sign-in, Name *, optional mobile, removed public name/email/notes");
