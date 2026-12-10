/* Generated from site-src/scripts/ by scripts/site/build-changelog.py; edit those files, not this one. */
/* MacPocket site script. Loaded in <head> without defer: its first statement marks the page as scripted before the
   first paint (the stylesheet hides animated states only under .js), and the rest waits for the DOM.

   Every page is complete without this file. It only adds motion and small demos:
     scenes   one requestAnimationFrame loop writes each visible scene's scroll progress to --p (style.css maps it)
     flip     measures where a scene's moving parts start and end (--dx, --dy, --s)
     reveal   one-shot fade-up when a block reaches 85 % of the viewport
     count    numbers that count up once, or follow a scene's progress
     live     sample readings that change every few seconds, with a pause button
     gallery  paddles and play/pause for horizontal galleries
     ribbon   the sticky page navigation's keyline and current section
     plus the page demos (filters, disclosures, the treemap list, the eject button).
   Built from site-src/scripts/: 00-core.js (this part: helpers and the shared modules), one file per page that
   needs its own module (each appends to `modules`), and 99-start.js, which closes the function.
   Each module runs in its own try/catch so one failure cannot take the others down. Styles are only ever set
   through classes and custom properties (the Content-Security-Policy forbids inline style attributes). */
(function () {
  "use strict";
  var root = document.documentElement;
  root.classList.add("js");

  var motionQuery = window.matchMedia("(prefers-reduced-motion: reduce)");
  var lang = root.lang === "tr" ? "tr" : "en";
  var locale = lang === "tr" ? "tr-TR" : "en-US";

  function motionOK() { return !motionQuery.matches; }
  // Reduced motion switched on or off while the page is open: anything that runs on its own re-checks.
  function onMotionChange(listener) {
    if (motionQuery.addEventListener) motionQuery.addEventListener("change", listener);
    else if (motionQuery.addListener) motionQuery.addListener(listener);
  }
  function clamp(value) { return value < 0 ? 0 : value > 1 ? 1 : value; }
  function all(selector, scope) { return Array.prototype.slice.call((scope || document).querySelectorAll(selector)); }
  function run(name, module) {
    try { module(); } catch (error) { if (window.console) console.warn("macpocket: " + name + " disabled", error); }
  }
  // One formatter per number of decimals: scroll counters format every frame, and building one each time is slow.
  var formatters = {};
  function formatNumber(value, decimals) {
    var formatter = formatters[decimals] ||
      (formatters[decimals] = new Intl.NumberFormat(locale, { minimumFractionDigits: decimals, maximumFractionDigits: decimals }));
    return formatter.format(value);
  }
  function formatPercent(value) { return lang === "tr" ? "%" + value : value + "%"; }

  /* ---- scenes: one loop for every scroll-linked element --------------------------------------------------- */

  var tracked = [];   // {el, kind: "pin" | "pass", hooks: []}
  var active = [];
  var ticking = false;
  var frameHooks = [];

  function progressOf(item, rect, viewport) {
    if (item.kind === "pin") {
      if (!item.pinned) return 1;   // a breakpoint turned the pin off: show the finished scene
      var travel = rect.height - viewport;
      return travel > 0 ? clamp(-rect.top / travel) : 1;
    }
    // Scrub in passing: starts when the top reaches 90 % of the viewport, ends when it reaches 25 %.
    return clamp((viewport * 0.9 - rect.top) / (viewport * 0.65));
  }

  function frame() {
    ticking = false;
    var viewport = window.innerHeight;
    var rects = active.map(function (item) { return item.el.getBoundingClientRect(); });   // read everything first
    active.forEach(function (item, index) {
      var p = progressOf(item, rects[index], viewport);
      if (item.p !== undefined && Math.abs(item.p - p) < 0.0002) return;
      item.p = p;
      item.el.style.setProperty("--p", p.toFixed(4));
      var past = item.el.getAttribute("data-past");
      if (past) item.el.classList.toggle("is-past", p >= parseFloat(past));
      item.el.classList.toggle("is-done", p >= 0.985);
      item.hooks.forEach(function (hook) { hook(p); });
    });
  }
  function schedule() {
    if (!ticking) { ticking = true; window.requestAnimationFrame(frame); }
  }

  function setupScenes() {
    if (!motionOK()) return;
    all("[data-scene], [data-scrub]").forEach(function (el) {
      tracked.push({ el: el, kind: el.hasAttribute("data-scene") ? "pin" : "pass", hooks: [] });
    });
    if (!tracked.length) return;
    function readPins() {
      tracked.forEach(function (item) {
        var stage = item.el.querySelector(".scene__stage");
        item.pinned = !!stage && window.getComputedStyle(stage).position === "sticky";
      });
    }
    readPins();
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        var item = tracked.filter(function (candidate) { return candidate.el === entry.target; })[0];
        var index = active.indexOf(item);
        if (entry.isIntersecting && index < 0) active.push(item);
        if (!entry.isIntersecting && index >= 0) active.splice(index, 1);
      });
      schedule();
    }, { rootMargin: "20% 0px 20% 0px" });
    tracked.forEach(function (item) { observer.observe(item.el); });
    window.addEventListener("scroll", schedule, { passive: true });
    window.addEventListener("resize", function () { readPins(); schedule(); });
  }
  function onProgress(el, hook) {
    tracked.forEach(function (item) { if (item.el === el) item.hooks.push(hook); });
  }

  /* ---- flip: start and end positions of a scene's moving parts -------------------------------------------- */
  /* An element with data-flip="key" moves between its own box and the box of [data-flip-anchor="key"] in the same
     scene. Measured with the scene's transforms switched off (.is-measuring); style.css decides the direction. */

  function measureFlips() {
    tracked.forEach(function (item) {
      var movers = all("[data-flip]", item.el);
      if (!movers.length) return;
      item.el.classList.add("is-measuring");
      var values = movers.map(function (mover) {
        var anchor = item.el.querySelector('[data-flip-anchor="' + mover.getAttribute("data-flip") + '"]');
        if (!anchor) return null;
        var from = mover.getBoundingClientRect();
        var to = anchor.getBoundingClientRect();
        return { dx: to.left - from.left, dy: to.top - from.top, s: from.height ? to.height / from.height : 1 };
      });
      item.el.classList.remove("is-measuring");
      movers.forEach(function (mover, index) {
        var value = values[index];
        if (!value) return;
        mover.style.setProperty("--dx", value.dx.toFixed(1));
        mover.style.setProperty("--dy", value.dy.toFixed(1));
        mover.style.setProperty("--s", value.s.toFixed(4));
      });
    });
  }
  function setupFlips() {
    if (!motionOK() || !document.querySelector("[data-flip]")) return;
    measureFlips();
    var timer;
    window.addEventListener("resize", function () {
      window.clearTimeout(timer);
      timer = window.setTimeout(function () { measureFlips(); schedule(); }, 120);
    });
    window.addEventListener("load", measureFlips);
  }

  /* ---- reveal ---------------------------------------------------------------------------------------------- */

  function setupReveals() {
    var groups = all("[data-reveal]");
    if (!groups.length) return;
    groups.forEach(function (group) {
      Array.prototype.forEach.call(group.children, function (child, index) { child.style.setProperty("--i", index); });
    });
    if (!motionOK() || !("IntersectionObserver" in window)) {
      groups.forEach(function (group) { group.classList.add("is-revealed"); });
      return;
    }
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        entry.target.classList.add("is-revealed");
        observer.unobserve(entry.target);
      });
    }, { rootMargin: "0px 0px -15% 0px" });
    groups.forEach(function (group) {
      observer.observe(group);
      // A link reached by keyboard before its group scrolled into view must be visible at once.
      group.addEventListener("focusin", function () { group.classList.add("is-revealed", "is-instant"); });
    });
  }

  /* ---- count: numbers that count up once ------------------------------------------------------------------ */
  /* data-count="72" data-decimals="1" data-format="percent|plain"; the element's text is already the final value. */

  function formatCount(el, value) {
    var decimals = parseInt(el.getAttribute("data-decimals") || "0", 10);
    var text = formatNumber(value, decimals);
    return el.getAttribute("data-format") === "percent" ? formatPercent(text) : text;
  }
  function setupCounts() {
    var counters = all("[data-count]");
    if (!counters.length || !motionOK()) return;
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        observer.unobserve(entry.target);
        var el = entry.target;
        var target = parseFloat(el.getAttribute("data-count"));
        var finalText = el.textContent;
        var start = null;
        function step(now) {
          if (start === null) start = now;
          var t = clamp((now - start) / 1200);
          var eased = 1 - Math.pow(1 - t, 3);
          el.textContent = t < 1 ? formatCount(el, target * eased) : finalText;
          if (t < 1) window.requestAnimationFrame(step);
        }
        window.requestAnimationFrame(step);
      });
    }, { rootMargin: "0px 0px -15% 0px" });
    counters.forEach(function (el) { observer.observe(el); });
  }

  /* Numbers that follow a scene: data-scrub-count="21.4" data-from="0.62" data-to="0.82" (progress window). */
  function setupScrubCounts() {
    tracked.forEach(function (item) {
      var numbers = all("[data-scrub-count]", item.el);
      if (!numbers.length) return;
      var finals = numbers.map(function (el) { return el.textContent; });
      onProgress(item.el, function (p) {
        numbers.forEach(function (el, index) {
          var from = parseFloat(el.getAttribute("data-from")), to = parseFloat(el.getAttribute("data-to"));
          var k = clamp((p - from) / (to - from));
          var text = k >= 1 ? finals[index] : formatCount(el, parseFloat(el.getAttribute("data-scrub-count")) * k);
          if (el.textContent !== text) el.textContent = text;
        });
      });
    });
  }

  /* ---- live: sample readings that move, pausable (WCAG 2.2.2) --------------------------------------------- */

  function setupLive() {
    var group = document.querySelector("[data-live-group]");
    if (!group) return;
    var toggle = group.querySelector("[data-live-toggle]");
    var state = { cpu: 15, ram: 52, down: 3.8, up: 301 };
    var limits = { cpu: [11, 19, 1], ram: [51, 54, 1], down: [3.1, 4.4, 0.1], up: [280, 330, 5] };
    var paused = false, visible = false, timer = null;
    function render() {
      all("[data-live]", group).forEach(function (el) {
        var key = el.getAttribute("data-live");
        var text = key === "cpu" || key === "ram" ? formatPercent(state[key])
          : key === "down" ? "↓ " + formatNumber(state.down, 1) + " MB/s"
          : "↑ " + formatNumber(state.up, 0) + " KB/s";
        if (el.textContent !== text) el.textContent = text;
      });
    }
    function tick() {
      Object.keys(limits).forEach(function (key) {
        var min = limits[key][0], max = limits[key][1], stepSize = limits[key][2];
        var next = state[key] + (Math.round(Math.random() * 4) - 2) * stepSize;
        state[key] = Math.round(Math.min(max, Math.max(min, next)) / stepSize) * stepSize;
      });
      render();
    }
    function update() {
      var running = motionOK() && visible && !paused && !document.hidden;
      if (running && !timer) timer = window.setInterval(tick, 1600);
      if (!running && timer) { window.clearInterval(timer); timer = null; }
    }
    new IntersectionObserver(function (entries) { visible = entries[0].isIntersecting; update(); }).observe(group);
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

  /* ---- gallery --------------------------------------------------------------------------------------------- */

  function setupGalleries() {
    all("[data-gallery]").forEach(function (gallery) {
      var track = gallery.querySelector(".gallery__track");
      var previous = gallery.querySelector("[data-gallery-previous]");
      var next = gallery.querySelector("[data-gallery-next]");
      var toggle = gallery.querySelector("[data-gallery-toggle]");
      var userPaused = false, visible = false;
      function step() {
        var card = track.firstElementChild;
        return card ? card.getBoundingClientRect().width + parseFloat(getComputedStyle(track).columnGap || "20") : track.clientWidth;
      }
      function edges() {
        var max = track.scrollWidth - track.clientWidth - 2;
        // aria-disabled, not disabled: a disabled button drops keyboard focus to <body> when the end is reached.
        if (previous) previous.setAttribute("aria-disabled", String(track.scrollLeft <= 2));
        if (next) next.setAttribute("aria-disabled", String(track.scrollLeft >= max));
      }
      function scrollBehavior() { return motionOK() ? "smooth" : "auto"; }
      function page(button, direction) {
        if (!button) return;
        button.addEventListener("click", function () {
          if (button.getAttribute("aria-disabled") === "true") return;
          track.scrollBy({ left: direction * step(), behavior: scrollBehavior() });
        });
      }
      page(previous, -1);
      page(next, 1);
      track.addEventListener("scroll", edges, { passive: true });
      window.addEventListener("resize", edges);
      edges();
      function play() { gallery.classList.toggle("is-playing", visible && !userPaused && motionOK() && !document.hidden); }
      new IntersectionObserver(function (entries) { visible = entries[0].isIntersecting; play(); }, { threshold: 0.2 }).observe(gallery);
      document.addEventListener("visibilitychange", play);
      onMotionChange(play);
      if (toggle) {
        toggle.addEventListener("click", function () {
          userPaused = !userPaused;
          toggle.classList.toggle("is-paused", userPaused);
          play();
        });
      }
    });
  }

  /* ---- ribbon ---------------------------------------------------------------------------------------------- */

  function setupRibbon() {
    var ribbon = document.querySelector(".ribbon");
    if (!ribbon) return;
    var sentinel = document.createElement("div");
    sentinel.setAttribute("aria-hidden", "true");
    sentinel.className = "ribbon-sentinel";
    ribbon.parentNode.insertBefore(sentinel, ribbon);
    new IntersectionObserver(function (entries) {
      ribbon.classList.toggle("is-stuck", !entries[0].isIntersecting);
    }).observe(sentinel);

    var links = all(".ribbon__links a[href^='#']");
    var sections = links.map(function (link) { return document.getElementById(link.getAttribute("href").slice(1)); });
    if (!links.length) return;
    var current = null;
    var spy = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) { entry.target._inView = entry.isIntersecting; });
      var first = sections.filter(function (section) { return section && section._inView; })[0] || null;
      if (first === current) return;
      current = first;
      links.forEach(function (link, index) {
        if (sections[index] === current) link.setAttribute("aria-current", "true");
        else link.removeAttribute("aria-current");
      });
    }, { rootMargin: "-45% 0px -50% 0px" });
    sections.forEach(function (section) { if (section) spy.observe(section); });
  }

  /* ---- page demos ------------------------------------------------------------------------------------------ */

  // A segmented filter: buttons with data-filter="all|safe|review|manual" over items with data-tone.
  function setupFilters() {
    all("[data-filter-group]").forEach(function (group) {
      var list = document.getElementById(group.getAttribute("data-filter-group"));
      var status = document.getElementById(group.getAttribute("data-filter-status"));
      if (!list) return;
      var buttons = all("button[data-filter]", group);
      buttons.forEach(function (button) {
        button.addEventListener("click", function () {
          var wanted = button.getAttribute("data-filter");
          buttons.forEach(function (other) { other.setAttribute("aria-pressed", String(other === button)); });
          var shown = 0;
          all("[data-tone]", list).forEach(function (row) {
            var match = wanted === "all" || row.getAttribute("data-tone") === wanted;
            row.hidden = !match;
            if (match) shown += 1;
          });
          // A group heading hides when none of its rows is left.
          all("[data-filter-section]", list).forEach(function (section) {
            section.hidden = !section.querySelector("[data-tone]:not([hidden])");
          });
          if (status) {
            var template = (shown === 1 && status.getAttribute("data-template-one")) || status.getAttribute("data-template");
            status.textContent = template.replace("{count}", shown);
          }
        });
      });
    });
  }

  // Disclosure buttons: aria-expanded on the button, the controlled region toggles hidden.
  function setupDisclosures() {
    all("button[aria-controls][aria-expanded]").forEach(function (button) {
      var region = document.getElementById(button.getAttribute("aria-controls"));
      if (!region) return;
      region.hidden = button.getAttribute("aria-expanded") !== "true";
      button.addEventListener("click", function () {
        var open = button.getAttribute("aria-expanded") !== "true";
        button.setAttribute("aria-expanded", String(open));
        region.hidden = !open;
      });
    });
  }

  // Linked highlight between a list and a picture: hovering or focusing [data-link="x"] marks every [data-link="x"].
  function setupLinkedHighlight() {
    all("[data-link-scope]").forEach(function (scope) {
      function mark(key) {
        all("[data-link]", scope).forEach(function (el) { el.classList.toggle("is-linked", key !== null && el.getAttribute("data-link") === key); });
        scope.classList.toggle("has-linked", key !== null);
      }
      // Only the HTML side listens for focus: a focus listener on an SVG group would make Chromium give it a tab stop.
      all("[data-link]", scope).forEach(function (el) {
        var key = el.getAttribute("data-link");
        el.addEventListener("pointerenter", function () { mark(key); });
        el.addEventListener("pointerleave", function () { mark(null); });
        if (el instanceof SVGElement) return;
        el.addEventListener("focusin", function () { mark(key); });
        el.addEventListener("focusout", function () { mark(null); });
      });
    });
  }

  // A button that reveals a prepared answer (data-answer="id"), e.g. who holds a drive. Without JS the answer shows.
  function setupAnswers() {
    all("button[data-answer]").forEach(function (button) {
      var answer = document.getElementById(button.getAttribute("data-answer"));
      if (!answer) return;
      answer.hidden = true;
      button.addEventListener("click", function () {
        answer.hidden = false;
        answer.classList.add("is-shown");
        button.setAttribute("aria-describedby", answer.id);
      });
    });
  }

  /* ---- scene focus: a pinned layer that receives keyboard focus is scrolled into its visible moment ------- */
  /* data-focus-at="0.0" on a layer: when focus lands inside it, scroll the pinned scene to that progress, so a
     link reached with Shift+Tab is never focused while its layer has faded out. */

  function setupSceneFocus() {
    all("[data-focus-at]").forEach(function (layer) {
      var scene = layer.closest("[data-scene]");
      var stage = scene && scene.querySelector(".scene__stage");
      if (!stage) return;
      layer.addEventListener("focusin", function () {
        if (getComputedStyle(stage).position !== "sticky") return;
        var at = clamp(parseFloat(layer.getAttribute("data-focus-at")) || 0);
        var top = scene.getBoundingClientRect().top + window.pageYOffset;
        var length = scene.offsetHeight - window.innerHeight;
        window.scrollTo(0, top + at * length);
      });
    });
  }

  /* ---- crops: a crop that overflows (a phone) can be scrolled from the keyboard ---------------------------- */

  function setupCrops() {
    var crops = all("[data-crop]");
    if (!crops.length) return;
    function update() {
      crops.forEach(function (crop) {
        if (crop.scrollWidth > crop.clientWidth + 1) crop.setAttribute("tabindex", "0");
        else crop.removeAttribute("tabindex");
      });
    }
    update();
    window.addEventListener("resize", update);
    crops.forEach(function (crop) { var img = crop.querySelector("img"); if (img) img.addEventListener("load", update); });
  }

  // Modules run in this order on DOMContentLoaded. A page file adds its own with modules.push([name, setup]).
  var modules = [
    ["scenes", setupScenes], ["flip", setupFlips], ["scrub counts", setupScrubCounts], ["reveal", setupReveals],
    ["count", setupCounts], ["live", setupLive], ["gallery", setupGalleries], ["ribbon", setupRibbon],
    ["filters", setupFilters], ["disclosures", setupDisclosures], ["linked highlight", setupLinkedHighlight],
    ["answers", setupAnswers], ["crops", setupCrops], ["scene focus", setupSceneFocus]
  ];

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

  modules.push(["monitor live chart", setupMonitorLive], ["monitor stats bar", setupMonitorStatsBar]);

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
  modules.push(["network verdicts", setupNetworkVerdicts]);

  /* ---- page: Tools ---------------------------------------------------------------------------------------- */

  // Lower case without diacritics, with Turkish dotted and dotless i folded together, so "pano", "PANO" and
  // "pâno" match, and "ses mikseri" finds Volume Mixer from its Turkish name.
  function foldForSearch(text) {
    return text.toLocaleLowerCase("tr-TR").replace(/ı/g, "i").normalize("NFD").replace(/[̀-ͯ]/g, "");
  }

  // The All 26 index: a text search and a category filter that work together on the same rows.
  function setupToolIndex() {
    var index = document.querySelector("[data-tool-index]");
    if (!index) return;
    var input = index.querySelector("[data-tool-search]");
    var status = index.querySelector("[data-tool-status]");
    var buttons = all("button[data-tool-category]", index);
    var groups = all("[data-tool-group]", index);
    var rows = all("[data-tool]", index).map(function (row) {
      return { el: row, text: foldForSearch(row.textContent + " " + (row.getAttribute("data-keywords") || "")) };
    });
    var category = "all";

    function apply() {
      var query = input ? input.value.trim() : "";
      var terms = foldForSearch(query).split(/\s+/).filter(Boolean);
      var shown = 0;
      groups.forEach(function (group) {
        var inCategory = category === "all" || group.getAttribute("data-tool-group") === category;
        var visibleInGroup = 0;
        rows.forEach(function (row) {
          if (!group.contains(row.el)) return;
          var match = inCategory && terms.every(function (term) { return row.text.indexOf(term) >= 0; });
          row.el.hidden = !match;
          if (match) visibleInGroup += 1;
        });
        group.hidden = visibleInGroup === 0;
        shown += visibleInGroup;
      });
      var template = shown === 0 ? status.getAttribute(category === "all" ? "data-template-none" : "data-template-none-category")
        : shown === 1 ? status.getAttribute("data-template-one") : status.getAttribute("data-template");
      var text = template.replace("{count}", shown).replace("{query}", query);
      if (status.textContent !== text) status.textContent = text;
    }

    var timer = null;
    if (input) {
      input.addEventListener("input", function () {
        window.clearTimeout(timer);
        timer = window.setTimeout(apply, 500);   // the status is a live region: announce once typing pauses
      });
    }
    buttons.forEach(function (button) {
      button.addEventListener("click", function () {
        category = button.getAttribute("data-tool-category");
        buttons.forEach(function (other) { other.setAttribute("aria-pressed", String(other === button)); });
        apply();
      });
    });
  }

  // Volume Mixer demo: each slider's value, boost past 100 % and mute.
  function setupMixer() {
    all("[data-mixer] .tl-mixer__row").forEach(function (row) {
      var mutedText = row.closest("[data-mixer]").getAttribute("data-muted-text");
      var slider = row.querySelector("input[type=range]");
      var output = row.querySelector("output");
      var mute = row.querySelector(".tl-mixer__mute");
      if (!slider || !output) return;
      function render() {
        var muted = mute && mute.getAttribute("aria-pressed") === "true";
        var value = parseInt(slider.value, 10);
        output.textContent = muted ? mutedText : formatPercent(value);
        row.classList.toggle("is-muted", !!muted);
        row.classList.toggle("is-boost", !muted && value > 100);
        slider.setAttribute("aria-valuetext", muted ? mutedText + ", " + formatPercent(value) : formatPercent(value));
      }
      slider.addEventListener("input", function () {
        if (mute && mute.getAttribute("aria-pressed") === "true") mute.setAttribute("aria-pressed", "false");
        render();
      });
      if (mute) {
        mute.addEventListener("click", function () {
          mute.setAttribute("aria-pressed", String(mute.getAttribute("aria-pressed") !== "true"));
          render();
        });
      }
      render();
    });
  }

  // Case Converter demo: the same words under Turkish or English casing rules.
  function setupCaseDemo() {
    all("[data-case-demo]").forEach(function (demo) {
      var buttons = all("button[data-case-lang]", demo);
      buttons.forEach(function (button) {
        button.addEventListener("click", function () {
          demo.setAttribute("data-lang", button.getAttribute("data-case-lang"));
          buttons.forEach(function (other) { other.setAttribute("aria-pressed", String(other === button)); });
        });
      });
    });
  }

  modules.push(["tool index", setupToolIndex], ["mixer", setupMixer], ["case demo", setupCaseDemo]);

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
  modules.push(["copy", setupCopyButtons]);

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
