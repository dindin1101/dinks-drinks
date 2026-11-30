/* reCAPTCHA v3: fresh token at submit, verified by the server. Honeypot retained. */
(function () {
  "use strict";
  var config = window.DND_CONFIG || {}, loading;
  function read() {
    var input = document.getElementById("bookingWebsite");
    if (!input || input.value !== "") throw new Error("Unable to submit. Please refresh and try again.");
    return { website: "" };
  }
  function load() {
    if (loading) return loading;
    loading = new Promise(function (resolve, reject) {
      if (!config.RECAPTCHA_SITE_KEY) { reject(new Error("Background verification is awaiting setup. Please contact our team to book.")); return; }
      var timeout = setTimeout(function () { reject(new Error("Background verification timed out. Please refresh and try again.")); }, 15000);
      var script = document.createElement("script");
      script.src = "https://www.google.com/recaptcha/api.js?render=" + encodeURIComponent(config.RECAPTCHA_SITE_KEY);
      script.async = true;
      script.onload = function () {
        if (!window.grecaptcha) { clearTimeout(timeout); reject(new Error("Background verification unavailable.")); return; }
        window.grecaptcha.ready(function () { clearTimeout(timeout); resolve(window.grecaptcha); });
      };
      script.onerror = function () { clearTimeout(timeout); reject(new Error("Background verification could not connect. Please refresh or contact our team.")); };
      document.head.appendChild(script);
    });
    loading.catch(function () { loading = null; });
    return loading;
  }
  window.DND_SECURITY = {
    read: read,
    protect: function () {
      var protection;
      try { protection = read(); } catch (err) { return Promise.reject(err); }
      if (!config.SUPABASE_ANON_KEY) return Promise.resolve(protection);
      return load().then(function (captcha) {
        return new Promise(function (resolve, reject) {
          var timeout = setTimeout(function () { reject(new Error("Background verification timed out. Please try again.")); }, 15000);
          Promise.resolve().then(function () { return captcha.execute(config.RECAPTCHA_SITE_KEY, { action: "create_booking" }); }).then(function (token) {
            clearTimeout(timeout);
            if (typeof token !== "string" || !token) throw new Error("Background verification failed. Please try again.");
            resolve({ website: read().website, token: token });
          }).catch(function (err) { clearTimeout(timeout); reject(err); });
        });
      });
    },
    reset: function () {} // Tokens are never reused; execute runs on every submit.
  };
})();
