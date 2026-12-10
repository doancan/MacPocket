/* Generated from site-src/scripts/00-core.js by scripts/site/build-changelog.py; edit that, not this. */
/* MacPocket site script, loaded with defer. The boot script in <head> (00-boot.js) has already marked <html> as
   scripted (.js) and applied a chosen colour scheme before the first paint, so animated states are hidden by the
   stylesheet only when this file will run.

   Every page is complete without it. It only adds motion, the Features menu and small demos:
     menu     the Features panel (a dropdown on wide screens, a full-height sheet on phones)
     pops     the bar's Language and Appearance menus
     theme    Light, Dark or System, from the Appearance menu or the phone sheet
     scenes   one requestAnimationFrame loop writes each visible scene's scroll progress to --p (the CSS maps it)
     flip     measures where a scene's moving parts start and end (--dx, --dy, --s)
     reveal   one-shot fade-up when a block reaches 85 % of the viewport
     count    numbers that count up once, or follow a scene's progress
     play     small drawings that play once when they come into view, and again on hover or focus
     plus the shared demos (filters, disclosures, the treemap list, the eject button).
   A page's own script (site-src/scripts/NN-<page>.js, also deferred, so it runs after this one and before
   DOMContentLoaded) registers its modules with window.MacPocket.register(name, setup) and uses the helpers there.
   Each module runs in its own try/catch so one failure cannot take the others down. Styles are only ever set
   through classes and custom properties (the Content-Security-Policy forbids inline style attributes). */
(function () {
  "use strict";
  var root = document.documentElement;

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
    // Read again once everything has loaded: an early read can see a layout that is not final yet (seen in WebKit).
    window.addEventListener("load", function () { readPins(); schedule(); });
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

  /* ---- play once: small drawings that play when they come into view (WCAG 2.2.2) -------------------------- */
  /* A [data-play-once] group holds [data-play] items whose drawing animates once, in under five seconds, when the
     item is first on screen, and rests on its last frame, which is also its unanimated state: without JavaScript or
     with reduced motion the drawing simply shows its answer. Hovering or focusing an item plays it again. The
     stylesheet holds every animation at its first frame while the group is armed and the item is not playing. */

  function setupPlayOnce() {
    var groups = all("[data-play-once]");
    if (!groups.length || !motionOK() || !("IntersectionObserver" in window)) return;
    // Start over: is-reset drops the animations for one style pass, so they begin again from their first frame.
    function play(item) {
      item.classList.add("is-reset");
      void item.offsetWidth;
      item.classList.remove("is-reset");
      item.classList.add("is-playing");
    }
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        observer.unobserve(entry.target);
        play(entry.target);
      });
    }, { threshold: 0.45 });
    groups.forEach(function (group) {
      group.classList.add("is-armed");
      all("[data-play]", group).forEach(function (item) {
        observer.observe(item);
        var replay = function () { if (item.classList.contains("is-playing")) play(item); };
        item.addEventListener("pointerenter", replay);
        item.addEventListener("focusin", replay);
      });
    });
    // Reduced motion switched on while the page is open: drop the armed state, so every drawing shows its answer.
    onMotionChange(function () { if (!motionOK()) groups.forEach(function (group) { group.classList.remove("is-armed"); }); });
  }

  /* ---- chrome: one open panel at a time ------------------------------------------------------------------- */
  /* The Features panel and the bar's menus close each other: opening one closes whichever is open. */

  var openPanels = [];   // {close: fn}
  function closeOtherPanels(except) {
    openPanels.slice().forEach(function (panel) { if (panel !== except) panel.close(false); });
  }

  // A panel's opening and closing is a class, so the stylesheet can run it both ways and a reversal half-way simply
  // turns back from where it is. `hidden` follows once the closing has finished; while closing it takes no input.
  function presence(panel, duration) {
    var timer = null;
    return {
      show: function () {
        clearTimeout(timer);
        panel.removeAttribute("inert");
        panel.hidden = false;
        void panel.offsetWidth; // the closed state must be laid out for the transition to start from it
        panel.classList.add("is-open");
      },
      hide: function () {
        panel.classList.remove("is-open");
        panel.setAttribute("inert", "");
        clearTimeout(timer);
        timer = setTimeout(function () {
          if (panel.classList.contains("is-open")) return;
          panel.hidden = true;
          panel.removeAttribute("inert");
        }, duration);
      },
      isOpen: function () { return panel.classList.contains("is-open"); }
    };
  }

  // A link that stands in for a button without JavaScript becomes that button: same class and children.
  function linkToButton(link, attributes) {
    var button = document.createElement("button");
    button.type = "button";
    button.className = link.className;
    Object.keys(attributes).forEach(function (name) { if (attributes[name] !== null) button.setAttribute(name, attributes[name]); });
    while (link.firstChild) button.appendChild(link.firstChild);
    link.parentNode.replaceChild(button, link);
    return button;
  }

  /* ---- menu: the Features panel ---------------------------------------------------------------------------- */

  // Without this module the triggers are links to the same list on the home page. Here they become buttons that open
  // the panel in place: focus moves into it and stays there (Tab wraps), Escape, the close button, an outside click
  // or a link inside close it, and focus returns to the button that opened it. Arrow keys move between the rows.
  function setupMenu() {
    var menu = document.getElementById("menu");
    if (!menu) return;
    var bar = document.querySelector(".bar");
    var opener = null;
    var state = presence(menu, 320);
    var self = { close: function (returnFocus) { close(returnFocus); } };
    var buttons = all("[data-menu]").map(function (link) {
      var button = linkToButton(link, {
        "aria-expanded": "false", "aria-controls": "menu",
        "aria-label": link.getAttribute("aria-label"), "aria-current": link.getAttribute("aria-current")
      });
      button.addEventListener("click", function () { if (state.isOpen()) close(true); else open(button); });
      return button;
    });
    // The panel grows out of the Features button: its centre, measured, is where the scale starts from.
    function anchor(button) {
      var panel = menu.querySelector(".menu__panel");
      var from = button.getBoundingClientRect(), box = panel.getBoundingClientRect();
      if (box.width) panel.style.setProperty("--origin-x", (from.left + from.width / 2 - box.left).toFixed(0) + "px");
    }
    function close(returnFocus) {
      if (!state.isOpen()) return;
      state.hide();
      root.classList.remove("menu-open");
      setOutsideInert(false);
      buttons.forEach(function (button) { button.setAttribute("aria-expanded", "false"); });
      document.removeEventListener("keydown", onKey, true);
      document.removeEventListener("pointerdown", onOutside, true);
      openPanels.splice(openPanels.indexOf(self), 1);
      if (returnFocus && opener) opener.focus();
      opener = null;
    }
    // While the panel is open the rest of the page is inert, so a screen reader's cursor stays in it as Tab does.
    function setOutsideInert(on) {
      Array.prototype.forEach.call(document.body.children, function (el) {
        if (el === bar || el.tagName === "SCRIPT") return;
        if (on) el.setAttribute("inert", ""); else el.removeAttribute("inert");
      });
      // In the bar, everything but the button that toggles the panel.
      all(".bar__in a, .bar__in button").forEach(function (el) {
        if (buttons.indexOf(el) >= 0 || el.closest(".pop__panel")) return;
        if (on) el.setAttribute("inert", ""); else el.removeAttribute("inert");
      });
    }
    function focusables() {
      return all("a[href], button", menu).filter(function (el) { return el.offsetParent !== null || el === document.activeElement; });
    }
    function open(button) {
      closeOtherPanels(self);
      opener = button;
      state.show();
      anchor(button);
      openPanels.push(self);
      root.classList.add("menu-open");
      setOutsideInert(true);
      button.setAttribute("aria-expanded", "true");
      document.addEventListener("keydown", onKey, true);
      document.addEventListener("pointerdown", onOutside, true);
      var current = menu.querySelector("[aria-current='page']");
      (current && current.offsetParent !== null ? current : focusables()[0]).focus();
    }
    function onOutside(event) {
      if (menu.querySelector(".menu__panel").contains(event.target)) return;
      if (buttons.indexOf(event.target.closest && event.target.closest("button")) >= 0) return;
      close(false);
    }
    function onKey(event) {
      if (event.key === "Escape") { event.preventDefault(); close(true); return; }
      var items = focusables();
      var at = items.indexOf(document.activeElement);
      if (event.key === "Tab") {
        if (event.shiftKey && at <= 0) { event.preventDefault(); items[items.length - 1].focus(); }
        else if (!event.shiftKey && at === items.length - 1) { event.preventDefault(); items[0].focus(); }
        else if (at < 0) { event.preventDefault(); items[0].focus(); }
        return;
      }
      var rows = items.filter(function (el) { return el.closest(".menu__groups"); });
      var row = rows.indexOf(document.activeElement);
      var step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
      if (step && row >= 0) { event.preventDefault(); rows[(row + step + rows.length) % rows.length].focus(); }
      else if (event.key === "Home" && row >= 0) { event.preventDefault(); rows[0].focus(); }
      else if (event.key === "End" && row >= 0) { event.preventDefault(); rows[rows.length - 1].focus(); }
    }
    menu.querySelector(".menu__close").addEventListener("click", function () { close(true); });
    // A link to a place on this page (or this page itself) leaves the panel open over it otherwise.
    all("a", menu).forEach(function (link) { link.addEventListener("click", function () { close(false); }); });
    // The sheet is a phone layout; rotating or resizing to a wide window turns it into the dropdown, which is fine,
    // but a bar that scrolls away (short windows) would leave the dropdown floating: close it.
    window.addEventListener("resize", function () { if (bar && bar.getBoundingClientRect().bottom < 0) close(false); });
  }

  /* ---- pop: the bar's Language and Appearance menus ------------------------------------------------------- */

  // A trigger ([data-pop-trigger]) and its panel. Enter, Space or ArrowDown on the trigger opens the panel on the
  // checked item, ArrowUp on the last; inside, arrow keys, Home and End move, Escape closes and returns focus to the
  // trigger, Tab moves on and closes it, as does a click outside or a choice. The language trigger is a link to the
  // other language without JavaScript; here it becomes the button.
  function setupPops() {
    all("[data-pop]").forEach(function (pop) {
      var panel = pop.querySelector(".pop__panel");
      var trigger = pop.querySelector("[data-pop-trigger]");
      if (!panel || !trigger) return;
      if (trigger.tagName === "A") {
        trigger = linkToButton(trigger, {
          "data-pop-trigger": "", "aria-controls": panel.id, "aria-expanded": "false",
          "aria-label": trigger.getAttribute("data-pop-label")
        });
      }
      var state = presence(panel, 200);
      var self = { close: function (returnFocus) { close(returnFocus); } };
      function items() { return all(".pop__item", panel); }
      function chosen() {
        return items().filter(function (item) {
          return item.getAttribute("aria-checked") === "true" || item.getAttribute("aria-current") === "true";
        })[0];
      }
      function open(focus) {
        if (state.isOpen()) return;
        closeOtherPanels(self);
        state.show();
        openPanels.push(self);
        trigger.setAttribute("aria-expanded", "true");
        document.addEventListener("pointerdown", onOutside, true);
        var list = items();
        var target = focus === "last" ? list[list.length - 1] : (chosen() || list[0]);
        if (target) target.focus();
      }
      function close(returnFocus) {
        if (!state.isOpen()) return;
        state.hide();
        openPanels.splice(openPanels.indexOf(self), 1);
        trigger.setAttribute("aria-expanded", "false");
        document.removeEventListener("pointerdown", onOutside, true);
        if (returnFocus) trigger.focus();
      }
      function onOutside(event) {
        if (pop.contains(event.target)) return;
        close(false);
      }
      trigger.addEventListener("click", function () { if (state.isOpen()) close(false); else open(); });
      trigger.addEventListener("keydown", function (event) {
        if (event.key === "ArrowDown") { event.preventDefault(); open(); }
        else if (event.key === "ArrowUp") { event.preventDefault(); open("last"); }
        else if (event.key === "Escape" && state.isOpen()) { event.preventDefault(); close(true); }
      });
      panel.addEventListener("keydown", function (event) {
        var list = items();
        var at = list.indexOf(document.activeElement);
        var step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
        if (event.key === "Escape") { event.preventDefault(); close(true); }
        else if (step) { event.preventDefault(); list[(at + step + list.length) % list.length].focus(); }
        else if (event.key === "Home") { event.preventDefault(); list[0].focus(); }
        else if (event.key === "End") { event.preventDefault(); list[list.length - 1].focus(); }
        else if (event.key === "Tab") close(false);
      });
      // Focus leaving the menu any other way (a click elsewhere in the bar, a screen reader's cursor) closes it too.
      pop.addEventListener("focusout", function (event) {
        if (event.relatedTarget && !pop.contains(event.relatedTarget)) close(false);
      });
      items().forEach(function (item) { item.addEventListener("click", function () { if (item.tagName === "BUTTON") close(true); }); });
    });
  }

  /* ---- theme: Light, Dark or System, in the bar's Appearance menu and the phone sheet ---------------------- */

  // The boot script has applied a stored choice before the first paint (window.MacPocketPrefs). With none stored the
  // page follows the system, and System is the checked choice. The bar's button shows the scheme in use (CSS).
  function setupTheme() {
    var prefs = window.MacPocketPrefs;
    var controls = all("[data-theme-set]");
    if (!prefs || !controls.length) return;
    function mark() {
      var now = prefs.theme() || "system";
      controls.forEach(function (control) {
        var on = String(control.getAttribute("data-theme-set") === now);
        control.setAttribute(control.getAttribute("role") === "menuitemradio" ? "aria-checked" : "aria-pressed", on);
      });
    }
    controls.forEach(function (control) {
      control.addEventListener("click", function () {
        prefs.setTheme(control.getAttribute("data-theme-set"));
        mark();
        document.dispatchEvent(new CustomEvent("macpocket:theme"));
      });
    });
    mark();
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
    all("main button[aria-controls][aria-expanded]").forEach(function (button) {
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
    document.addEventListener("macpocket:theme", update);
    crops.forEach(function (crop) { var img = crop.querySelector("img"); if (img) img.addEventListener("load", update); });
  }

  // Modules run in this order on DOMContentLoaded; a page's script adds its own through register().
  var modules = [
    ["menu", setupMenu], ["pops", setupPops], ["theme", setupTheme], ["scenes", setupScenes], ["flip", setupFlips],
    ["scrub counts", setupScrubCounts], ["reveal", setupReveals], ["count", setupCounts], ["play once", setupPlayOnce],
    ["filters", setupFilters], ["disclosures", setupDisclosures], ["linked highlight", setupLinkedHighlight],
    ["answers", setupAnswers], ["crops", setupCrops], ["scene focus", setupSceneFocus]
  ];

  var started = false;
  function start() {
    started = true;
    modules.forEach(function (module) { run(module[0], module[1]); });
    schedule();
    // Switching reduced motion on while the page is open: drop every scroll-driven value so the static layout shows.
    onMotionChange(function () {
      if (!motionQuery.matches) return;
      all("[data-scene], [data-scrub]").forEach(function (el) { el.style.removeProperty("--p"); });
      active.length = 0;
    });
  }

  // What a page's own script may use. A module registered after start (a script that arrived late) runs at once.
  window.MacPocket = {
    register: function (name, setup) {
      if (started) { run(name, setup); schedule(); } else modules.push([name, setup]);
    },
    all: all, clamp: clamp, motionOK: motionOK, onMotionChange: onMotionChange,
    formatNumber: formatNumber, formatPercent: formatPercent, onProgress: onProgress, lang: lang
  };

  // Deferred scripts run before DOMContentLoaded, so the page's own script has registered by the time this fires.
  if (document.readyState === "complete") start();
  else document.addEventListener("DOMContentLoaded", start);
})();
