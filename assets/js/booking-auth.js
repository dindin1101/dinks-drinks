/* Customer Google gate. Admin approval remains separate; server verifies identity. */
(function () {
  "use strict";
  var D = window.DND;
  var $ = function (id) { return document.getElementById(id); };
  window.DND_CUSTOMER_AUTH = {
    requireCustomer: function () {
      return new Promise(function (resolve) {
        var user = null;
        function status(text) { $("customerAuthStatus").textContent = text; }
        D.getSupabase().then(function (sb) {
          if (!sb && D.HAS_SUPABASE) throw new Error("Connection unavailable");
          if (!sb) {
            status("Customer demo only. No live booking or payment verification.");
            $("customerGoogleBtn").hidden = true;
            $("customerContinueBtn").hidden = false;
            $("customerContinueBtn").textContent = "Continue in demo mode";
            user = { demo: true, email: "" };
          } else {
            $("customerGoogleBtn").disabled = false;
            function signIn() {
              $("customerGoogleBtn").disabled = true;
              status("Opening Google…");
              return sb.auth.signInWithOAuth({ provider: "google", options: {
                redirectTo: location.origin + "/booking" + location.search,
                queryParams: { prompt: "select_account" }
              } }).then(function (res) { if (res.error) throw res.error; }).catch(function () {
                status("Could not start Google sign-in. Check your connection or contact the team.");
                $("customerGoogleBtn").disabled = false;
              });
            }
            $("customerGoogleBtn").addEventListener("click", signIn);
            function switchAccount() {
              $("bookingApp").hidden = true;
              $("successView").hidden = true;
              $("customerAuthGate").hidden = false;
              return sb.auth.signOut({ scope: "local" }).then(function (res) {
                if (res.error) throw res.error;
                return signIn();
              }).catch(function () { status("Could not change account. Refresh and try again."); });
            }
            $("customerSwitchBtn").addEventListener("click", switchAccount);
            $("customerChangeAccount").addEventListener("click", switchAccount);
            return sb.auth.getUser().then(function (res) {
              user = res.data && res.data.user;
              if (res.error || !user || !user.email_confirmed_at || !user.email || (!user.app_metadata || user.app_metadata.provider !== "google")) {
                user = null;
                status("Sign in with Google to continue. Any Google customer account can book; admin access stays restricted.");
                return;
              }
              $("customerLockIcon").textContent = "✓";
              $("customerLockStatus").textContent = "Account verified";
              $("customerAuthGate").classList.add("is-verified");
              $("customerGoogleBtn").hidden = true;
              $("customerSwitchBtn").hidden = false;
              $("customerContinueBtn").hidden = false;
              status("Signed in as " + user.email);
            });
          }
        }).catch(function () { status("Cannot check your account. Refresh or try again later."); });
        $("customerContinueBtn").addEventListener("click", function () {
          if (!user) return;
          $("customerAuthGate").hidden = true;
          $("bookingApp").hidden = false;
          $("customerAccountBar").hidden = !!user.demo;
          $("customerAccountEmail").textContent = user.email || "Demo mode";
          resolve(user);
        });
      });
    }
  };
})();
