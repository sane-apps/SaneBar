import fs from "node:fs";
import path from "node:path";
import http from "node:http";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { chromium } = require("/opt/homebrew/lib/node_modules/playwright");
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

const browser = await chromium.launch({
  executablePath: "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
  headless: true,
});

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
  });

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

  // 8. Website check on 1440px & 390px: pre-launch state (Stephan, Dec 8 1:35 PM): buy buttons say Coming soon, no price CTA, no old-app testimonials
  const docsSrv = makeStaticServer(DOCS_DIR);
  await new Promise((r) => docsSrv.listen(0, "127.0.0.1", r));
  const docsPort = docsSrv.address().port;
  for (const vp of [{ name: "desktop-1440", width: 1440, height: 900 }, { name: "mobile-390", width: 390, height: 844 }]) {
    const wCtx = await browser.newContext({ viewport: { width: vp.width, height: vp.height }, deviceScaleFactor: 2 });
    const wPage = await wCtx.newPage();
    const wErrors = [];
    wPage.on("pageerror", (e) => wErrors.push(e.message));
    await wPage.goto(`http://127.0.0.1:${docsPort}/index.html`, { waitUntil: "networkidle" });
    // Scroll the whole page so loading="lazy" images below the fold actually load before the broken-image check.
    await wPage.evaluate(async () => {
      for (let y = 0; y < document.documentElement.scrollHeight; y += 500) { window.scrollTo(0, y); await new Promise((r) => setTimeout(r, 50)); }
      window.scrollTo(0, 0);
    });
    await wPage.waitForLoadState("networkidle");
    await wPage.waitForTimeout(300);
    const metrics = await wPage.evaluate(() => ({
      overflow: document.documentElement.scrollWidth - document.documentElement.clientWidth,
      brokenImgs: Array.from(document.images).filter((i) => !i.complete || i.naturalWidth === 0).length,
      marqueeCards: document.querySelectorAll(".voices-track > *").length,
      buyLinks: document.querySelectorAll('a[href*="go.saneapps.com/buy"], a[href*="github.com/sponsors"]:not([data-cta="donate"])').length,
      ctaTexts: Array.from(document.querySelectorAll("a.btn-primary, a.nav-cta")).map((a) => a.textContent.trim()),
      parentsPColor: (() => {
        const p = document.querySelector("#parents p");
        return p ? getComputedStyle(p).color : "";
      })(),
    }));
    console.log(`Website ${vp.name}:`, JSON.stringify(metrics));
    assert(wErrors.length === 0, `Website ${vp.name} JS errors: ${wErrors.join("; ")}`);
    assert(metrics.overflow <= 0, `Website ${vp.name} horizontal overflow: ${metrics.overflow}`);
    assert(metrics.brokenImgs === 0, `Website ${vp.name} broken images: ${metrics.brokenImgs}`);
    assert(metrics.marqueeCards === 0, `Website ${vp.name} must not show old-app testimonials, got ${metrics.marqueeCards}`);
    assert(metrics.buyLinks === 0, `Website ${vp.name} must have no purchase links before the App Store listing exists, got ${metrics.buyLinks}`);
    assert(metrics.ctaTexts.length > 0 && metrics.ctaTexts.every((s) => s === "Coming soon"), `Website ${vp.name} CTAs must all say Coming soon, got ${JSON.stringify(metrics.ctaTexts)}`);
    assert(metrics.parentsPColor === "rgb(255, 255, 255)", `Website #parents text must be pure white, got ${metrics.parentsPColor}`);
    await wCtx.close();
  }
  docsSrv.close();

  console.log("ALL 6-SITE DOM + POPUP + WEBSITE VERIFICATION CHECKS PASSED!");
} finally {
  await browser.close();
}
