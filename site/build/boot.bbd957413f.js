/* Generated from site-src/scripts/00-boot.js by scripts/site/build-changelog.py; edit that, not this. */
/* MacPocket boot script: the only script in <head> without defer, so it runs before the first paint. It
     - marks <html> as scripted (.js), so animated states are hidden by the stylesheet only when the core script runs;
     - applies the colour scheme the visitor chose in the bar's Appearance menu (<html data-theme>, theme-color), else
       the stylesheet follows the system, and preloads a first-screen app render in that scheme;
     - sends a first visit to the same page in the visitor's language (any tr* language: Turkish, else English), once
       and only when nothing says otherwise: no language chosen with the switch yet, not arriving from this site, not
       a crawler, and the page has that language (its <link rel="alternate" hreflang>, read from the head above).
   Choices live in localStorage. Where it is blocked a choice could not be kept, so there is no redirect at all.
   The core script uses window.MacPocketPrefs to apply and save a new scheme, or to go back to the system's. */
(function () {
  "use strict";
  var root = document.documentElement;
  root.classList.add("js");

  var THEME_KEY = "macpocket.theme";
  var LANG_KEY = "macpocket.lang";
  var THEMES = { light: true, dark: true };
  var LANGS = { en: true, tr: true };
  // Search engines render pages with scripts; a language redirect there would hide one language from the index.
  // Also Google's test tools (InspectionTool, GoogleOther) and headless browsers, which tools drive.
  var CRAWLER = /bot|crawl|spider|slurp|preview|facebookexternalhit|lighthouse|google|inspectiontool|headless/i;

  function read(key) {
    try { return window.localStorage.getItem(key); } catch (error) { return null; }
  }
  function save(key, value) {
    try { window.localStorage.setItem(key, value); return true; } catch (error) { return false; }
  }
  function forget(key) {
    try { window.localStorage.removeItem(key); } catch (error) { /* blocked storage: nothing was kept */ }
  }
  var storable = (function () {
    try { window.localStorage.setItem("macpocket.probe", "1"); window.localStorage.removeItem("macpocket.probe"); return true; }
    catch (error) { return false; }
  })();

  // The theme-color metas carry each scheme's canvas for their media query; a choice paints both with its own, and
  // going back to the system's puts each meta's own canvas back.
  var metas = Array.prototype.slice.call(document.querySelectorAll('meta[name="theme-color"]'));
  var canvas = {};
  metas.forEach(function (meta) {
    meta.setAttribute("data-canvas", meta.content);
    canvas[/dark/.test(meta.media) ? "dark" : "light"] = meta.content;
  });
  function applyTheme(theme) {
    if (THEMES[theme]) {
      root.setAttribute("data-theme", theme);
      metas.forEach(function (meta) { if (canvas[theme]) meta.content = canvas[theme]; });
      return;
    }
    root.removeAttribute("data-theme");
    metas.forEach(function (meta) { meta.content = meta.getAttribute("data-canvas"); });
  }
  if (THEMES[read(THEME_KEY)]) applyTheme(read(THEME_KEY));

  // A first-screen app render: preload the scheme in use only (both pictures are lazy, so the browser would find it
  // late), from the srcsets the build put in the head.
  var hint = document.querySelector('meta[name="macpocket-preload"]');
  if (hint) {
    var scheme = root.getAttribute("data-theme") || (window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light");
    var preload = document.createElement("link");
    preload.rel = "preload";
    preload.as = "image";
    preload.type = "image/avif";
    preload.setAttribute("imagesrcset", hint.getAttribute("data-" + scheme));
    preload.setAttribute("imagesizes", hint.getAttribute("data-sizes"));
    preload.setAttribute("fetchpriority", "high");
    document.head.appendChild(preload);
  }

  // A language link (the bar's menu, the phone sheet, the footer) records the choice before the browser follows it.
  function onLanguageLink(event) {
    var link = event.target && event.target.closest ? event.target.closest("a[data-lang]") : null;
    if (link && LANGS[link.getAttribute("data-lang")]) save(LANG_KEY, link.getAttribute("data-lang"));
  }
  document.addEventListener("click", onLanguageLink, true);
  document.addEventListener("auxclick", onLanguageLink, true);

  function fromThisSite() {
    if (!document.referrer) return false;
    try { return new URL(document.referrer).origin === location.origin; } catch (error) { return false; }
  }
  function preferred() {
    var list = navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language || ""];
    for (var i = 0; i < list.length; i += 1) if (/^tr\b/i.test(list[i])) return "tr";
    return "en";
  }
  function redirect() {
    if (!storable || read(LANG_KEY) || fromThisSite() || CRAWLER.test(navigator.userAgent)) return;
    var wanted = preferred();
    if (wanted === root.lang) return;
    var link = document.querySelector('link[rel="alternate"][hreflang="' + wanted + '"]');
    if (!link) return;
    // The alternates are absolute production URLs; only their path is used, so a preview or local copy stays put.
    var path = new URL(link.href, location.href).pathname;
    if (path === location.pathname) return;
    root.classList.add("is-leaving");
    // Shown again if the navigation is stopped, or the page comes back from the back-forward cache.
    var show = function () { root.classList.remove("is-leaving"); };
    window.setTimeout(show, 3000);
    window.addEventListener("pageshow", show);
    location.replace(path + location.search + location.hash);
  }
  redirect();

  // theme() is "light", "dark", or null while the page follows the system; setTheme("system") goes back to that.
  window.MacPocketPrefs = {
    theme: function () { return root.getAttribute("data-theme"); },
    setTheme: function (theme) {
      applyTheme(theme);
      if (THEMES[theme]) save(THEME_KEY, theme);
      else forget(THEME_KEY);
    }
  };
})();
