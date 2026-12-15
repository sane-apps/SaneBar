# Security Policy

> [README](README.md) · [ARCHITECTURE](ARCHITECTURE.md) · [DEVELOPMENT](DEVELOPMENT.md) · [PRIVACY](PRIVACY.md) · [SECURITY](SECURITY.md)

## Supported Versions

Only the latest SaneBar 3 release on the App Store receives fixes. The retired
menu bar app (v2.1.91 and earlier) receives none.

---

## Reporting a Vulnerability

**Please do NOT report security vulnerabilities through public GitHub issues.**

Instead, please report them via email to: **hi@saneapps.com** (or create a private security advisory on GitHub if available).

Include:
- Description of the vulnerability
- Steps to reproduce
- Potential impact
- Any suggested fixes (optional)

Reports are read by the maintainer.

---

## Security Model

SaneBar (version 3 and later) is a Safari Web Extension with a small container
app for Mac, iPhone and iPad. It:

1. **Runs only on six sites**: Safari host permissions are limited to
   `youtube.com`, `instagram.com`, `facebook.com`, `x.com`/`twitter.com`,
   `reddit.com` and `linkedin.com`. Extension permissions are `storage` and
   `nativeMessaging` only.
2. **Requests no macOS or iOS privacy permissions**: no Accessibility, Screen
   Recording, location, contacts or photos.
3. **Stores settings on the device** in the app's sandboxed App Group
   (`group.com.sanebar.app`). An optional iCloud key-value copy exists only in
   builds that turn it on, and never carries the Kids Lock.
4. **Makes no network requests of its own**: no analytics, no accounts, no
   update checks (updates come from the App Store).

### Kids Lock

The Kids Lock PIN is stored as a randomly salted SHA-256 hash in the local
Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). After five
wrong PINs, entry pauses for progressively longer. The lock is a parental
convenience, not a security boundary against someone who controls the device:
a person with the device passcode or Mac admin rights can remove the app or
turn the extension off in Safari. Pair it with Apple Screen Time for kids'
devices.

---

## Retired Menu Bar App

The retired macOS menu bar icon manager (v2.1.91 and earlier, branch
`legacy-menubar`, tag `v2.1.91-menubar`) is closed and receives no fixes,
security or otherwise. Its old audits and notes are in git history.

---

## Privacy

SaneBar does **not** collect or upload anything:

- No browsing history, page content, names or emails
- No crash reporting to external services
- No account required
- No analytics or app counts

See [PRIVACY.md](PRIVACY.md) for the full privacy policy.
