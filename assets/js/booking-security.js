/* Basic silent honeypot. No CAPTCHA scripts, token, key or challenge. */
(function () {
  "use strict";
  function read() {
    var input = document.getElementById("bookingWebsite");
    if (!input || input.value !== "") throw new Error("Unable to submit. Please refresh and try again.");
    return { website: "" };
  }
  window.DND_SECURITY = {
    read: read,
    protect: function () {
      // Re-check immediately before submission; retain the asynchronous API.
      try { return Promise.resolve(read()); }
      catch (err) { return Promise.reject(err); }
    },
    reset: function () {}
  };
})();
