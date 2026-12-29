// Guards the project settings that unit tests cannot see: bundle IDs, iCloud flag, entitlements.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const read = (rel) => readFileSync(join(root, rel), "utf8");

function targets(yml) {
  const out = {};
  const body = yml.slice(yml.indexOf("\ntargets:\n"));
  let name = null;
  for (const line of body.split("\n")) {
    const head = line.match(/^  ([A-Za-z0-9]+):\s*$/);
    if (head) { name = head[1]; out[name] = { ids: [], text: "" }; continue; }
    if (!name) continue;
    out[name].text += line + "\n";
    const id = line.match(/PRODUCT_BUNDLE_IDENTIFIER:\s*(\S+)/);
    if (id) out[name].ids.push(id[1]);
  }
  return out;
}

test("Mac and iPhone apps share one bundle ID, the one on the App Store record", () => {
  const t = targets(read("project.yml"));
  assert.deepEqual(t.SaneBar.ids, ["com.sanebar.app"]);
  assert.deepEqual(t.SaneBariOS.ids, t.SaneBar.ids, "one App Store purchase needs one bundle ID on every platform");
  assert.deepEqual(t.SaneBarSafariExtensionMac.ids, ["com.sanebar.app.SafariExtension"]);
  assert.deepEqual(t.SaneBarSafariExtensioniOS.ids, t.SaneBarSafariExtensionMac.ids);
  assert.ok(!read("project.yml").includes("com.saneapps.sanebar"), "one ID only: com.sanebar.app");
  // Mac build numbers must keep rising across every upload the record has ever had; the last menu-bar build was 2191.
  const build = Number(read("project.yml").match(/CURRENT_PROJECT_VERSION:\s*"(\d+)"/)[1]);
  assert.ok(build > 2191, `build number ${build} must be above 2191`);
});

test("Safari lists the extension with the app's version", () => {
  const app = read("project.yml").match(/MARKETING_VERSION:\s*"([\d.]+)"/)[1];
  assert.equal(JSON.parse(read("SafariExtension/Resources/manifest.json")).version, app);
});

test("iCloud sync is off in every configuration and no target carries the iCloud entitlement", () => {
  const t = targets(read("project.yml"));
  for (const name of ["SaneBar", "SaneBariOS"]) {
    const text = t[name].text;
    assert.match(text, /base:[\s\S]*?SANEBAR_ICLOUD_ENABLED: "NO"/, `${name} base`);
    assert.match(text, /Release:[\s\S]*?SANEBAR_ICLOUD_ENABLED: "NO"/, `${name} Release keeps iCloud sync off (KV sync unproven)`);
  }
  for (const plist of ["SaneBar/Info-macOS.plist", "SaneBar/Info-iOS.plist"]) {
    assert.match(read(plist), /<key>SaneBarICloudEnabled<\/key>\s*<string>\$\(SANEBAR_ICLOUD_ENABLED\)<\/string>/, plist);
  }
  const kv = "com.apple.developer.ubiquity-kvstore-identifier";
  const group = "group.com.sanebar.app";
  for (const ent of ["SaneBar/SaneBarMac.entitlements", "SaneBar/SaneBariOS.entitlements"]) {
    assert.ok(!read(ent).includes(kv), `${ent}: iCloud key-value entitlement stays out while sync is off`);
    assert.ok(read(ent).includes(group), ent);
  }
  for (const ent of ["SafariExtension/SaneBarSafariExtensionMac.entitlements", "SafariExtension/SaneBarSafariExtensioniOS.entitlements"]) {
    assert.ok(!read(ent).includes(kv), `${ent}: the extension never talks to iCloud`);
    assert.ok(read(ent).includes(group), ent);
  }
  assert.ok(read("SaneBar/SaneBarMac.entitlements").includes("com.apple.security.app-sandbox"));
  assert.ok(read("SafariExtension/SaneBarSafariExtensionMac.entitlements").includes("com.apple.security.app-sandbox"));
});

test("Public AGENTS.md and CLAUDE.md contain no private machine blocks and match SaneBar 3.0 licensing", () => {
  for (const doc of ["AGENTS.md", "CLAUDE.md"]) {
    const text = read(doc);
    assert.ok(!text.includes("mac-only-mini"), `${doc} must not contain private fleet machine rules`);
    assert.ok(!text.includes("sane-local"), `${doc} must not contain private host names`);
    assert.ok(!text.includes("Beelink"), `${doc} must not contain private machine details`);
    assert.ok(!text.includes("/Users/"), `${doc} must not contain local machine paths`);
  }
  const agents = read("AGENTS.md");
  assert.ok(!agents.includes("SaneBar is sunset"), "AGENTS.md must not say SaneBar 3.0 is sunset");
  assert.ok(agents.includes("PolyForm Shield License 1.0.0"), "AGENTS.md must match LICENSE (PolyForm Shield 1.0.0)");
});

test("App Store prep: export-compliance key in both app plists and a privacy manifest in all four targets", () => {
  for (const plist of ["SaneBar/Info-macOS.plist", "SaneBar/Info-iOS.plist"]) {
    assert.match(read(plist), /<key>ITSAppUsesNonExemptEncryption<\/key>\s*<false\/>/, plist);
  }
  const t = targets(read("project.yml"));
  for (const name of ["SaneBar", "SaneBariOS"]) assert.match(t[name].text, /PrivacyInfo\.xcprivacy/, name);
  for (const name of ["SaneBarSafariExtensionMac", "SaneBarSafariExtensioniOS"]) assert.match(t[name].text, /SafariExtension\/PrivacyInfo\.xcprivacy/, name);
});

// 9 Dec 2026: a phone browser's night mode (Brave on iPhone, Dark Reader) lightened the site's dark
// text but left the light hero behind it, so the page was pale grey on white. Every page now tells
// such tools, and browsers that force a dark look, to leave its own colours alone.
test("every site page opts out of forced dark restyling", async () => {
  const { readdirSync } = await import("node:fs");
  const pages = readdirSync(join(root, "docs")).filter((f) => f.endsWith(".html"));
  assert.ok(pages.includes("index.html") && pages.length >= 5, "expected the site's pages in docs/");
  for (const page of pages) {
    const html = read(join("docs", page));
    assert.match(html, /<meta name="darkreader-lock">/, `${page}: missing darkreader-lock`);
    assert.match(html, /<meta name="color-scheme" content="only light">/, `${page}: missing color-scheme`);
  }
});

test("rules.json marks exactly the seven Pro site rules", () => {
  const { sites } = JSON.parse(read("SafariExtension/Resources/rules.json"));
  const marked = Object.entries(sites).flatMap(([site, def]) =>
    Object.entries({ ...def.redirects, ...def.rules }).filter(([, rule]) => rule.pro).map(([key]) => `${site}.${key}`));
  assert.deepEqual(marked, [
    "youtube.hideHomeFeed", "youtube.hideSidebar", "youtube.hideEndScreens", "youtube.hideComments",
    "instagram.hideSuggested", "reddit.hideHomeFeed", "linkedin.hideHomeFeed",
  ]);
});

// No unit test can open the SwiftUI screens, so the next two read the wiring that was once missing.
test("every rule switch on iPhone and iPad goes through the Pro check, Reddit and LinkedIn included", () => {
  const screens = read("App/ContentView+iOS.swift") + read("App/ContentView+iPad.swift");
  const switches = screens.split("\n").filter((line) => line.includes("Toggle(isOn:") && line.includes(".isOn"));
  assert.equal(switches.length, 2, "expected the iPhone site card and the shared rule row");
  for (const line of switches) assert.match(line, /gated\(/, line.trim());
});

test("the schedule is titled once per screen, and the Pro badge and the paywall keep 13-point text", () => {
  const phone = read("App/ContentView+iOS.swift");
  const grid = phone.slice(phone.indexOf("var focusScheduleGrid"), phone.indexOf("func phoneSiteCard("));
  assert.doesNotMatch(grid, /Text\("Focus Schedule"\)/, "the iPhone card around the grid already carries the title");
  assert.match(phone, /proSectionCard\(title: "Focus Schedule"/);
  assert.match(read("App/ContentView+iPad.swift"), /padSidebarLabel\("Focus Schedule"\)/);
  const main = read("App/ContentView.swift");
  const badge = main.slice(main.indexOf("var proBadge:"), main.indexOf("func siteSectionCard<"));
  const sizes = [...(badge + read("App/PaywallView.swift")).matchAll(/Text\([^\n]*\n\s*\.font\(\.system\(size: (?:fs\()?([\d.]+)/g)].map((m) => Number(m[1]));
  assert.ok(sizes.length >= 8, "expected the badge and the paywall texts");
  assert.ok(Math.min(...sizes) >= 13, `smallest text is ${Math.min(...sizes)} points`);
});

test("About says Basic is free, not that the app is a purchase", () => {
  const line = read("App/ContentView.swift").match(/#else\n\s*static let aboutLine = "(.*)"/)[1];
  assert.match(line, /^Basic is free\. Pro is one optional purchase/);
});

test("after an offline start the App Store is asked again on return and when the paywall opens", () => {
  const content = read("App/ContentView.swift");
  const onReturn = content.slice(content.indexOf(".onChange(of: scenePhase) {"), content.indexOf(".onAppear {"));
  assert.match(onReturn, /if !entitlementManager\.purchaseInProgress \{/, "closing Apple's purchase sheet must not start a competing check");
  assert.match(onReturn, /entitlementManager\.checkEntitlement\(\)/);
  assert.match(onReturn, /entitlementManager\.loadProducts\(\)/);
  assert.match(read("App/PaywallView.swift"), /\.task \{ await entitlementManager\.loadProducts\(\) \}/);
});

test("public agent notes hold no private machine details and match the licence", () => {
  for (const doc of ["AGENTS.md", "CLAUDE.md"]) {
    const text = read(doc);
    for (const word of ["mac-only-mini", "sane-local", "Beelink", "/Users/"]) {
      assert.ok(!text.includes(word), `${doc} must not contain ${word}`);
    }
  }
  const agents = read("AGENTS.md");
  assert.ok(!agents.includes("SaneBar is sunset"), "AGENTS.md must not say SaneBar 3 is sunset");
  assert.ok(agents.includes("PolyForm Shield License 1.0.0"), "AGENTS.md must name the current licence");
});
