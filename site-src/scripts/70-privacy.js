  /* ---- privacy: copy buttons for the verification commands ------------------------------------------------ */
  function setupCopyButtons() {
    all("[data-copy]").forEach(function (button) {
      var source = document.getElementById(button.getAttribute("data-copy"));
      if (!source) return;
      var label = button.textContent;
      var timer = 0;
      function show(text) {
        button.textContent = text;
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
  modules.push(["copy", setupCopyButtons]);
