/* SaneBar Safari Web Extension — core deterministic rules & schedule engine.
 * Runs in both browser content/background scripts (globalThis.SaneBarEngine)
 * and Node.js ESM/CommonJS tests. Zero external dependencies, zero network calls.
 */
(function (root) {
  "use strict";

  const DEFAULT_SETTINGS = Object.freeze({
    schemaVersion: 1,
    globalEnabled: true,
    kidsLock: {
      enabled: false
    },
    focusSchedule: {
      mode: "always", // "always" | "daily" | "weekdays" | "weekends"
      startHour: 8,
      startMinute: 0,
      endHour: 18,
      endMinute: 0
    },
    sites: {
      youtube: {
        enabled: true,
        hideShorts: true,
        redirectShorts: true,
        hideHomeFeed: false,
        hideSidebar: false,
        hideEndScreens: false,
        hideComments: false
      },
      instagram: {
        enabled: true,
        hideReels: true,
        hideExplore: true,
        hideSuggested: false
      },
      facebook: {
        enabled: true,
        hideReels: true
      },
      x: {
        enabled: true,
        hideForYou: true
      },
      reddit: {
        enabled: true,
        hideHomeFeed: false
      },
      linkedin: {
        enabled: true,
        hideHomeFeed: false
      }
    },
    updatedAt: 0
  });

  function clone(obj) {
    return JSON.parse(JSON.stringify(obj));
  }

  function normalizeSettings(raw) {
    const out = clone(DEFAULT_SETTINGS);
    if (!raw || typeof raw !== "object") {
      return out;
    }
    if (typeof raw.globalEnabled === "boolean") {
      out.globalEnabled = raw.globalEnabled;
    }
    if (raw.kidsLock && typeof raw.kidsLock.enabled === "boolean") {
      out.kidsLock.enabled = raw.kidsLock.enabled;
    }
    if (raw.focusSchedule && typeof raw.focusSchedule === "object") {
      const validModes = new Set(["always", "daily", "weekdays", "weekends"]);
      if (validModes.has(raw.focusSchedule.mode)) {
        out.focusSchedule.mode = raw.focusSchedule.mode;
      }
      for (const [key, max] of [
        ["startHour", 23],
        ["startMinute", 59],
        ["endHour", 23],
        ["endMinute", 59]
      ]) {
        const val = raw.focusSchedule[key];
        if (Number.isInteger(val) && val >= 0 && val <= max) {
          out.focusSchedule[key] = val;
        }
      }
    }
    if (raw.sites && typeof raw.sites === "object") {
      for (const siteId of Object.keys(out.sites)) {
        const incomingSite = raw.sites[siteId];
        if (!incomingSite || typeof incomingSite !== "object") continue;
        for (const toggleKey of Object.keys(out.sites[siteId])) {
          if (typeof incomingSite[toggleKey] === "boolean") {
            out.sites[siteId][toggleKey] = incomingSite[toggleKey];
          }
        }
      }
    }
    if (typeof raw.updatedAt === "number" && Number.isFinite(raw.updatedAt)) {
      out.updatedAt = raw.updatedAt;
    }
    return out;
  }

  function isFocusScheduleActive(schedule, nowDate) {
    const sched = (schedule && typeof schedule === "object") ? schedule : DEFAULT_SETTINGS.focusSchedule;
    const mode = sched.mode || "always";
    if (mode === "always") return true;

    const now = nowDate instanceof Date ? nowDate : new Date();
    const day = now.getDay(); // 0 = Sun, 6 = Sat
    const isWeekend = day === 0 || day === 6;

    if (mode === "weekdays" && isWeekend) return false;
    if (mode === "weekends" && !isWeekend) return false;

    const nowMins = now.getHours() * 60 + now.getMinutes();
    const startMins = (sched.startHour ?? 8) * 60 + (sched.startMinute ?? 0);
    const endMins = (sched.endHour ?? 18) * 60 + (sched.endMinute ?? 0);

    if (startMins === endMins) return true;
    if (startMins < endMins) {
      return nowMins >= startMins && nowMins < endMins;
    }
    // Overnight window (e.g. 22:00 -> 06:00)
    return nowMins >= startMins || nowMins < endMins;
  }

  function matchSiteForHost(hostname, ruleset) {
    if (!hostname || !ruleset || !ruleset.sites) return null;
    const host = String(hostname).toLowerCase().replace(/\.$/, "");
    for (const [siteId, siteDef] of Object.entries(ruleset.sites)) {
      const hosts = siteDef.hosts || [];
      for (const h of hosts) {
        const norm = h.toLowerCase();
        if (host === norm || host.endsWith("." + norm)) {
          return siteId;
        }
      }
    }
    return null;
  }

  function pathMatchesPrefixes(pathname, prefixes) {
    if (!pathname || !Array.isArray(prefixes) || prefixes.length === 0) return false;
    const lower = String(pathname).toLowerCase();
    return prefixes.some((prefix) => {
      if (typeof prefix !== "string" || !prefix) return false;
      const p = prefix.toLowerCase();
      const normalized = p.endsWith("/") && p.length > 1 ? p.slice(0, -1) : p;
      return lower === normalized || lower.startsWith(normalized + "/") || lower.startsWith(normalized + "?");
    });
  }

  function buildActiveCss(siteId, rawSettings, ruleset, nowDate, pathname) {
    const settings = normalizeSettings(rawSettings);
    if (!settings.globalEnabled) return "";
    if (!isFocusScheduleActive(settings.focusSchedule, nowDate)) return "";
    if (!siteId || !ruleset || !ruleset.sites || !ruleset.sites[siteId]) return "";

    const siteSettings = settings.sites[siteId];
    if (!siteSettings || !siteSettings.enabled) return "";

    const siteDef = ruleset.sites[siteId];
    const selectors = [];
    for (const [ruleKey, ruleDef] of Object.entries(siteDef.rules || {})) {
      if (!siteSettings[ruleKey]) continue;
      if (Array.isArray(ruleDef.selectors)) {
        for (const sel of ruleDef.selectors) {
          if (typeof sel === "string" && sel.trim().length > 0) {
            selectors.push(sel.trim());
          }
        }
      }
      if (
        ruleDef.pageHide &&
        pathMatchesPrefixes(pathname, ruleDef.pageHide.pathPrefixes) &&
        Array.isArray(ruleDef.pageHide.selectors)
      ) {
        for (const sel of ruleDef.pageHide.selectors) {
          if (typeof sel === "string" && sel.trim().length > 0) {
            selectors.push(sel.trim());
          }
        }
      }
    }

    if (selectors.length === 0) return "";
    return `${selectors.join(",\n")} {\n  display: none !important;\n}\n`;
  }

  function getRedirectUrl(href, rawSettings, ruleset, nowDate) {
    const settings = normalizeSettings(rawSettings);
    if (!settings.globalEnabled) return null;
    if (!isFocusScheduleActive(settings.focusSchedule, nowDate)) return null;

    let url;
    try {
      url = new URL(href);
    } catch {
      return null;
    }

    const siteId = matchSiteForHost(url.hostname, ruleset);
    if (!siteId) return null;
    const siteSettings = settings.sites[siteId];
    if (!siteSettings || !siteSettings.enabled) return null;

    const redirects = (ruleset.sites[siteId] && ruleset.sites[siteId].redirects) || {};
    for (const [toggleKey, redir] of Object.entries(redirects)) {
      if (!siteSettings[toggleKey]) continue;
      if (url.pathname.startsWith(redir.pathPrefix)) {
        const rest = url.pathname.slice(redir.pathPrefix.length);
        const videoId = rest.split("/")[0].trim();
        if (!videoId || !/^[A-Za-z0-9_-]{6,32}$/.test(videoId)) {
          return null;
        }
        const target = new URL(url.origin + redir.targetPath);
        target.searchParams.set(redir.idParam, videoId);
        // Preserve harmless playback query params like t (timestamp)
        for (const [k, v] of url.searchParams.entries()) {
          if (k === "t" || k === "list" || k === "index") {
            target.searchParams.set(k, v);
          }
        }
        return target.toString();
      }
    }
    return null;
  }

  function canMutateSettings(currentSettings, options) {
    const settings = normalizeSettings(currentSettings);
    const unlockedByNativeApp = Boolean(options && options.unlockedByNativeApp);
    if (settings.kidsLock.enabled && !unlockedByNativeApp) {
      return { allowed: false, reason: "Kids Lock is active. Unlock in the SaneBar app to change settings." };
    }
    return { allowed: true, reason: null };
  }

  function normalizeLabel(text) {
    return String(text || "").replace(/\s+/g, " ").trim().toLowerCase();
  }

  function applyDynamicDomRules(doc, siteId, rawSettings, ruleset, nowDate) {
    if (!doc || typeof doc.querySelectorAll !== "function") return { hidden: 0, restored: 0 };
    const settings = normalizeSettings(rawSettings);
    const active = Boolean(
      settings.globalEnabled &&
      isFocusScheduleActive(settings.focusSchedule, nowDate) &&
      siteId &&
      settings.sites[siteId] &&
      settings.sites[siteId].enabled
    );

    let restored = 0;
    const prevHidden = doc.querySelectorAll("[data-sanebar-hidden='1']");
    for (const el of prevHidden) {
      el.style.removeProperty("display");
      el.removeAttribute("data-sanebar-hidden");
      restored += 1;
    }

    if (!active || !ruleset || !ruleset.sites || !ruleset.sites[siteId]) {
      return { hidden: 0, restored };
    }

    const siteSettings = settings.sites[siteId];
    const siteDef = ruleset.sites[siteId];
    let hidden = 0;

    // Hide X "For you" tab while leaving "Following" intact
    if (siteId === "x" && siteSettings.hideForYou && siteDef.rules.hideForYou) {
      const targetText = (siteDef.rules.hideForYou.tabTextToHide || "For you").toLowerCase();
      const tabs = doc.querySelectorAll("[role='tab']");
      for (const tab of tabs) {
        const text = (tab.textContent || "").trim().toLowerCase();
        if (text === targetText) {
          tab.style.setProperty("display", "none", "important");
          tab.setAttribute("data-sanebar-hidden", "1");
          hidden += 1;
        }
      }
    }

    // Hide elements whose text is exactly a label, for controls that carry no attribute CSS can
    // select (e.g. YouTube's search "Shorts" filter chip: chip-shape > button[role=tab] > "Shorts").
    // Runs on every sweep, so chips YouTube re-renders are hidden again.
    for (const [ruleKey, ruleDef] of Object.entries(siteDef.rules || {})) {
      if (!siteSettings[ruleKey] || !Array.isArray(ruleDef.hideByText)) continue;
      for (const match of ruleDef.hideByText) {
        if (!match || typeof match.selector !== "string" || typeof match.text !== "string") continue;
        const targetText = normalizeLabel(match.text);
        if (!targetText) continue;
        for (const el of doc.querySelectorAll(match.selector)) {
          if (normalizeLabel(el.textContent) !== targetText) continue;
          let box = el;
          if (match.closest) {
            box = typeof el.closest === "function" ? el.closest(match.closest) : null;
            if (!box) continue;
          }
          if (box.getAttribute("data-sanebar-hidden") === "1") continue;
          box.style.setProperty("display", "none", "important");
          box.setAttribute("data-sanebar-hidden", "1");
          hidden += 1;
        }
      }
    }

    // Hide text-marked blocks (e.g. Instagram "Suggested for you", Facebook "Reels and short videos")
    for (const [ruleKey, ruleDef] of Object.entries(siteDef.rules || {})) {
      if (!siteSettings[ruleKey] || !Array.isArray(ruleDef.textMarkers) || ruleDef.textMarkers.length === 0) {
        continue;
      }
      const markers = ruleDef.textMarkers.map((m) => m.toLowerCase());
      const candidates = doc.querySelectorAll("article, section, div[role='feed'] > div");
      for (const el of candidates) {
        if (el.getAttribute("data-sanebar-hidden") === "1") continue;
        const txt = (el.textContent || "").toLowerCase();
        if (markers.some((m) => txt.includes(m))) {
          el.style.setProperty("display", "none", "important");
          el.setAttribute("data-sanebar-hidden", "1");
          hidden += 1;
        }
      }
    }

    // Pause & mute hidden Reels video players so audio does not keep playing invisibly
    const pathname = (doc.location && doc.location.pathname) || "";
    if (pathname) {
      for (const [ruleKey, ruleDef] of Object.entries(siteDef.rules || {})) {
        if (
          !siteSettings[ruleKey] ||
          !ruleDef.pageHide ||
          !ruleDef.pageHide.pauseVideos ||
          !pathMatchesPrefixes(pathname, ruleDef.pageHide.pathPrefixes)
        ) {
          continue;
        }
        const videos = doc.querySelectorAll("video");
        for (const video of videos) {
          try {
            if (typeof video.pause === "function") video.pause();
            video.muted = true;
          } catch {
            // Ignore detached media elements
          }
        }
      }
    }

    return { hidden, restored };
  }

  const api = {
    DEFAULT_SETTINGS,
    normalizeSettings,
    isFocusScheduleActive,
    matchSiteForHost,
    pathMatchesPrefixes,
    buildActiveCss,
    getRedirectUrl,
    canMutateSettings,
    applyDynamicDomRules
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
  if (root) {
    root.SaneBarEngine = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : this);
