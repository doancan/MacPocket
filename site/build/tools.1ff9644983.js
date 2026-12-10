/* Generated from site-src/scripts/50-tools.js by scripts/site/build-changelog.py; edit that, not this. */
(function (mp) {
  "use strict";
  var all = mp.all, formatPercent = mp.formatPercent;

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

  mp.register("tool index", setupToolIndex);
  mp.register("mixer", setupMixer);
  mp.register("case demo", setupCaseDemo);
})(window.MacPocket);
