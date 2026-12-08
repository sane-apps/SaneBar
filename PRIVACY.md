# Privacy & Permissions — SaneBar

SaneBar is built to protect your attention without collecting your data.

## The Short Version (SaneBar 3.0 — Safari Extension for Mac, iPhone, and iPad)

- **Zero accounts, zero analytics, zero tracking:** SaneBar does not collect browsing history, URLs, search queries, usage metrics, crash telemetry, or personal identifiers.
- **No SaneApps servers:** The extension and universal app run 100% on your device. SaneBar makes zero network requests to SaneApps or third-party servers.
- **Least-privilege Safari permissions:** The Safari Web Extension requests access strictly to the six websites you choose to filter (`youtube.com`, `instagram.com`, `facebook.com`, `x.com`/`twitter.com`, `reddit.com`, and `linkedin.com`). It never asks for access to banking, email, shopping, or all-websites permissions.
- **Local Keychain Kids Lock:** When you set a 4-digit Kids Lock PIN, SaneBar stores only a randomly salted SHA-256 hash inside your local Apple Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). The PIN is never saved in plaintext and never leaves your device.
- **Optional private iCloud sync:** Toggle preferences sync between your own Mac, iPhone, and iPad using Apple's private `NSUbiquitousKeyValueStore` tied to your Apple ID. SaneApps cannot read or access your iCloud data.
- **App Store privacy manifest:** Declared accurately in `SaneBar/PrivacyInfo.xcprivacy` (`NSPrivacyTracking = false`, zero collected data types, `UserDefaults` used strictly for app-group settings sharing with the bundled Safari extension).

## Safari Scope Note on iPhone & iPad

Apple's iOS and iPadOS sandboxing restricts Safari Web Extensions to Safari tabs. SaneBar cannot read or modify standalone third-party apps (such as the native YouTube or Instagram apps). For kids' devices, SaneBar includes a 60-second Apple Screen Time checklist to hide standalone video apps so links open calmly in Safari.

## Retired Legacy Menu Bar App (v2.1.91 and earlier)

The retired free MIT macOS menu bar organizer (`v2.1.91`, preserved on the `legacy-menubar` branch and `v2.1.91-menubar` tag) requested macOS Accessibility access solely to inspect and arrange menu bar icons locally, and checked `sanebar.com/appcast.xml` via Sparkle for updates. SaneBar 3.0 does not request Accessibility, Screen Recording, or any macOS system privacy permission beyond standard Safari extension activation.

## 100% Transparent Code

SaneBar's source code is publicly auditable at https://github.com/sane-apps/SaneBar under the PolyForm Shield License 1.0.0.

## Contact

Questions about privacy? Email `hi@saneapps.com`.
