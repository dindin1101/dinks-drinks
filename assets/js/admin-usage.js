/* Admin-only, on-demand project usage estimate. No service-role key in browser. */
(function () {
  "use strict";
  var D = window.DND;
  var $ = function (id) { return document.getElementById(id); };
  var busy = false;
  function showMeter(id, bytes, limit) {
    var percent = bytes / limit * 100;
    $(id).value = Math.min(100, percent);
    $(id).className = percent >= 90 ? "usage-danger" : percent >= 80 ? "usage-warning" : "";
    $(id + "Text").textContent = (bytes / 1000000).toFixed(1) + " MB / " + (limit / 1000000) + " MB reference · " + percent.toFixed(1) + "%";
    return percent;
  }
  function refresh() {
    if (busy || !$("usageMeters")) return;
    busy = true;
    $("usageMeters").hidden = true;
    $("usageStatus").textContent = "Checking usage…";
    D.getSupabase().then(function (sb) {
      if (!sb) throw new Error("Demo mode");
      return sb.rpc("admin_usage_estimate");
    }).then(function (res) {
      if (res.error || !res.data) throw new Error("Unavailable");
      var data = res.data;
      var storage = Number(data.storage_bytes), database = Number(data.database_bytes);
      if (!isFinite(storage) || !isFinite(database) || storage < 0 || database < 0 || data.storage_bytes == null || data.database_bytes == null) throw new Error("Invalid usage");
      var highest = Math.max(showMeter("storageUsage", storage, 1000000000), showMeter("databaseUsage", database, 500000000));
      $("usageMeters").hidden = false;
      $("usageStatus").textContent = (highest >= 90 ? "Urgent: estimated usage is at least 90% of a Free-plan reference limit. Review Supabase Usage and arrange capacity before new uploads/bookings are affected." : highest >= 80 ? "Warning: estimated usage is at least 80% of a Free-plan reference limit. Plan an upgrade or secure archive." : "Estimated usage is below 80% of Free-plan reference limits.") +
        (Number(data.storage_missing_sizes) > 0 ? " Some file sizes are missing; file storage may be underestimated." : "") +
        " Checked just now. Refresh to check again.";
    }).catch(function () {
      $("usageMeters").hidden = true;
      $("usageStatus").textContent = "Usage unavailable—not zero. Check your admin login and apply the admin usage SQL update, or check Supabase Usage directly.";
    }).then(function () { busy = false; });
  }
  document.addEventListener("DOMContentLoaded", function () {
    window.ADMIN.requireLogin(function () {
      refresh();
      $("refreshBtn").addEventListener("click", refresh);
    });
  });
})();
