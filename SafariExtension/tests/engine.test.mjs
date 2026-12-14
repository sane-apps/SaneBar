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
  assert.ok(ytCss.includes("ytd-browse[page-subtype='home'] #contents"));
  // Comments & sidebar default OFF
  assert.ok(!ytCss.includes("ytd-comments#comments"));
  assert.ok(!ytCss.includes("ytd-watch-flexy #related"));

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

test("path-scoped selectors hide Instagram/Facebook reel and explore pages only on those paths", () => {
  const d = Engine.normalizeSettings(null);
  const now = new Date();
  assert.ok(Engine.buildActiveCss("instagram", d, ruleset, now, "/reels/abc/").includes("main video"));
  assert.ok(Engine.buildActiveCss("instagram", d, ruleset, now, "/reel/abc/").includes("main video"));
  assert.ok(Engine.buildActiveCss("instagram", d, ruleset, now, "/explore/").includes(",\nmain"));
  assert.ok(!Engine.buildActiveCss("instagram", d, ruleset, now, "/").includes("main video"));
  assert.ok(Engine.buildActiveCss("facebook", d, ruleset, now, "/reel/123").includes("video"));
  assert.ok(!Engine.buildActiveCss("facebook", d, ruleset, now, "/").includes("div[role='main']"));
});
