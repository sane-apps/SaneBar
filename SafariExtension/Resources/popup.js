(function () {
  "use strict";

  const ext = typeof browser !== "undefined" ? browser : chrome;
  const Engine = globalThis.SaneBarEngine;
  if (!Engine) return;

  const siteLabelEl = document.getElementById("sb-site-label");
  const statusPillEl = document.getElementById("sb-status-pill");
  const kidsBannerEl = document.getElementById("sb-kids-banner");
  const scheduleEl = document.getElementById("sb-schedule-label");
  const togglesEl = document.getElementById("sb-toggles");
  const proNoteEl = document.getElementById("sb-pro-note");

  let ruleset = null;
  let settings = Engine.normalizeSettings(null);
  let isPro = false;
  let activeSiteId = null;

  function takeReply(reply) {
    if (!reply || !reply.settings) return;
    settings = Engine.normalizeSettings(reply.settings);
    isPro = reply.isPro === true;
  }

  function formatTime(hour, minute) {
    return `${hour % 12 || 12}:${String(minute).padStart(2, "0")} ${hour >= 12 ? "PM" : "AM"}`;
  }

  // Same words as the schedule line in the app.
  function formatSchedule(sched) {
    if (!sched || sched.mode === "always") return "Always On";
    const days = { daily: "Every day", weekdays: "Mon-Fri", weekends: "Sat-Sun" }[sched.mode];
    return `${days}, ${formatTime(sched.startHour, sched.startMinute)} to ${formatTime(sched.endHour, sched.endMinute)}`;
  }

  function render() {
    const active = settings.globalEnabled && Engine.isFocusScheduleActive(settings.focusSchedule, new Date());
    statusPillEl.textContent = settings.kidsLock.enabled ? "Status: PIN Locked" : (active ? "Status: Active" : "Status: Paused");
    statusPillEl.classList.toggle("paused", !active);
    kidsBannerEl.hidden = !settings.kidsLock.enabled;
    scheduleEl.textContent = formatSchedule(settings.focusSchedule);

    togglesEl.innerHTML = "";
    const siteId = activeSiteId && ruleset.sites[activeSiteId] ? activeSiteId : "youtube";
    const siteDef = ruleset.sites[siteId];
    const siteState = settings.sites[siteId];
    siteLabelEl.textContent = activeSiteId ? `${siteDef.label} (current tab)` : `${siteDef.label} (open the SaneBar app for all sites)`;

    const items = [];
    for (const [k, def] of Object.entries(siteDef.redirects || {})) {
      items.push({ key: k, label: def.label });
    }
    for (const [k, def] of Object.entries(siteDef.rules || {})) {
      items.push({ key: k, label: def.label, needsPro: Boolean(def.pro) && !isPro });
    }
    proNoteEl.hidden = !items.some((item) => item.needsPro);

    for (const item of items) {
      const row = document.createElement("div");
      row.className = "sb-row";
      const label = document.createElement("label");
      label.className = "sb-toggle";
      const span = document.createElement("span");
      span.textContent = item.label;
      if (item.needsPro) {
        const badge = document.createElement("span");
        badge.className = "sb-pro";
        badge.textContent = "PRO";
        span.append(" ", badge);
      }
      const input = document.createElement("input");
      input.type = "checkbox";
      input.checked = Boolean(siteState[item.key]);
      input.disabled = Boolean(settings.kidsLock.enabled || (item.needsPro && !input.checked));
      input.addEventListener("change", async () => {
        const draft = JSON.parse(JSON.stringify(settings));
        draft.sites[siteId][item.key] = input.checked;
        takeReply(await ext.runtime.sendMessage({ type: "updateSettings", settings: draft }));
        render();
      });
      label.appendChild(span);
      label.appendChild(input);
      row.appendChild(label);
      togglesEl.appendChild(row);
    }
  }

  async function init() {
    const resp = await fetch(ext.runtime.getURL("rules.json"));
    ruleset = await resp.json();

    try {
      const tabs = await ext.tabs.query({ active: true, currentWindow: true });
      if (tabs && tabs[0] && tabs[0].url) {
        activeSiteId = Engine.matchSiteForHost(new URL(tabs[0].url).hostname, ruleset);
      }
    } catch {
      activeSiteId = null;
    }

    takeReply(await ext.runtime.sendMessage({ type: "getSettings" }));
    render();
  }

  init();
})();
