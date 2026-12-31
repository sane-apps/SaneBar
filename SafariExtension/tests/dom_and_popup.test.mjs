import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import http from "node:http";
import { execFileSync } from "node:child_process";
import { createRequire } from "node:module";
import test from "node:test";

const require = createRequire(import.meta.url);

// Playwright and the browser are machine-specific. Resolve them from
// PLAYWRIGHT_MODULE / BROWSER_PATH, then from PATH, then from a macOS
// Applications scan. Fail with an explicit message when nothing is found.
function findOnPath(names) {
  const dirs = (process.env.PATH || "").split(path.delimiter).filter(Boolean);
  const seen = new Set();
  for (const dir of dirs) {
    if (seen.has(dir)) continue;
    seen.add(dir);
    for (const name of names) {
      const full = path.join(dir, name);
      try {
        const st = fs.statSync(full);
        if (st.isFile() && (st.mode & 0o111)) return full;
      } catch {
        // not on this directory
      }
    }
  }
  return null;
}

function loadChromium() {
  const tried = [];
  const candidates = [];
  const fromEnv = (process.env.PLAYWRIGHT_MODULE || "").trim();
  if (fromEnv) candidates.push(fromEnv);
  candidates.push("playwright");
  const npm = findOnPath(["npm"]);
  if (npm) {
    try {
      const root = execFileSync(npm, ["root", "-g"], {
        encoding: "utf8",
        timeout: 20000,
        stdio: ["ignore", "pipe", "pipe"],
      }).trim();
      if (root) candidates.push(path.join(root, "playwright"));
    } catch (err) {
      const detail = (err.stderr || err.message || "").toString().trim();
      tried.push(`npm root -g: ${detail}`);
    }
  } else {
    tried.push("npm is not on PATH");
  }
  for (const candidate of candidates) {
    try {
      const mod = require(candidate);
      if (!mod || !mod.chromium || typeof mod.chromium.launch !== "function") {
        throw new Error("module has no chromium.launch");
      }
      return mod.chromium;
    } catch (err) {
      tried.push(`${candidate}: ${err.message}`);
    }
  }
  throw new Error(
    "playwright not found. Set PLAYWRIGHT_MODULE to the playwright package path, or install playwright where Node can resolve it.\n"
    + tried.join("\n")
  );
}

function darwinBrowser() {
  if (process.platform !== "darwin") return null;
  const roots = ["/Applications", path.join(os.homedir(), "Applications")];
  const preferred = [
    "Google Chrome.app",
    "Chromium.app",
    "Google Chrome for Testing.app",
    "Brave Browser.app",
    "Microsoft Edge.app",
  ];
  for (const root of roots) {
    let entries = [];
    try {
      entries = fs.readdirSync(root);
    } catch {
      continue;
    }
    const ranked = preferred.filter((name) => entries.includes(name));
    for (const name of entries) {
      if (/\.app$/i.test(name) && /chrome|chromium|brave|edge/i.test(name) && !ranked.includes(name)) {
        ranked.push(name);
      }
    }
    for (const app of ranked) {
      const macos = path.join(root, app, "Contents", "MacOS");
      let bins = [];
      try {
        bins = fs.readdirSync(macos);
      } catch {
        continue;
      }
      const mains = bins.filter((bin) => !/helper|crashpad|gpu/i.test(bin));
      for (const bin of mains.length ? mains : bins) {
        const full = path.join(macos, bin);
        try {
          const st = fs.statSync(full);
          if (st.isFile() && (st.mode & 0o111)) return full;
        } catch {
          // skip unreadable entries
        }
      }
    }
  }
  return null;
}

function resolveBrowserPath() {
  const fromEnv = (process.env.BROWSER_PATH || "").trim();
  if (fromEnv) {
    if (!fs.existsSync(fromEnv)) {
      throw new Error(`BROWSER_PATH is set but does not exist: ${fromEnv}`);
    }
    return fromEnv;
  }
  const onPath = findOnPath([
    "chromium",
    "chromium-browser",
    "google-chrome",
    "google-chrome-stable",
    "chrome",
    "brave-browser",
    "brave",
  ]);
  if (onPath) return onPath;
  return darwinBrowser();
}

const chromium = loadChromium();
const Engine = require("../Resources/lib/engine.js");

const REPO = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..", "..");
const EXT_DIR = path.join(REPO, "SafariExtension", "Resources");
const DOCS_DIR = path.join(REPO, "docs");
const OUT_DIR = path.join(REPO, "outputs", "verification");
fs.mkdirSync(OUT_DIR, { recursive: true });

const ruleset = JSON.parse(fs.readFileSync(path.join(EXT_DIR, "rules.json"), "utf8"));
const engineSrc = fs.readFileSync(path.join(EXT_DIR, "lib", "engine.js"), "utf8");

function assert(cond, msg) {
  if (!cond) throw new Error(msg);
}

async function runSiteFixture(browser, { name, siteId, html, settings, checks }) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));

  await page.setContent(html, { waitUntil: "domcontentloaded" });
  const css = Engine.buildActiveCss(siteId, settings, ruleset, new Date());
  await page.addStyleTag({ content: css });
  await page.addScriptTag({ content: engineSrc });
  await page.evaluate(({ siteId, settings, ruleset }) => {
    globalThis.SaneBarEngine.applyDynamicDomRules(document, siteId, settings, ruleset, new Date());
  }, { siteId, settings, ruleset });

  const results = await page.evaluate((checksSpec) => {
    const isHidden = (sel) => {
      const el = document.querySelector(sel);
      if (!el) return null;
      const st = getComputedStyle(el);
      return st.display === "none" || st.visibility === "hidden" || el.offsetHeight === 0;
    };
    const out = {};
    for (const [label, spec] of Object.entries(checksSpec)) {
      const hidden = isHidden(spec.selector);
      out[label] = spec.expectHidden ? hidden === true : hidden === false;
    }
    return out;
  }, checks);

  await ctx.close();
  assert(errors.length === 0, `${name} page errors: ${errors.join("; ")}`);
  console.log(`${name} DOM verification:`, JSON.stringify(results));
  for (const [k, v] of Object.entries(results)) {
    assert(v === true, `${name} assertion failed: ${k} = ${v}`);
  }
}

const browserPath = resolveBrowserPath();
if (!browserPath) {
  throw new Error(
    "No Chrome, Chromium, or Brave binary found. Set BROWSER_PATH, or put chromium/google-chrome/brave on PATH."
  );
}
// Past customer bugs. Each test runs the shipped extension scripts in a real page built from
// made-up markup. Every request is answered here, so nothing reaches the real sites.
async function openWithExtension(browser, { url, html, settings, scripts, app = "refuses" }) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  await ctx.route("**/*", (route) => {
    const target = new URL(route.request().url());
    if (target.href === url) return route.fulfill({ contentType: "text/html", body: html });
    const file = target.pathname.startsWith("/sanebar-extension/")
      ? path.join(EXT_DIR, target.pathname.slice("/sanebar-extension/".length))
      : null;
    if (!file || !fs.existsSync(file)) return route.abort();
    const contentType = file.endsWith(".json") ? "application/json" : "text/javascript";
    return route.fulfill({ contentType, body: fs.readFileSync(file, "utf8") });
  });
  const page = await ctx.newPage();
  await page.addInitScript(({ saved, app }) => {
    const stored = {};
    window.sanebarTest = { stored, listener: null };
    // How the app answers. "missing" is not listed: Safari then offers no way to message the app at all.
    const answers = {
      // The app cannot save: it answers with the reason and the settings still in force.
      refuses: async (_app, message) => (message.type === "getSettings"
        ? { ok: true, settings: saved }
        : { ok: false, error: "Invalid settings payload.", settings: saved }),
      fails: async () => { throw new Error("The app did not answer."); },
      silent: async () => undefined,
      unclear: async (_app, message) => ({ settings: message.settings || saved }),
      saves: async (_app, message) => ({ ok: true, settings: message.settings || saved }),
    };
    window.browser = {
      storage: {
        local: {
          get: async (key) => ({ [key]: stored[key] }),
          set: async (values) => { Object.assign(stored, values); },
        },
        onChanged: { addListener() {} },
      },
      runtime: {
        getURL: (name) => `${location.origin}/sanebar-extension/${name}`,
        sendMessage: async () => ({ ok: true, settings: saved }),
        onInstalled: { addListener() {} },
        onMessage: { addListener(fn) { window.sanebarTest.listener = fn; } },
        sendNativeMessage: answers[app],
      },
    };
  }, { saved: settings, app });
  for (const name of scripts) await page.addInitScript({ path: path.join(EXT_DIR, name) });
  await page.goto(url, { waitUntil: "domcontentloaded" });
  return page;
}

async function withBrowser(run) {
  const own = await chromium.launch({ executablePath: browserPath, headless: true });
  try {
    await run(own);
  } finally {
    await own.close();
  }
}

const CONTENT_SCRIPTS = ["lib/engine.js", "content.js"];
const rulesApplied = (page) => page.waitForSelector("#sanebar-active-rules", { state: "attached", timeout: 10000 });

await test("opening an Instagram Reels page directly shows no reels, and a friend's page still shows", () => withBrowser(async (own) => {
  const html = `<!doctype html><html><body><nav id="menu">Menu</nav>
    <main id="content"><div style="height:400px">Posts</div></main></body></html>`;
  const settings = Engine.normalizeSettings(null);

  const reels = await openWithExtension(own, {
    url: "https://www.instagram.com/reels/abc123/", html, settings, scripts: CONTENT_SCRIPTS,
  });
  await rulesApplied(reels);
  assert(await reels.isVisible("#menu"), "The menu must stay on a Reels page");
  assert(!(await reels.isVisible("#content")), "Reels are still showing on a Reels page");

  const friend = await openWithExtension(own, {
    url: "https://www.instagram.com/a_friend/", html, settings, scripts: CONTENT_SCRIPTS,
  });
  await rulesApplied(friend);
  assert(await friend.isVisible("#content"), "A friend's page must stay visible");
}));

await test("a new install keeps ordinary videos on YouTube Home and hides Shorts", () => withBrowser(async (own) => {
  const page = await openWithExtension(own, {
    url: "https://www.youtube.com/",
    html: `<!doctype html><html><body><ytd-browse page-subtype="home">
      <ytd-rich-grid-renderer style="display:block"><div id="contents">
        <div id="video" style="height:200px">Ordinary video</div>
        <ytd-reel-shelf-renderer id="shorts" style="display:block;height:200px">Shorts</ytd-reel-shelf-renderer>
      </div></ytd-rich-grid-renderer></ytd-browse></body></html>`,
    settings: null,
    scripts: CONTENT_SCRIPTS,
  });
  await rulesApplied(page);
  assert(await page.isVisible("#video"), "Ordinary videos vanished from YouTube Home on a new install");
  assert(!(await page.isVisible("#shorts")), "Shorts are still showing on YouTube Home");
}));

// YouTube's phone site answers some /watch links for Shorts with a redirect back to /shorts/ (Dec 2026).
// bounces maps a host to the Short its /watch page sends the visitor back to. Other hosts play the video.
async function openShort(own, bounces) {
  const home = "https://m.youtube.com/";
  const page = await openWithExtension(own, {
    url: home,
    html: "<!doctype html><html><body>Home</body></html>",
    settings: Engine.normalizeSettings(null),
    scripts: CONTENT_SCRIPTS,
  });
  const watchLoads = [];
  await page.route("**/shorts/*", (route) => route.fulfill({ contentType: "text/html", body: "<!doctype html><html><body>Short</body></html>" }));
  await page.route("**/watch?*", (route) => {
    const url = new URL(route.request().url());
    watchLoads.push(url.href);
    const back = bounces[url.host];
    return route.fulfill({ contentType: "text/html", body: back ? `<script>location.replace("${back}")</script>` : "<!doctype html><html><body>Video</body></html>" });
  });
  const open = async (url) => {
    await page.goto(home);
    await page.goto(url, { waitUntil: "commit" }).catch(() => {});
    await page.waitForTimeout(2000);
  };
  return { page, open, watchLoads };
}
const phoneShort = "https://m.youtube.com/shorts/kPLJCAMoGAM";
const desktopShort = "https://www.youtube.com/shorts/kPLJCAMoGAM";
const phoneVideo = "https://m.youtube.com/watch?v=kPLJCAMoGAM";

await test("a Short that YouTube sends straight back settles, also when opened again", () => withBrowser(async (own) => {
  const { page, open, watchLoads } = await openShort(own, { "m.youtube.com": phoneShort });
  await open(phoneShort);
  assert(watchLoads.length === 1, `The normal player was tried ${watchLoads.length} times, expected 1`);
  assert(page.url() === phoneShort, `The page must settle on the Short, not ${page.url()}`);
  await open(phoneShort);
  assert(watchLoads.length <= 2, `Opening it again tried the normal player ${watchLoads.length - 1} more times`);
  assert(page.url() === phoneShort, `Opened again, the page must settle on the Short, not ${page.url()}`);
}));

await test("a Short bounced between m. and www. settles, however slowly", () => withBrowser(async (own) => {
  const { page, open, watchLoads } = await openShort(own, { "m.youtube.com": desktopShort, "www.youtube.com": phoneShort });
  // Each page load reads the clock 20 seconds later than the one before it.
  await page.addInitScript(() => {
    const loads = Number(window.name) + 1;
    window.name = String(loads);
    const now = Date.now.bind(Date);
    Date.now = () => now() + loads * 20000;
  });
  await open(phoneShort);
  assert(watchLoads.length <= 2, `The normal player was tried ${watchLoads.length} times, expected at most one try per host`);
  assert([phoneShort, desktopShort].includes(page.url()), `The page must settle on the Short, not ${page.url()}`);
}));

await test("a Short YouTube does not send back opens in the normal player every time", () => withBrowser(async (own) => {
  const { page, open, watchLoads } = await openShort(own, {});
  await open(phoneShort);
  assert(page.url() === phoneVideo, `Expected the normal player, got ${page.url()}`);
  await page.waitForTimeout(4000);
  await open(phoneShort);
  assert(page.url() === phoneVideo, `Opened again, expected the normal player, got ${page.url()}`);
  assert(watchLoads.length === 2, `The normal player loaded ${watchLoads.length} times, expected 2`);
}));

async function saveHideComments(own, app) {
  const page = await openWithExtension(own, {
    url: "https://extension.test/",
    html: `<!doctype html><html><body><script type="module" src="/sanebar-extension/background.js"></script></body></html>`,
    settings: Engine.normalizeSettings(null),
    scripts: [],
    app,
  });
  await page.waitForFunction(() => window.sanebarTest.listener !== null, null, { timeout: 10000 });
  return page.evaluate(async (settings) => {
    const answer = await new Promise((resolve) => {
      window.sanebarTest.listener({ type: "updateSettings", settings }, null, resolve);
    });
    return { reply: answer, stored: window.sanebarTest.stored.sanebarSettings };
  }, Engine.normalizeSettings({ sites: { youtube: { hideComments: true } } }));
}

for (const app of ["refuses", "missing", "fails", "silent", "unclear"]) {
  await test(`a setting the app did not save is reported as not saved (app: ${app})`, () => withBrowser(async (own) => {
    const { reply, stored } = await saveHideComments(own, app);
    assert(reply.ok === false && reply.error, `A failed save was reported as saved: ${JSON.stringify(reply.ok)}`);
    assert(reply.settings.sites.youtube.hideComments === false, "The popup must show the setting still in force");
    assert(stored.sites.youtube.hideComments === false, "Safari must keep the setting still in force");
  }));
}

await test("a setting the app saved is kept and reported as saved", () => withBrowser(async (own) => {
  const { reply, stored } = await saveHideComments(own, "saves");
  assert(reply.ok === true && reply.settings.sites.youtube.hideComments === true, "A saved setting was not reported as saved");
  assert(stored.sites.youtube.hideComments === true, "Safari must apply a setting the app saved");
}));

// The shipped popup and background scripts on one page. Only the app's answers are made up:
// `isPro` is what the app reports, and undefined means it has not reported yet.
async function openPopup(own, { tab, sites, isPro }) {
  const ctx = await own.newContext({ viewport: { width: 316, height: 560 }, deviceScaleFactor: 2 });
  await ctx.route("**/*", (route) => {
    const file = path.join(EXT_DIR, new URL(route.request().url()).pathname);
    if (!fs.existsSync(file)) return route.abort();
    const contentType = { ".html": "text/html", ".css": "text/css", ".js": "text/javascript", ".json": "application/json", ".png": "image/png" }[path.extname(file)];
    return route.fulfill({ contentType, body: fs.readFileSync(file) });
  });
  const page = await ctx.newPage();
  await page.addInitScript(({ tab, settings, isPro }) => {
    window.app = { settings };
    let started;
    const background = new Promise((resolve) => { started = resolve; });
    window.browser = {
      tabs: { query: async () => [{ url: tab }] },
      storage: { local: { get: async () => ({}), set: async () => {} } },
      runtime: {
        getURL: (name) => `/${name}`,
        onInstalled: { addListener() {} },
        onMessage: { addListener: started },
        sendMessage: async (message) => {
          const listener = await background;
          return new Promise((resolve) => { listener(message, null, resolve); });
        },
        sendNativeMessage: async (_app, message) => {
          if (message.type === "setSettings") window.app.settings = message.settings;
          return { ok: true, settings: window.app.settings, isPro };
        },
      },
    };
  }, { tab, settings: Engine.normalizeSettings({ sites }), isPro });
  await page.goto("https://extension.test/popup.html");
  await page.addScriptTag({ type: "module", url: "/background.js" });
  await page.waitForSelector("#sb-toggles input", { timeout: 10000 });
  return page;
}

const popupRow = (page, label) => page.locator(".sb-row", { hasText: label });
const popupSwitch = async (page, label) => {
  const row = popupRow(page, label);
  return {
    pro: await row.locator(".sb-pro").count() === 1,
    on: await row.locator("input").isChecked(),
    usable: await row.locator("input").isEnabled(),
  };
};
const same = (actual, expected, msg) =>
  assert(JSON.stringify(actual) === JSON.stringify(expected), `${msg}: ${JSON.stringify(actual)}`);

for (const isPro of [false, undefined]) {
  const who = isPro === false ? "a Basic user" : "someone whose app has not reported Pro yet";
  await test(`the popup lets ${who} switch Pro rules off but not on`, () => withBrowser(async (own) => {
    const page = await openPopup(own, {
      tab: "https://www.youtube.com/", isPro, sites: { youtube: { hideComments: true } },
    });
    same(await popupSwitch(page, "Hide Home feed"), { pro: true, on: false, usable: false }, "A Pro rule can be switched on without Pro");
    same(await popupSwitch(page, "Hide comments"), { pro: true, on: true, usable: true }, "A Pro rule that is on must stay on and be switchable off");
    same(await popupSwitch(page, "Hide Shorts"), { pro: false, on: true, usable: true }, "A free rule must work without Pro");
    assert(await page.isVisible("#sb-pro-note"), "The popup must say where to unlock Pro");
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth), "Popup horizontal overflow with PRO marks");
    if (isPro === false) await page.screenshot({ path: path.join(OUT_DIR, "popup-youtube-basic.png"), fullPage: true });

    await popupRow(page, "Hide Shorts").locator("input").click();
    await page.waitForFunction(() => window.app.settings.sites.youtube.hideShorts === false, null, { timeout: 5000 });
    assert(await page.evaluate(() => window.app.settings.sites.youtube.hideComments), "Changing a free rule must leave a Pro rule that is on alone");

    await popupRow(page, "Hide comments").locator("input").click();
    await page.waitForFunction(() => window.app.settings.sites.youtube.hideComments === false, null, { timeout: 5000 });
    await popupRow(page, "Hide comments").locator("input:disabled").waitFor({ timeout: 5000 });
  }));
}

await test("with Pro the popup marks nothing and every switch works", () => withBrowser(async (own) => {
  const page = await openPopup(own, { tab: "https://www.reddit.com/", isPro: true });
  same(await popupSwitch(page, "Hide Reddit home feed"), { pro: false, on: false, usable: true }, "A Pro user must be able to use a Pro rule");
  assert(!(await page.isVisible("#sb-pro-note")), "A Pro user must not be told to unlock Pro");
  await popupRow(page, "Hide Reddit home feed").locator("input").click();
  await page.waitForFunction(() => window.app.settings.sites.reddit.hideHomeFeed === true, null, { timeout: 5000 });
  same(await popupSwitch(page, "Hide Reddit home feed"), { pro: false, on: true, usable: true }, "Pro must still hold after a change");
}));

const browser = await chromium.launch({
  executablePath: browserPath,
  headless: true,
});
console.log(`Browser: ${browserPath}`);

try {
  // 0. Engine vs rules.json default parity check
  for (const [siteId, siteRules] of Object.entries(ruleset.sites)) {
    for (const [ruleKey, ruleDef] of Object.entries(siteRules.rules || {})) {
      const actual = Engine.DEFAULT_SETTINGS.sites[siteId][ruleKey];
      assert(actual === ruleDef.default, `Parity mismatch: ${siteId}.${ruleKey} engine=${actual} rules.json=${ruleDef.default}`);
    }
  }
  console.log("Parity check: engine.js DEFAULT_SETTINGS === rules.json defaults (100% match)");

  // 1. YouTube DOM
  const ytSettings = Engine.normalizeSettings({
    sites: { youtube: { enabled: true, hideShorts: true, redirectShorts: true, hideHomeFeed: true, hideSidebar: true, hideEndScreens: true, hideComments: true } },
  });
  await runSiteFixture(browser, {
    name: "YouTube",
    siteId: "youtube",
    settings: ytSettings,
    html: `<!doctype html><html><body>
      <div id="search-box" style="height:48px">Search</div>
      <div id="movie_player" style="height:420px">LEGO Tutorial Video</div>
      <ytd-reel-shelf-renderer id="shorts-shelf" style="display:block;height:200px">Shorts shelf</ytd-reel-shelf-renderer>
      <ytd-rich-shelf-renderer is-shorts id="shorts-rich" style="display:block;height:200px">Shorts rich</ytd-rich-shelf-renderer>
      <ytd-guide-entry-renderer id="shorts-nav" style="display:block;height:36px"><a title="Shorts">Shorts</a></ytd-guide-entry-renderer>
      <ytd-browse page-subtype="home"><ytd-rich-grid-renderer id="home-feed" style="display:block;height:400px">Home Feed</ytd-rich-grid-renderer></ytd-browse>
      <ytd-watch-flexy><div id="related" style="display:block;height:300px">Sidebar</div></ytd-watch-flexy>
      <div class="ytp-ce-element" id="end-card" style="display:block;height:120px">End screen</div>
      <ytd-comments id="comments" style="display:block;height:300px">Comments</ytd-comments>
    </body></html>`,
    checks: {
      searchVisible: { selector: "#search-box", expectHidden: false },
      playerVisible: { selector: "#movie_player", expectHidden: false },
      shortsShelfHidden: { selector: "#shorts-shelf", expectHidden: true },
      shortsRichHidden: { selector: "#shorts-rich", expectHidden: true },
      shortsNavHidden: { selector: "#shorts-nav", expectHidden: true },
      homeFeedHidden: { selector: "#home-feed", expectHidden: true },
      sidebarHidden: { selector: "#related", expectHidden: true },
      endCardHidden: { selector: "#end-card", expectHidden: true },
      commentsHidden: { selector: "#comments", expectHidden: true },
    },
  });

  // 2. Instagram DOM
  const igSettings = Engine.normalizeSettings({
    sites: { instagram: { enabled: true, hideReels: true, hideExplore: true, hideSuggested: true } },
  });
  await runSiteFixture(browser, {
    name: "Instagram",
    siteId: "instagram",
    settings: igSettings,
    html: `<!doctype html><html><body>
      <div id="dm-inbox" style="height:60px">Direct Messages</div>
      <a id="reels-nav" href="/reels/" style="display:block;height:40px">Reels</a>
      <a id="explore-nav" href="/explore/" style="display:block;height:40px">Explore</a>
      <main>
        <article id="friend-post" style="display:block;height:240px">Friend photo</article>
        <article id="reel-post" style="display:block;height:240px"><a href="/reel/xyz123/">Reel clip</a></article>
        <article id="suggested-post" style="display:block;height:240px"><span>Suggested for you</span></article>
      </main>
    </body></html>`,
    checks: {
      dmVisible: { selector: "#dm-inbox", expectHidden: false },
      friendPostVisible: { selector: "#friend-post", expectHidden: false },
      reelsNavHidden: { selector: "#reels-nav", expectHidden: true },
      exploreNavHidden: { selector: "#explore-nav", expectHidden: true },
      reelPostHidden: { selector: "#reel-post", expectHidden: true },
      suggestedPostHidden: { selector: "#suggested-post", expectHidden: true },
    },
  });

  // 3. Facebook DOM
  await runSiteFixture(browser, {
    name: "Facebook",
    siteId: "facebook",
    settings: Engine.normalizeSettings(null),
    html: `<!doctype html><html><body>
      <div id="events-card" style="height:120px">Family Events</div>
      <a id="fb-reels-link" href="/reels/" style="display:block;height:40px">Reels</a>
      <div id="fb-reels-pagelet" data-pagelet="FeedUnit_Reels" style="display:block;height:260px">Reels carousel</div>
    </body></html>`,
    checks: {
      eventsVisible: { selector: "#events-card", expectHidden: false },
      reelsLinkHidden: { selector: "#fb-reels-link", expectHidden: true },
      reelsPageletHidden: { selector: "#fb-reels-pagelet", expectHidden: true },
    },
  });

  // 4. X (Twitter) DOM
  await runSiteFixture(browser, {
    name: "X",
    siteId: "x",
    settings: Engine.normalizeSettings(null),
    html: `<!doctype html><html><body>
      <div role="tablist">
        <a id="tab-foryou" role="tab" style="display:block;height:44px"><span>For you</span></a>
        <a id="tab-following" role="tab" style="display:block;height:44px"><span>Following</span></a>
      </div>
      <div data-testid="sidebarColumn"><section id="trending" aria-labelledby="t1" style="display:block;height:200px">Trending</section></div>
    </body></html>`,
    checks: {
      followingVisible: { selector: "#tab-following", expectHidden: false },
      forYouHidden: { selector: "#tab-foryou", expectHidden: true },
      trendingHidden: { selector: "#trending", expectHidden: true },
    },
  });

  // 5. Reddit DOM (home feed hidden, direct subreddit link stays visible)
  const redditSettings = Engine.normalizeSettings({
    sites: { reddit: { enabled: true, hideHomeFeed: true } },
  });
  await runSiteFixture(browser, {
    name: "Reddit Home",
    siteId: "reddit",
    settings: redditSettings,
    html: `<!doctype html><html><body>
      <div id="reddit-search" style="height:48px">Search Reddit</div>
      <shreddit-app routename="frontpage" pagetype="popular">
        <shreddit-feed id="shreddit-home" reload-url="/svc/shreddit/feeds/popular-feed?sort=BEST" style="display:block;height:400px">Infinite feed</shreddit-feed>
      </shreddit-app>
    </body></html>`,
    checks: {
      searchVisible: { selector: "#reddit-search", expectHidden: false },
      homeFeedHidden: { selector: "#shreddit-home", expectHidden: true },
    },
  });
  await runSiteFixture(browser, {
    name: "Reddit Subreddit",
    siteId: "reddit",
    settings: redditSettings,
    html: `<!doctype html><html><body>
      <shreddit-app routename="subreddit" pagetype="community">
        <shreddit-feed id="shreddit-sub" reload-url="/svc/shreddit/community-more-posts/hot/?name=mac" style="display:block;height:400px">Subreddit posts</shreddit-feed>
      </shreddit-app>
    </body></html>`,
    checks: {
      subredditFeedVisible: { selector: "#shreddit-sub", expectHidden: false },
    },
  });

  // 6. LinkedIn DOM
  const liSettings = Engine.normalizeSettings({
    sites: { linkedin: { enabled: true, hideHomeFeed: true } },
  });
  await runSiteFixture(browser, {
    name: "LinkedIn",
    siteId: "linkedin",
    settings: liSettings,
    html: `<!doctype html><html><body>
      <div id="li-messages" style="height:56px">Messages & Jobs</div>
      <main class="scaffold-layout__main">
        <div id="li-feed" class="scaffold-finite-scroll" style="display:block;height:400px">LinkedIn Feed</div>
      </main>
    </body></html>`,
    checks: {
      messagesVisible: { selector: "#li-messages", expectHidden: false },
      feedHidden: { selector: "#li-feed", expectHidden: true },
    },
  });

  // 7. Safari Popup (Active + Kids Lock)
  const popupCtx = await browser.newContext({ viewport: { width: 316, height: 480 }, deviceScaleFactor: 2 });
  const popupPage = await popupCtx.newPage();
  const popupErrors = [];
  popupPage.on("pageerror", (e) => popupErrors.push(e.message));

  await popupPage.addInitScript(() => {
    const mockSettings = {
      schemaVersion: 1,
      globalEnabled: true,
      kidsLock: { enabled: false },
      focusSchedule: { mode: "always", startHour: 8, startMinute: 0, endHour: 18, endMinute: 0 },
      sites: {
        youtube: { enabled: true, hideShorts: true, redirectShorts: true, hideHomeFeed: true, hideSidebar: false, hideEndScreens: false, hideComments: false },
        instagram: { enabled: true, hideReels: true, hideExplore: true, hideSuggested: false },
        facebook: { enabled: true, hideReels: true },
        x: { enabled: true, hideForYou: true },
        reddit: { enabled: true, hideHomeFeed: false },
        linkedin: { enabled: true, hideHomeFeed: false },
      },
    };
    window.__mockSettings = mockSettings;
    window.browser = {
      tabs: { query: async () => [{ url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ" }] },
      runtime: {
        getURL: (p) => "/" + p.replace(/^\/+/, ""),
        sendMessage: async (msg) => {
          if (msg.type === "getSettings") return { ok: true, settings: window.__mockSettings };
          if (msg.type === "updateSettings") {
            if (window.__mockSettings.kidsLock.enabled) return { ok: false, locked: true, settings: window.__mockSettings };
            window.__mockSettings = msg.settings;
            return { ok: true, settings: window.__mockSettings };
          }
          return { ok: true };
        },
      },
    };
  });

  const makeStaticServer = (rootDir) => http.createServer((req, res) => {
    let rel = (req.url || "/").split("?")[0].replace(/^\/+/, "") || "index.html";
    const fp = path.join(rootDir, rel);
    if (!fs.existsSync(fp) || fs.statSync(fp).isDirectory()) { res.writeHead(404); res.end(); return; }
    const ext = path.extname(fp).toLowerCase();
    const ct = { ".html": "text/html", ".css": "text/css", ".js": "text/javascript", ".json": "application/json", ".png": "image/png", ".jpg": "image/jpeg", ".svg": "image/svg+xml" }[ext] || "application/octet-stream";
    res.writeHead(200, { "Content-Type": ct });
    fs.createReadStream(fp).pipe(res);
  }).unref();

  const extSrv = makeStaticServer(EXT_DIR);
  await new Promise((r) => extSrv.listen(0, "127.0.0.1", r));
  const extPort = extSrv.address().port;

  await popupPage.goto(`http://127.0.0.1:${extPort}/popup.html`, { waitUntil: "networkidle" });
  await popupPage.waitForTimeout(250);
  const popupMetrics = await popupPage.evaluate(() => ({
    scrollW: document.documentElement.scrollWidth,
    clientW: document.documentElement.clientWidth,
    toggleCount: document.querySelectorAll('input[type="checkbox"]').length,
    siteLabel: document.getElementById("sb-site-label").textContent,
    brokenImgs: Array.from(document.images).filter((i) => !i.complete || i.naturalWidth === 0).length,
  }));
  console.log("Popup active metrics:", JSON.stringify(popupMetrics));
  assert(popupMetrics.scrollW <= popupMetrics.clientW, "Popup horizontal overflow!");
  assert(popupMetrics.brokenImgs === 0, "Popup broken image!");
  assert(popupMetrics.toggleCount >= 4, "Expected YouTube toggles in popup!");
  await popupPage.screenshot({ path: path.join(OUT_DIR, "popup-youtube-active.png"), fullPage: true });

  await popupPage.addInitScript(() => { window.__mockSettings.kidsLock.enabled = true; });
  await popupPage.reload({ waitUntil: "networkidle" });
  await popupPage.waitForTimeout(250);
  const lockedState = await popupPage.evaluate(() => ({
    bannerHidden: document.getElementById("sb-kids-banner").hidden,
    allDisabled: Array.from(document.querySelectorAll('input[type="checkbox"]')).every((i) => i.disabled),
  }));
  console.log("Popup Kids Lock state:", JSON.stringify(lockedState));
  assert(!lockedState.bannerHidden && lockedState.allDisabled, "Kids Lock popup guard failed!");
  await popupPage.screenshot({ path: path.join(OUT_DIR, "popup-kids-locked.png"), fullPage: true });
  assert(popupErrors.length === 0, "Popup errors: " + popupErrors.join("; "));
  await popupCtx.close();
  extSrv.close();

  // 8. Website check on 1440px & 390px: live state: every buy button opens the App Store listing, no other checkout, no old-app testimonials
  const docsSrv = makeStaticServer(DOCS_DIR);
  await new Promise((r) => docsSrv.listen(0, "127.0.0.1", r));
  const docsPort = docsSrv.address().port;
  for (const vp of [{ name: "desktop-1440", width: 1440, height: 900 }, { name: "mobile-390", width: 390, height: 844 }]) {
    const wCtx = await browser.newContext({ viewport: { width: vp.width, height: vp.height }, deviceScaleFactor: 2 });
    const wPage = await wCtx.newPage();
    const wErrors = [];
    wPage.on("pageerror", (e) => wErrors.push(e.message));
    await wPage.goto(`http://127.0.0.1:${docsPort}/index.html`, { waitUntil: "networkidle" });
    // Bring each image into view and wait until it has decoded. A fast scroll
    // back to the top cancels loading="lazy" images that have not finished,
    // which showed up as one broken image at the 390px width.
    await wPage.evaluate(async () => {
      const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
      for (const img of Array.from(document.images)) {
        img.scrollIntoView({ block: "center" });
        const start = Date.now();
        while ((!img.complete || img.naturalWidth === 0) && Date.now() - start < 4000) await sleep(50);
      }
      window.scrollTo(0, 0);
    });
    await wPage.waitForLoadState("networkidle");
    await wPage.waitForTimeout(300);
    const metrics = await wPage.evaluate(() => ({
      overflow: document.documentElement.scrollWidth - document.documentElement.clientWidth,
      brokenImgs: Array.from(document.images).filter((i) => !i.complete || i.naturalWidth === 0).map((i) => i.currentSrc || i.src),
      marqueeCards: document.querySelectorAll(".voices-track > *").length,
      buyLinks: document.querySelectorAll('a[href*="go.saneapps.com/buy"], a[href*="github.com/sponsors"]:not([data-cta="donate"])').length,
      demoLink: document.querySelector("#dave a[href*='id6759464256']")?.href,
      demoFits: Array.from(document.querySelectorAll(".demo-cover")).some((button) => {
        const box = button.getBoundingClientRect();
        return box.width > 0 && Array.from(button.children).every((item) => {
          const rect = item.getBoundingClientRect();
          return rect.top >= box.top && rect.bottom <= box.bottom;
        });
      }),
      ctaTexts: Array.from(document.querySelectorAll("a.btn-primary, a.nav-cta")).map((a) => a.textContent.trim()),
      ctaLinks: Array.from(document.querySelectorAll("a.btn-primary, a.nav-cta")).map((a) => a.href),
      parentsPColor: (() => {
        const p = document.querySelector("#parents p");
        return p ? getComputedStyle(p).color : "";
      })(),
    }));
    console.log(`Website ${vp.name}:`, JSON.stringify(metrics));
    assert(wErrors.length === 0, `Website ${vp.name} JS errors: ${wErrors.join("; ")}`);
    assert(metrics.overflow <= 0, `Website ${vp.name} horizontal overflow: ${metrics.overflow}`);
    assert(metrics.brokenImgs.length === 0, `Website ${vp.name} broken images: ${JSON.stringify(metrics.brokenImgs)}`);
    assert(metrics.marqueeCards === 0, `Website ${vp.name} must not show old-app testimonials, got ${metrics.marqueeCards}`);
    assert(metrics.buyLinks === 0, `Website ${vp.name} must sell only through the App Store, got ${metrics.buyLinks}`);
    assert(metrics.ctaTexts.length > 0 && metrics.ctaTexts.every((s) => s === "View on App Store"), `Website ${vp.name} CTAs must all say View on App Store, got ${JSON.stringify(metrics.ctaTexts)}`);
    assert(metrics.demoFits, "Demo controls must fit the visible video");
    assert([metrics.demoLink, ...metrics.ctaLinks].every((h) => h === "https://apps.apple.com/us/app/sanebar-calm-safari-feeds/id6759464256"), `Website ${vp.name} CTAs must open the App Store listing, got ${JSON.stringify(metrics.ctaLinks)}`);
    assert(metrics.parentsPColor === "rgb(255, 255, 255)", `Website #parents text must be pure white, got ${metrics.parentsPColor}`);
    await wCtx.close();
  }
  docsSrv.close();

  console.log("ALL 6-SITE DOM + POPUP + WEBSITE VERIFICATION CHECKS PASSED!");
} finally {
  await browser.close();
}
