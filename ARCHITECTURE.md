# SaneBar Architecture

> [README](README.md) · [ARCHITECTURE](ARCHITECTURE.md) · [DEVELOPMENT](DEVELOPMENT.md) · [PRIVACY](PRIVACY.md) · [SECURITY](SECURITY.md)

SaneBar (version 3 and later, on `main`) is a Safari Web Extension plus a small
container app. It hides YouTube Shorts, Instagram and Facebook Reels, X's
"For you" feed, and the Reddit and LinkedIn home feeds in Safari on Mac,
iPhone and iPad.

> **Not this app:** the retired macOS menu bar icon manager (v2.1.91 and
> earlier) is closed. Its code lives only on the `legacy-menubar` branch and
> `v2.1.91-menubar` tag. Do not build, install, run, test or document it.
> Nothing in this file describes it.

## Targets

| Target | Platform | What it is |
|--------|----------|------------|
| `SaneBar` | macOS 14+ | Container app: settings, onboarding, Kids Lock PIN, Focus Hours |
| `SaneBarSafariExtensionMac` | macOS 14+ | The Safari Web Extension, embedded in the Mac app |
| `SaneBariOS` | iOS/iPadOS 18+ | Same container app for iPhone and iPad (`App/ContentView+iOS.swift`, `+iPad.swift`) |
| `SaneBarSafariExtensioniOS` | iOS/iPadOS 18+ | The Safari Web Extension for iPhone and iPad |
| `SaneBarTests` | macOS | Swift Testing suite (`Tests/SaneBarUniversalTests.swift`) |

`project.yml` (XcodeGen) is the source of truth for targets and settings.

## Identifiers

- App bundle ID on every platform: `com.sanebar.app` (one ID lets one App Store
  purchase cover Mac, iPhone and iPad).
- Extension bundle ID: `com.sanebar.app.SafariExtension`.
- App Group shared by app and extension: `group.com.sanebar.app`.
- Both app and extension are sandboxed. Entitlements: app sandbox and the App
  Group, nothing else.

## How It Works

```
Safari page ── content.js ── engine.js + rules.json ── hides elements / redirects /shorts/
                   │
             background.js ── native messaging ── SafariWebExtensionHandler.swift
                                                        │
                                          SaneBarSharedStorage (Shared/SaneBarStore.swift)
                                                        │
                                       App Group settings  ←→  container app (SaneBarStore)
```

1. `SafariExtension/Resources/content.js` runs at `document_start` on the six
   supported sites. It injects CSS at once (no Shorts/Reels flash), redirects
   YouTube `/shorts/` links to `/watch?v=`, and re-applies hiding as the page
   changes.
2. `SafariExtension/Resources/lib/engine.js` holds the settings model
   (`DEFAULT_SETTINGS`, `normalizeSettings`) and turns settings plus
   `rules.json` into the CSS and redirects to apply.
3. `rules.json` is the versioned ruleset: per site, the hosts, rules and
   selectors. Site layout changes are fixed here, backed by tests.
4. `background.js` asks the native side for settings (`getSettings`) and saves
   popup edits (`setSettings`) through native messaging. Edits are refused while
   Kids Lock is on.
5. `SafariWebExtensionHandler.swift` passes each message to
   `SaneBarSharedStorage.handleNativeMessage`, which reads and writes the App
   Group copy of the settings.
6. The container app (`App/`, `Shared/SaneBarStore.swift`) edits the same
   settings, manages Kids Lock, and reports whether the extension is turned on
   in Safari.

The settings JSON schema is documented in
[SafariExtension/README.md](SafariExtension/README.md).

## Shared Code (`Shared/`)

| File | Responsibility |
|------|----------------|
| `SaneBarSettings.swift` | Settings model, mirrors `engine.js` |
| `SaneBarStore.swift` | Load/save settings, native message handling, Kids Lock rules, optional iCloud key-value copy, Safari extension state |
| `KidsLockKeychain.swift` | Stores the salted SHA-256 hash of the Kids Lock PIN in the local Keychain (`AfterFirstUnlockThisDeviceOnly`) |
| `OnboardingModel.swift` | First-run steps |
| `LegacyLoginItemCleanup.swift` | Once per install, removes the "open at login" entry the retired menu-bar app could leave under the same bundle ID |
| `SaneBarSafariBridge.m` | Reads whether the Mac extension is turned on in Safari (Objective-C, works around an SDK threading bug) |

## Kids Lock

- Kids Lock belongs to one device. The copy of settings sent to iCloud never
  carries the lock, and a locked device ignores incoming iCloud changes until a
  parent unlocks it with the PIN.
- `kidsLock.enabled` can change only inside the container app after the PIN is
  checked. The extension popup cannot turn it off.

## iCloud

Optional key-value sync (`NSUbiquitousKeyValueStore`) runs only in a build
whose Info file sets `SaneBarICloudEnabled` and that carries the iCloud
entitlement (build setting `SANEBAR_ICLOUD_ENABLED`). A build without it never
touches iCloud. The extension itself never talks to iCloud.

## Permissions

- Safari host permissions are limited to `youtube.com`, `instagram.com`,
  `facebook.com`, `x.com`/`twitter.com`, `reddit.com` and `linkedin.com`.
- Extension API permissions: `storage` and `nativeMessaging` only.
- No Accessibility, Screen Recording, or other macOS privacy permission.
- No network calls of its own, no analytics, no accounts.

## Tests

- `node --test SafariExtension/tests/*.test.mjs`: engine and ruleset
  (`engine.test.mjs`), popup and DOM behavior (`dom_and_popup.test.mjs`), and
  project configuration (`project_config.test.mjs`).
- `Tests/SaneBarUniversalTests.swift`: Swift Testing suite for settings,
  storage, Kids Lock and the legacy login-item cleanup.
- `Tests/CustomerUIActions.yml`: the list of customer buttons the UI sweep
  (`Scripts/customer_ui_action_sweep.rb`) clicks.
