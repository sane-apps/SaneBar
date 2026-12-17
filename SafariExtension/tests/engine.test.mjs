import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const RES_DIR = path.resolve(__dirname, "../Resources");
const require = createRequire(import.meta.url);
const Engine = require(path.join(RES_DIR, "lib/engine.js"));
import { parseHtml } from "./helpers/mini_dom.mjs";

const manifest = JSON.parse(fs.readFileSync(path.join(RES_DIR, "manifest.json"), "utf8"));
const ruleset = JSON.parse(fs.readFileSync(path.join(RES_DIR, "rules.json"), "utf8"));

test("manifest.json is MV3, least-privilege, and contains zero third-party network hosts", () => {
  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.name, "SaneBar");
  assert.deepEqual(manifest.permissions.sort(), ["nativeMessaging", "storage"]);
  assert.ok(!manifest.host_permissions.includes("<all_urls>"));
  assert.ok(!manifest.host_permissions.includes("*://*/*"));
  for (const host of ["youtube.com", "instagram.com", "facebook.com", "x.com", "reddit.com", "linkedin.com"]) {
    assert.ok(manifest.host_permissions.some((h) => h.includes(host)), `missing host_permission for ${host}`);
  }
  assert.equal(manifest.content_scripts[0].run_at, "document_start");
});

test("rules.json covers all 6 sites with non-empty selectors for every rule", () => {
  assert.equal(ruleset.schemaVersion, 1);
  assert.match(ruleset.rulesetVersion, /^\d{4}\.\d{2}\.\d{2}\.\d+$/);
  const expectedSites = ["youtube", "instagram", "facebook", "x", "reddit", "linkedin"];
  assert.deepEqual(Object.keys(ruleset.sites).sort(), expectedSites.sort());

  for (const [siteId, siteDef] of Object.entries(ruleset.sites)) {
    assert.ok(Array.isArray(siteDef.hosts) && siteDef.hosts.length > 0, `${siteId} missing hosts`);
    for (const [ruleKey, ruleDef] of Object.entries(siteDef.rules)) {
      assert.ok(Array.isArray(ruleDef.selectors) && ruleDef.selectors.length > 0, `${siteId}.${ruleKey} missing selectors`);
    }
  }
});

test("matchSiteForHost resolves desktop, mobile, and twitter.com hosts safely", () => {
  assert.equal(Engine.matchSiteForHost("www.youtube.com", ruleset), "youtube");
  assert.equal(Engine.matchSiteForHost("m.youtube.com", ruleset), "youtube");
  assert.equal(Engine.matchSiteForHost("mobile.twitter.com", ruleset), "x");
  assert.equal(Engine.matchSiteForHost("old.reddit.com", ruleset), "reddit");
  assert.equal(Engine.matchSiteForHost("example.com", ruleset), null);
  assert.equal(Engine.matchSiteForHost("notyoutube.com", ruleset), null);
});

test("Focus Hours schedule handles always, daily, weekdays, weekends, and overnight windows", () => {
  const tue10am = new Date(2026, 11, 8, 10, 0); // Tue Dec 8, 2026 10:00
  const tue20pm = new Date(2026, 11, 8, 20, 0); // Tue Dec 8, 2026 20:00
  const sat10am = new Date(2026, 11, 12, 10, 0); // Sat Dec 12, 2026 10:00
  const tue23pm = new Date(2026, 11, 8, 23, 30);
  const wed05am = new Date(2026, 11, 9, 5, 15);

  assert.equal(Engine.isFocusScheduleActive({ mode: "always" }, sat10am), true);
  assert.equal(Engine.isFocusScheduleActive({ mode: "daily", startHour: 8, startMinute: 0, endHour: 18, endMinute: 0 }, tue10am), true);
  assert.equal(Engine.isFocusScheduleActive({ mode: "daily", startHour: 8, startMinute: 0, endHour: 18, endMinute: 0 }, tue20pm), false);
  assert.equal(Engine.isFocusScheduleActive({ mode: "weekdays", startHour: 8, startMinute: 0, endHour: 18, endMinute: 0 }, sat10am), false);
  assert.equal(Engine.isFocusScheduleActive({ mode: "weekends", startHour: 8, startMinute: 0, endHour: 18, endMinute: 0 }, sat10am), true);

  // Overnight window 22:00 -> 06:00
  const overnight = { mode: "daily", startHour: 22, startMinute: 0, endHour: 6, endMinute: 0 };
  assert.equal(Engine.isFocusScheduleActive(overnight, tue23pm), true);
  assert.equal(Engine.isFocusScheduleActive(overnight, wed05am), true);
  assert.equal(Engine.isFocusScheduleActive(overnight, tue10am), false);
});

test("YouTube Shorts links redirect to /watch?v= preserving timestamp and respecting toggles/schedule", () => {
  const settings = Engine.normalizeSettings(null);
  assert.equal(
    Engine.getRedirectUrl("https://www.youtube.com/shorts/dQw4w9WgXcQ?feature=share&t=42", settings, ruleset),
    "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42"
  );
  assert.equal(
    Engine.getRedirectUrl("https://m.youtube.com/shorts/abc123XYZ_9", settings, ruleset),
    "https://m.youtube.com/watch?v=abc123XYZ_9"
  );
  // Regular watch URL untouched
  assert.equal(Engine.getRedirectUrl("https://www.youtube.com/watch?v=dQw4w9WgXcQ", settings, ruleset), null);

  // Toggle OFF leaves URL untouched
  const off = Engine.normalizeSettings({ sites: { youtube: { redirectShorts: false } } });
  assert.equal(Engine.getRedirectUrl("https://www.youtube.com/shorts/dQw4w9WgXcQ", off, ruleset), null);

  // Outside Focus Hours leaves URL untouched
  const scheduled = Engine.normalizeSettings({
    focusSchedule: { mode: "daily", startHour: 8, startMinute: 0, endHour: 18, endMinute: 0 }
  });
  assert.equal(
    Engine.getRedirectUrl("https://www.youtube.com/shorts/dQw4w9WgXcQ", scheduled, ruleset, new Date(2026, 11, 8, 21, 0)),
    null
  );
});

test("buildActiveCss emits exact scoped rules for enabled toggles and empty string when paused/disabled", () => {
  const defaults = Engine.normalizeSettings(null);
  const ytCss = Engine.buildActiveCss("youtube", defaults, ruleset);
  assert.ok(ytCss.includes("ytd-reel-shelf-renderer"));
  assert.ok(ytCss.includes("ytm-pivot-bar-item-renderer:has(.pivot-shorts)"));
  // Home feed, comments & sidebar default OFF: the Home grid keeps its regular videos
  assert.ok(!ytCss.includes("ytd-browse[page-subtype='home'] #contents"));
  assert.ok(!ytCss.includes("ytd-comments#comments"));
  assert.ok(!ytCss.includes("ytd-watch-flexy #related"));

  // Enable Home feed hiding
  const withHome = Engine.normalizeSettings({ sites: { youtube: { hideHomeFeed: true } } });
  assert.ok(Engine.buildActiveCss("youtube", withHome, ruleset).includes("ytd-browse[page-subtype='home'] #contents"));

  // Enable comments
  const withComments = Engine.normalizeSettings({ sites: { youtube: { hideComments: true } } });
  assert.ok(Engine.buildActiveCss("youtube", withComments, ruleset).includes("ytd-comments#comments"));

  // Master site toggle OFF -> empty CSS
  const siteOff = Engine.normalizeSettings({ sites: { youtube: { enabled: false } } });
  assert.equal(Engine.buildActiveCss("youtube", siteOff, ruleset), "");

  // Global disabled -> empty CSS
  const globalOff = Engine.normalizeSettings({ globalEnabled: false });
  assert.equal(Engine.buildActiveCss("instagram", globalOff, ruleset), "");
});

test("Kids Lock blocks unauthenticated extension mutation while allowing native app unlock", () => {
  const locked = Engine.normalizeSettings({ kidsLock: { enabled: true } });
  const denied = Engine.canMutateSettings(locked, { unlockedByNativeApp: false });
  assert.equal(denied.allowed, false);
  assert.match(denied.reason, /Kids Lock/i);

  const allowed = Engine.canMutateSettings(locked, { unlockedByNativeApp: true });
  assert.equal(allowed.allowed, true);
});

test("applyDynamicDomRules hides X 'For you' tab and Instagram suggested posts and cleanly restores when disabled", () => {
  function makeEl(text) {
    const attrs = new Map();
    const styles = new Map();
    return {
      textContent: text,
      style: {
        setProperty(k, v) { styles.set(k, v); },
        removeProperty(k) { styles.delete(k); },
        get display() { return styles.get("display") || ""; }
      },
      setAttribute(k, v) { attrs.set(k, v); },
      getAttribute(k) { return attrs.get(k) || null; },
      removeAttribute(k) { attrs.delete(k); }
    };
  }

  const forYou = makeEl("For you");
  const following = makeEl("Following");
  const fakeXDoc = {
    querySelectorAll(sel) {
      if (sel === "[role='tab']") return [forYou, following];
      if (sel === "[data-sanebar-hidden='1']") return [forYou, following].filter((e) => e.getAttribute("data-sanebar-hidden") === "1");
      return [];
    }
  };

  const on = Engine.normalizeSettings({ sites: { x: { enabled: true, hideForYou: true } } });
  const r1 = Engine.applyDynamicDomRules(fakeXDoc, "x", on, ruleset);
  assert.equal(r1.hidden, 1);
  assert.equal(forYou.style.display, "none");
  assert.equal(following.style.display, "");

  // Turning toggle OFF restores cleanly without reload
  const off = Engine.normalizeSettings({ sites: { x: { enabled: true, hideForYou: false } } });
  const r2 = Engine.applyDynamicDomRules(fakeXDoc, "x", off, ruleset);
  assert.equal(r2.restored, 1);
  assert.equal(r2.hidden, 0);
  assert.equal(forYou.style.display, "");
});

test("pageHide rules hide Instagram Reels/Explore and Facebook Reels pages without affecting normal profiles or posts", () => {
  const defaults = Engine.normalizeSettings(null);

  // Instagram /reels/ and /reel/<id>/ hide main + video
  const igReelsCss = Engine.buildActiveCss("instagram", defaults, ruleset, new Date(), "/reels/abc123/");
  assert.ok(igReelsCss.includes("main,\n"), "Instagram /reels/ should hide main player");
  assert.ok(igReelsCss.includes("video"), "Instagram /reels/ should hide video elements");

  const igSingleReelCss = Engine.buildActiveCss("instagram", defaults, ruleset, new Date(), "/reel/xyz789/");
  assert.ok(igSingleReelCss.includes("video"), "Instagram /reel/<id>/ should hide video elements");

  // Instagram normal profile or photo post MUST NOT hide main or video
  const igProfileCss = Engine.buildActiveCss("instagram", defaults, ruleset, new Date(), "/nasa/");
  assert.ok(!igProfileCss.includes("\nmain,\n") && !igProfileCss.startsWith("main,"), "Instagram profile must stay visible");
  assert.ok(!igProfileCss.includes("\nvideo"), "Instagram profile video must stay visible");

  // Instagram /explore/ hides main when hideExplore=true, untouched when hideExplore=false
  const igExploreCss = Engine.buildActiveCss("instagram", defaults, ruleset, new Date(), "/explore/");
  assert.ok(igExploreCss.includes("main,\n"), "Instagram /explore/ should hide main grid");
  const igExploreOff = Engine.normalizeSettings({ sites: { instagram: { hideExplore: false } } });
  assert.ok(!Engine.buildActiveCss("instagram", igExploreOff, ruleset, new Date(), "/explore/").includes("main,\n"));

  // Facebook /reel/ hides div[role='main'] + video, while /groups/ stays untouched
  const fbReelCss = Engine.buildActiveCss("facebook", defaults, ruleset, new Date(), "/reel/123456/");
  assert.ok(fbReelCss.includes("div[role='main']"), "Facebook /reel/ should hide main container");
  assert.ok(fbReelCss.includes("video"), "Facebook /reel/ should hide video");
  const fbGroupCss = Engine.buildActiveCss("facebook", defaults, ruleset, new Date(), "/groups/mac/");
  assert.ok(!fbGroupCss.includes("div[role='main']"), "Facebook groups must stay visible");

  // applyDynamicDomRules pauses & mutes Reels videos on /reels/
  let paused = false;
  const fakeVideo = { muted: false, pause() { paused = true; } };
  const fakeIgDoc = {
    location: { pathname: "/reels/abc123/" },
    querySelectorAll(sel) {
      if (sel === "video") return [fakeVideo];
      return [];
    }
  };
  Engine.applyDynamicDomRules(fakeIgDoc, "instagram", defaults, ruleset);
  assert.equal(paused, true, "Reels video must be paused when hidden");
  assert.equal(fakeVideo.muted, true, "Reels video must be muted when hidden");
});

test("Reddit hideHomeFeed covers shreddit-ad-post on home/popular/all without matching subreddit pages", () => {
  const redditOn = Engine.normalizeSettings({ sites: { reddit: { hideHomeFeed: true } } });
  const css = Engine.buildActiveCss("reddit", redditOn, ruleset, new Date(), "/");
  assert.ok(css.includes("shreddit-app[pagetype='home'] shreddit-feed"));
  assert.ok(css.includes("shreddit-app[pagetype='home'] shreddit-ad-post"));
  assert.ok(!css.includes("pagetype='community'"));
});

test("reddit hideHomeFeed stays default-off and covers the logged-out home DOM (shreddit-app pagetype=popular routename=frontpage, feed reload-url /svc/shreddit/feeds/popular-feed)", () => {
  const rule = ruleset.sites.reddit.rules.hideHomeFeed;
  assert.equal(rule.default, false);
  const settings = { globalEnabled: true, sites: { reddit: { enabled: true, hideHomeFeed: true } } };
  const css = Engine.buildActiveCss("reddit", settings, ruleset, new Date(2026, 11, 9, 10, 0), "/");
  // Selectors observed matching live logged-out reddit.com (desktop and iPad user agents) on 2026-12-09.
  for (const sel of [
    "shreddit-app[pagetype='popular'] shreddit-feed",
    "shreddit-app[routename='frontpage'] shreddit-feed",
    "shreddit-feed[reload-url*='popular-feed']",
    "shreddit-feed[reload-url^='/svc/shreddit/feeds/']",
    "shreddit-app[routename='frontpage'] main#main-content shreddit-post",
  ]) {
    assert.ok(css.includes(sel), `missing live-DOM selector: ${sel}`);
  }
  assert.ok(css.includes("display: none !important"));
  // Off by default: no CSS when the toggle is not on.
  const off = Engine.buildActiveCss("reddit", { globalEnabled: true, sites: { reddit: { enabled: true } } }, ruleset, new Date(2026, 11, 9, 10, 0), "/");
  assert.equal(off, "");
});

test("LinkedIn hideHomeFeed covers the current signed-in feed list (data-testid=mainFeed) and stays default-off", () => {
  const rule = ruleset.sites.linkedin.rules.hideHomeFeed;
  assert.equal(rule.default, false);
  // Observed on the live signed-in linkedin.com/feed/ markup on 2026-12-09: the post list is
  // div[role=list][data-testid=mainFeed][componentkey^=container-update-list_mainFeed].
  assert.ok(rule.selectors.includes("[data-testid='mainFeed']"));
  assert.ok(rule.selectors.includes("[componentkey^='container-update-list_mainFeed']"));
  const on = Engine.normalizeSettings({ sites: { linkedin: { hideHomeFeed: true } } });
  assert.ok(Engine.buildActiveCss("linkedin", on, ruleset).includes("[data-testid='mainFeed']"));
  assert.equal(Engine.buildActiveCss("linkedin", Engine.normalizeSettings(null), ruleset).includes("mainFeed"), false);
});

test("YouTube Hide Shorts hides the search 'Shorts' filter chip by its text (Dec 2026 chip-shape markup), only that chip, and survives re-rendering", () => {
  const fixture = fs.readFileSync(path.join(__dirname, "fixtures/youtube-search-chips-2026-12-17.html"), "utf8");
  const doc = parseHtml(fixture);
  const chip = (id) => doc.querySelector(`#${id}`);
  const shownChips = () =>
    doc.querySelectorAll("yt-chip-cloud-chip-renderer").filter((c) => c.style.display !== "none").map((c) => c.getAttribute("id"));

  // The old attribute selector matches nothing in this markup, so CSS alone cannot hide the chip.
  assert.equal(doc.querySelectorAll("yt-chip-cloud-chip-renderer yt-formatted-string[title='Shorts']").length, 0);

  const on = Engine.normalizeSettings({ sites: { youtube: { enabled: true, hideShorts: true } } });
  const r1 = Engine.applyDynamicDomRules(doc, "youtube", on, ruleset);
  assert.equal(chip("chip-shorts").style.display, "none", "the 'Shorts' chip must be hidden");
  assert.equal(chip("chip-shorts").getAttribute("data-sanebar-hidden"), "1");
  assert.equal(r1.hidden, 1);
  assert.deepEqual(shownChips(), ["chip-all", "chip-unwatched", "chip-videos", "chip-shorts-howto", "chip-live"]);
  // A search result titled "Shorts" and the sidebar entry are not touched by the chip rule
  // (the sidebar entry is hidden by the CSS selector, checked below).
  assert.equal(doc.querySelector("#result-1").style.display, "");
  assert.equal(doc.querySelector("ytd-guide-entry-renderer").style.display, "");

  // YouTube re-renders the chip row: the old chip node is dropped and a fresh one is inserted.
  const row = doc.querySelector("#chips");
  chip("chip-shorts").remove();
  const fresh = parseHtml(fixture).querySelector("#chip-shorts");
  row.appendChild(fresh);
  assert.equal(fresh.style.display, "");
  Engine.applyDynamicDomRules(doc, "youtube", on, ruleset);
  assert.equal(fresh.style.display, "none", "a re-rendered 'Shorts' chip must be hidden again");

  // Switch off: the chip comes back without a reload, and nothing else stays hidden.
  const off = Engine.normalizeSettings({ sites: { youtube: { enabled: true, hideShorts: false } } });
  const r2 = Engine.applyDynamicDomRules(doc, "youtube", off, ruleset);
  assert.equal(r2.hidden, 0);
  assert.equal(fresh.style.display, "");
  assert.equal(fresh.getAttribute("data-sanebar-hidden"), null);
  assert.equal(shownChips().length, 6);

  // YouTube switched off as a site, or SaneBar paused: the chip stays visible.
  const siteOff = Engine.normalizeSettings({ sites: { youtube: { enabled: false, hideShorts: true } } });
  assert.equal(Engine.applyDynamicDomRules(doc, "youtube", siteOff, ruleset).hidden, 0);
  const paused = Engine.normalizeSettings({ globalEnabled: false });
  assert.equal(Engine.applyDynamicDomRules(doc, "youtube", paused, ruleset).hidden, 0);
  assert.equal(shownChips().length, 6);
});

test("YouTube Hide Shorts keeps the old chip selector as a CSS fallback and still hides the sidebar Shorts entry", () => {
  const on = Engine.normalizeSettings({ sites: { youtube: { enabled: true, hideShorts: true } } });
  const css = Engine.buildActiveCss("youtube", on, ruleset, new Date(), "/results");
  assert.ok(css.includes("yt-chip-cloud-chip-renderer:has(yt-formatted-string[title='Shorts'])"));
  assert.ok(css.includes("ytd-guide-entry-renderer:has(a[title='Shorts'])"));
  const off = Engine.normalizeSettings({ sites: { youtube: { enabled: true, hideShorts: false } } });
  assert.equal(Engine.buildActiveCss("youtube", off, ruleset, new Date(), "/results").includes("yt-chip-cloud-chip-renderer"), false);
});
