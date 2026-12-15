# SaneBar Development Guide

> [README](README.md) · [ARCHITECTURE](ARCHITECTURE.md) · [DEVELOPMENT](DEVELOPMENT.md) · [PRIVACY](PRIVACY.md) · [SECURITY](SECURITY.md)

Everything you need to build, test, and change SaneBar: the Safari extension
that hides short-video and endless feeds in Safari on Mac, iPhone and iPad.
For how it works inside, read [ARCHITECTURE.md](ARCHITECTURE.md).

> **Not this app:** the retired macOS menu bar icon manager (v2.1.91 and
> earlier) is closed and gone. Its code is only on the `legacy-menubar` branch
> and `v2.1.91-menubar` tag. Do not build, install, run, test or fix it.

---

## Quick Start

```bash
git clone https://github.com/sane-apps/SaneBar.git
cd SaneBar
node --test SafariExtension/tests/*.test.mjs   # extension engine, ruleset, popup, project config
./Scripts/SaneMaster.rb verify                 # build the Mac app + run the Swift tests
./Scripts/SaneMaster.rb test_mode              # kill -> build -> launch the Mac app
```

Requirements:

- **Xcode 16+** (macOS 15 Sequoia or later to build). The app runs on
  macOS 14+, iOS 18+ and iPadOS 18+.
- **Node.js 18+** for the extension tests.
- **Ruby 3+** for the helper scripts (macOS ships one; no gems needed).
- **XcodeGen** (`brew install xcodegen`) when you add or remove source files.

`Scripts/SaneMaster.rb` is a thin dispatcher: on the original maintainer's
machines it uses private SaneApps tooling; everywhere else it falls back to
`Scripts/SaneMaster_standalone.rb`, which wraps plain `xcodebuild`. The
standalone commands are `build`, `test`, `verify`, `test_mode`, `launch`, and
`help`. Without the wrapper:

```bash
xcodebuild -scheme SaneBar -configuration Debug build      # Mac app + extension
xcodebuild -scheme SaneBariOS -configuration Debug build -destination 'generic/platform=iOS Simulator'
```

Community builds use the `Debug` configuration (ad-hoc signing). `Release`
needs the maintainer's team and will not sign for anyone else.

After launching the Mac app, turn the extension on in Safari > Settings >
Extensions. That tick must be done by a person; software cannot switch it on.

## Adding or Removing Files

`project.yml` is the source of truth; the committed `.xcodeproj` is a
convenience snapshot. After adding or removing source files run
`xcodegen generate` and commit the regenerated project. Extension resources
(`SafariExtension/Resources/*`) are listed one by one in `project.yml` for both
extension targets; add a new resource to both.

## Changing Site Rules

Site selectors live in `SafariExtension/Resources/rules.json`. When a site
changes its layout:

1. Update the selectors in `rules.json` and bump `rulesetVersion`.
2. Add or update a case in `SafariExtension/tests/engine.test.mjs` or
   `dom_and_popup.test.mjs` that fails without the fix.
3. Run `node --test SafariExtension/tests/*.test.mjs`.
4. Check the real site in Safari before claiming the fix works.

## Settings Contract

The settings JSON (`schemaVersion: 1`) is shared by `engine.js`
(`DEFAULT_SETTINGS`) and `Shared/SaneBarSettings.swift`. Change both together;
the Swift suite checks they match. The schema is in
[SafariExtension/README.md](SafariExtension/README.md).

## Kids Lock Rules

- `kidsLock.enabled` changes only in the container app after the PIN is
  checked. The popup and `background.js` must never turn it off.
- Kids Lock never travels through iCloud.
- Tests for these rules live in `Tests/SaneBarUniversalTests.swift`; keep them
  failing-first when you change the lock.

## Testing

- `node --test SafariExtension/tests/*.test.mjs`
- `./Scripts/SaneMaster.rb verify` (Swift Testing: `Tests/SaneBarUniversalTests.swift`)
- Customer-screen sweep (maintainer Mac only):
  `ruby Scripts/customer_ui_action_sweep.rb --plan` shows what it would press;
  the action list is `Tests/CustomerUIActions.yml`.
- Stream live app logs:
  `log stream --predicate 'subsystem == "com.sanebar.app"' --level info`.

## Releases

SaneBar 3 ships only through the App Store as one universal purchase
(Mac, iPhone, iPad). The maintainer signs and submits releases.

- Pull requests must never touch `docs/appcast.xml`, `docs/_redirects`, or
  release artifacts. The appcast belongs to the retired menu-bar app and is
  not part of SaneBar 3.

## Troubleshooting

| Problem | Fix |
|---------|-----|
| "File not found" after adding a file | `xcodegen generate` |
| Phantom build errors | Delete DerivedData for SaneBar and rebuild |
| Extension does nothing in Safari | Turn it on in Safari > Settings > Extensions and allow it on the six sites |
| Popup changes are refused | Kids Lock is on; unlock it in the app with the PIN |
