/* Generated from site-src/scripts/34-stats-bar.js by scripts/site/build-changelog.py; edit that, not this. */
(function (mp) {
  "use strict";
  if (!mp) return;  // the core script did not load: the page stays as it is without scripts
  var all = mp.all, formatPercent = mp.formatPercent;

  /* ---- page: Stats Bar -------------------------------------------------------------------------------------- */

  /* The Stats Bar demo: a layout switch and a CPU slider over the app's default CPU thresholds (warning 70, critical
     90, reached at or above, as MenuBarValue.defaultThresholds). Without JS the page shows the 82% warning state. */
  function setupMonitorStatsBar() {
    var demo = document.querySelector("[data-mn-statsbar]");
    if (!demo) return;
    var bar = demo.querySelector("[data-mn-bar]");
    var slider = demo.querySelector("[data-mn-cpu]");
    var output = demo.querySelector("[data-mn-cpu-output]");
    var cpuText = demo.querySelector("[data-mn-cpu-text]");
    var status = demo.querySelector("[data-mn-cpu-status]");
    var layoutButtons = all("[data-mn-layout]", demo);
    var warning = 70, critical = 90;
    var shownLevel = null;
    function levelOf(value) { return value >= critical ? "critical" : value >= warning ? "warning" : "normal"; }
    function apply(announce) {
      var value = parseInt(slider.value, 10);
      var level = levelOf(value);
      var text = formatPercent(value);
      demo.style.setProperty("--v", value);
      bar.classList.toggle("mn-level--warning", level === "warning");
      bar.classList.toggle("mn-level--critical", level === "critical");
      output.textContent = text;
      cpuText.textContent = text;
      if (announce || level !== shownLevel) {
        status.textContent = status.getAttribute("data-" + level).replace("{value}", text);
        shownLevel = level;
      }
    }
    slider.addEventListener("input", function () { apply(false); });
    slider.addEventListener("change", function () { apply(true); });
    layoutButtons.forEach(function (button) {
      button.addEventListener("click", function () {
        var grouped = button.getAttribute("data-mn-layout") === "grouped";
        bar.classList.toggle("mn-bar--grouped", grouped);
        layoutButtons.forEach(function (other) { other.setAttribute("aria-pressed", String(other === button)); });
      });
    });
    apply(true);
  }

  mp.register("stats bar thresholds", setupMonitorStatsBar);
})(window.MacPocket);
