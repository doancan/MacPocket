/* Generated from site-src/scripts/30-monitor.js by scripts/site/build-changelog.py; edit that, not this. */
(function (mp) {
  "use strict";
  var all = mp.all, formatNumber = mp.formatNumber, formatPercent = mp.formatPercent, motionOK = mp.motionOK, onMotionChange = mp.onMotionChange;

  /* ---- page: Monitor ---------------------------------------------------------------------------------------- */

  /* The hero's "CPU and GPU usage" chart: 60 one-second samples that move while the chart is on screen, the page is
     visible, motion is welcome and the visitor has not paused it (WCAG 2.2.2). The HTML holds the same first frame. */
  function setupMonitorLive() {
    var figure = document.querySelector("[data-mn-live]");
    if (!figure) return;
    var samples = 60, width = 600, baseline = 220, pxPerPercent = 2;
    var paths = {};
    all("[data-mn-path]", figure).forEach(function (el) { paths[el.getAttribute("data-mn-path")] = el; });
    var summary = figure.querySelector("[data-mn-live-summary]");
    var cpuReadout = figure.querySelector("[data-mn-live-cpu]");
    var toggle = figure.querySelector("[data-mn-live-toggle]");
    var round = function (value) { return Math.round(value * 10) / 10; };
    var user = [], system = [], gpu = [];
    for (var i = 0; i < samples; i += 1) {
      user.push(round(10.7 + 3.2 * Math.sin(i / 7) + 1.2 * Math.sin(i / 2.3)));
      system.push(round(4.6 + 0.9 * Math.sin(i / 5 + 1)));
      gpu.push(round(34 + 1.6 * Math.sin(i / 4) + 0.8 * Math.sin(i / 1.7)));
    }
    user[samples - 1] = 10.7; system[samples - 1] = 4.6; gpu[samples - 1] = 34;

    function x(index) { return round(index * width / (samples - 1)); }
    function y(value) { return round(baseline - value * pxPerPercent); }
    function points(values) { return values.map(function (value, index) { return x(index) + " " + y(value); }); }
    function area(top, bottom) { return "M" + points(top).join(" L") + " L" + points(bottom).reverse().join(" L") + "Z"; }
    function walk(value, centre, spread, min, max) {
      var next = value + (Math.random() - 0.5) * spread + (centre - value) * 0.15;
      return round(Math.min(max, Math.max(min, next)));
    }
    function percent(value) { return formatPercent(formatNumber(value, 1)); }
    function render() {
      var total = user.map(function (value, index) { return value + system[index]; });
      var zero = system.map(function () { return 0; });
      paths.user.setAttribute("d", area(total, system));
      paths.sys.setAttribute("d", area(system, zero));
      paths.userline.setAttribute("d", "M" + points(total).join(" L"));
      paths.gpu.setAttribute("d", "M" + points(gpu).join(" L"));
      var last = samples - 1;
      summary.textContent = summary.getAttribute("data-template")
        .replace("{user}", percent(user[last])).replace("{system}", percent(system[last])).replace("{gpu}", percent(gpu[last]));
      cpuReadout.textContent = percent(user[last] + system[last]);
    }
    function tick() {
      user.push(walk(user[samples - 1], 11, 3, 4, 26)); user.shift();
      system.push(walk(system[samples - 1], 4.6, 1, 2, 8)); system.shift();
      gpu.push(walk(gpu[samples - 1], 34, 3, 26, 42)); gpu.shift();
      render();
    }
    var paused = false, visible = false, timer = null;
    function update() {
      var running = motionOK() && visible && !paused && !document.hidden;
      if (running && !timer) timer = window.setInterval(tick, 1000);
      if (!running && timer) { window.clearInterval(timer); timer = null; }
    }
    new IntersectionObserver(function (entries) { visible = entries[0].isIntersecting; update(); }).observe(figure);
    document.addEventListener("visibilitychange", update);
    onMotionChange(update);
    if (toggle) {
      toggle.addEventListener("click", function () {
        paused = !paused;
        toggle.classList.toggle("is-paused", paused);
        update();
      });
    }
  }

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

  mp.register("monitor live chart", setupMonitorLive);
  mp.register("monitor stats bar", setupMonitorStatsBar);
})(window.MacPocket);
