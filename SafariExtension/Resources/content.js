/* SaneBar Safari Web Extension — content script (document_start).
 * Injects declarative CSS immediately to prevent Shorts/Reels flash, redirects
 * YouTube /shorts/ links to /watch?v=, and applies dynamic SPA DOM hiding.
 */
(function () {
  "use strict";

  const ext = typeof browser !== "undefined" ? browser : chrome;
  const Engine = globalThis.SaneBarEngine;
  if (!Engine) return;

  const STYLE_ID = "sanebar-active-rules";
  const REDIRECT_KEY = "sanebar-last-redirect";
  const STAYED_MS = 3000;
  let currentRuleset = null;
  let currentSettings = Engine.normalizeSettings(null);
  let currentSiteId = null;
  let mutationTimer = null;

  function ensureStyleElement() {
    let style = document.getElementById(STYLE_ID);
    if (!style) {
      style = document.createElement("style");
      style.id = STYLE_ID;
      style.setAttribute("data-sanebar", "1");
      (document.head || document.documentElement).appendChild(style);
    }
    return style;
  }

  function maybeRedirect() {
    if (!currentRuleset) return false;
    const nextUrl = Engine.getRedirectUrl(location.href, currentSettings, currentRuleset, new Date());
    if (!nextUrl || nextUrl === location.href) return false;
    // YouTube's phone site sometimes sends /watch straight back to /shorts/. Try once, then stay.
    // No time limit: a slow bounce must settle too.
    try {
      if (sessionStorage.getItem(REDIRECT_KEY) === nextUrl) return false;
      sessionStorage.setItem(REDIRECT_KEY, nextUrl);
    } catch {
      return false; // Without storage a loop cannot be noticed, so leave the page alone.
    }
    location.replace(nextUrl);
    return true;
  }

  function applyAll() {
    if (!currentRuleset) return;
    currentSiteId = Engine.matchSiteForHost(location.hostname, currentRuleset);
    if (!currentSiteId) return;
    if (maybeRedirect()) return;

    const css = Engine.buildActiveCss(currentSiteId, currentSettings, currentRuleset, new Date(), location.pathname);
    const style = ensureStyleElement();
    if (style.textContent !== css) {
      style.textContent = css;
    }

    if (document.body) {
      Engine.applyDynamicDomRules(document, currentSiteId, currentSettings, currentRuleset, new Date());
    }
  }

  function scheduleDynamicSweep() {
    if (mutationTimer !== null) return;
    mutationTimer = setTimeout(() => {
      mutationTimer = null;
      applyAll();
    }, 150);
  }

  function installSpaHooks() {
    const origPush = history.pushState;
    const origReplace = history.replaceState;
    history.pushState = function (...args) {
      const res = origPush.apply(this, args);
      scheduleDynamicSweep();
      return res;
    };
    history.replaceState = function (...args) {
      const res = origReplace.apply(this, args);
      scheduleDynamicSweep();
      return res;
    };
    window.addEventListener("popstate", scheduleDynamicSweep, { passive: true });
    window.addEventListener("yt-navigate-finish", scheduleDynamicSweep, { passive: true });
    document.addEventListener("DOMContentLoaded", applyAll, { once: true });

    const observer = new MutationObserver(() => {
      scheduleDynamicSweep();
    });
    observer.observe(document.documentElement, { childList: true, subtree: true });

    // Re-evaluate Focus Hours every 60 seconds
    setInterval(applyAll, 60000);
  }

  async function init() {
    try {
      const rulesUrl = ext.runtime.getURL("rules.json");
      const resp = await fetch(rulesUrl);
      currentRuleset = await resp.json();
    } catch {
      return;
    }

    try {
      const stored = await ext.storage.local.get("sanebarSettings");
      if (stored && stored.sanebarSettings) {
        currentSettings = Engine.normalizeSettings(stored.sanebarSettings);
      }
    } catch {
      currentSettings = Engine.normalizeSettings(null);
    }

    // Ask background to refresh from native Swift container app (App Group / iCloud)
    try {
      const reply = await ext.runtime.sendMessage({ type: "getSettings" });
      if (reply && reply.settings) {
        currentSettings = Engine.normalizeSettings(reply.settings);
      }
    } catch {
      // Fallback to cached local settings
    }

    applyAll();
    installSpaHooks();
    // A video page that is still open was not sent back, so its Short may redirect again next time.
    if (location.pathname === "/watch") {
      setTimeout(() => {
        try { sessionStorage.removeItem(REDIRECT_KEY); } catch { /* storage is off */ }
      }, STAYED_MS);
    }

    ext.storage.onChanged.addListener((changes, area) => {
      if (area === "local" && changes.sanebarSettings) {
        currentSettings = Engine.normalizeSettings(changes.sanebarSettings.newValue);
        applyAll();
      }
    });
  }

  init();
})();
