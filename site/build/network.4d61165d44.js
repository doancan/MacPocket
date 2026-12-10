/* Generated from site-src/scripts/40-network.js by scripts/site/build-changelog.py; edit that, not this. */
(function (mp) {
  "use strict";
  if (!mp) return;  // the core script did not load: the page stays as it is without scripts
  var all = mp.all;

  /* ---- Network: the verdict switch ------------------------------------------------------------------------ */
  /* Buttons with data-nw-case and aria-controls inside [data-nw-cases] show one sample verdict at a time. Without
     this script every verdict is listed, one under the other. */

  function setupNetworkVerdicts() {
    all("[data-nw-cases]").forEach(function (group) {
      var buttons = all("button[data-nw-case]", group);
      var panels = buttons.map(function (button) { return document.getElementById(button.getAttribute("aria-controls")); });
      if (!buttons.length || panels.indexOf(null) >= 0) return;
      function show(chosen, animate) {
        buttons.forEach(function (button, index) { button.setAttribute("aria-pressed", String(index === chosen)); });
        panels.forEach(function (panel, index) {
          panel.hidden = index !== chosen;
          panel.classList.toggle("is-shown", animate && index === chosen);
        });
      }
      buttons.forEach(function (button, index) {
        button.addEventListener("click", function () { show(index, true); });
      });
      show(0, false);
    });
  }
  mp.register("network verdicts", setupNetworkVerdicts);
})(window.MacPocket);
