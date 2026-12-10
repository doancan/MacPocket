/* Generated from site-src/scripts/70-privacy.js by scripts/site/build-changelog.py; edit that, not this. */
(function (mp) {
  "use strict";
  if (!mp) return;  // the core script did not load: the page stays as it is without scripts
  var all = mp.all;

  /* ---- privacy: copy buttons for the verification commands ------------------------------------------------ */
  function setupCopyButtons() {
    all("[data-copy]").forEach(function (button) {
      var source = document.getElementById(button.getAttribute("data-copy"));
      if (!source) return;
      var label = button.textContent;
      var timer = 0;
      // The label change is visual; a polite status next to the button tells screen reader users too.
      var status = document.createElement("span");
      status.className = "visually-hidden";
      status.setAttribute("role", "status");
      button.parentNode.appendChild(status);
      function show(text) {
        button.textContent = text;
        status.textContent = text;
        window.clearTimeout(timer);
        timer = window.setTimeout(function () { button.textContent = label; }, 2400);
      }
      button.addEventListener("click", function () {
        if (!navigator.clipboard || !navigator.clipboard.writeText) { show(button.getAttribute("data-failed")); return; }
        navigator.clipboard.writeText(source.textContent).then(
          function () { show(button.getAttribute("data-copied")); },
          function () { show(button.getAttribute("data-failed")); }
        );
      });
    });
  }
  mp.register("copy", setupCopyButtons);
})(window.MacPocket);
