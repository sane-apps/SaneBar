# SaneBar Safari Web Extension (`SafariExtension/`)

Universal Safari Web Extension payload for macOS 14+, iOS 18+, and iPadOS 18+.

## Native Messaging Contract (for Swift `SafariWebExtensionHandler`)
- `NATIVE_APP_ID`: `com.sanebar.app`. This is the one bundle ID of the Mac, iPhone and iPad app (one ID is what lets a single App Store purchase cover all three). The extension is `com.sanebar.app.SafariExtension` on every platform. It is the ID of the existing App Store record for SaneBar; the menu-bar app that used it until 2.1.91 is retired.
- Requests from `background.js`:
  - `{ "type": "getSettings" }` -> returns `{ "settings": <SettingsJSON>, "isPro": bool }` read from shared App Group / `NSUbiquitousKeyValueStore`. `isPro` is false until the app has reported a verified purchase; the Setapp build always returns true.
  - `{ "type": "setSettings", "settings": <SettingsJSON> }` -> persists to the App Group **only if `kidsLock.enabled == false`**. The extension never talks to iCloud; the app copies settings to and from iCloud. Without Pro it refuses to switch on a rule marked `"pro": true` in `rules.json`; rules already on stay on and can be switched off.
- Kids Lock belongs to one device. The copy sent to iCloud never carries the lock, a device never takes the lock from iCloud, and a locked device ignores changes arriving from iCloud until a parent unlocks it with the PIN.
- `kidsLock.enabled` can **only** be changed inside the native container app after PIN verification; `background.js` rejects popup edits whenever `kidsLock.enabled == true`.

## Settings JSON Schema (`schemaVersion: 1`)
Matches `Resources/lib/engine.js` `DEFAULT_SETTINGS`:
- `globalEnabled`: `bool`
- `kidsLock`: `{ "enabled": bool }`
- `focusSchedule`: `{ "mode": "always"|"daily"|"weekdays"|"weekends", "startHour": 0..23, "startMinute": 0..59, "endHour": 0..23, "endMinute": 0..59 }`
- `sites`:
  - `youtube`: `{ enabled, hideShorts, redirectShorts, hideHomeFeed, hideSidebar, hideEndScreens, hideComments }`
  - `instagram`: `{ enabled, hideReels, hideExplore, hideSuggested }`
  - `facebook`: `{ enabled, hideReels }`
  - `x`: `{ enabled, hideForYou }`
  - `reddit`: `{ enabled, hideHomeFeed }`
  - `linkedin`: `{ enabled, hideHomeFeed }`

## Tests
```bash
node --test SafariExtension/tests/engine.test.mjs
```
