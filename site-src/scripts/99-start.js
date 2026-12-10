  function start() {
    modules.forEach(function (module) { run(module[0], module[1]); });
    schedule();
    // Switching reduced motion on while the page is open: drop every scroll-driven value so the static layout shows.
    onMotionChange(function () {
      if (!motionQuery.matches) return;
      all("[data-scene], [data-scrub]").forEach(function (el) { el.style.removeProperty("--p"); });
      active.length = 0;
    });
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
  else start();
})();
