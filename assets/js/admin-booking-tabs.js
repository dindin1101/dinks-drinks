/* Accessible view switch; booking loading, permissions and filters stay unchanged. */
(function () {
  "use strict";
  var ids = ["Queue", "Summary"];
  var tabs = ids.map(function (name) { return document.getElementById("booking" + name + "Tab"); });
  function select(index, focus) {
    ids.forEach(function (name, i) {
      var active = i === index;
      tabs[i].setAttribute("aria-selected", String(active));
      tabs[i].setAttribute("tabindex", active ? "0" : "-1");
      tabs[i].className = active ? "btn btn-dark" : "btn btn-ghost";
      document.getElementById("booking" + name + "Panel").hidden = !active;
    });
    if (focus) tabs[index].focus();
  }
  tabs.forEach(function (tab, index) {
    tab.addEventListener("click", function () { select(index, false); });
    tab.addEventListener("keydown", function (event) {
      var next;
      if (event.key === "ArrowRight" || event.key === "ArrowLeft") next = 1 - index;
      else if (event.key === "Home") next = 0;
      else if (event.key === "End") next = 1;
      else return;
      event.preventDefault(); select(next, true);
    });
  });
})();
