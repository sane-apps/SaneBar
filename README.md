# SaneBar

![SaneBar: Bring sanity to your browser. Hides Shorts, Reels and endless feeds in Safari on Mac, iPhone and iPad.](docs/images/og-image.png)

**Bring sanity to your browser.**

Hide YouTube Shorts, Instagram Reels, Facebook Reels, X "For you", Reddit, and LinkedIn feeds in Safari on iPhone and iPad. The **$14.99** one-time App Store purchase also covers the Mac version when it arrives — no subscription, no account, no analytics in the App Store edition, **100% Transparent Code** (source-available under [PolyForm Shield License 1.0.0](LICENSE)).

[![GitHub stars](https://img.shields.io/github/stars/sane-apps/SaneBar?style=flat-square)](https://github.com/sane-apps/SaneBar/stargazers)
[![License: PolyForm Shield 1.0.0](https://img.shields.io/badge/License-PolyForm%20Shield%201.0.0-blue.svg?style=flat-square)](LICENSE)
[![Platforms](https://img.shields.io/badge/Platforms-macOS%2014%2B%20%7C%20iOS%2018%2B%20%7C%20iPadOS%2018%2B-0D7F85.svg?style=flat-square)](https://sanebar.com)
[![Pricing](https://img.shields.io/badge/Pricing-%2414.99%20once-green.svg?style=flat-square)](https://apps.apple.com/us/app/sanebar-calm-safari-feeds/id6759464256)
[![Privacy: Zero Tracking](https://img.shields.io/badge/Privacy-Zero%20Tracking-success.svg?style=flat-square)](PRIVACY.md)

[**Get SaneBar on the App Store**](https://apps.apple.com/us/app/sanebar-calm-safari-feeds/id6759464256) · [sanebar.com](https://sanebar.com)

---

## What SaneBar Does

- **YouTube:** Hide Shorts everywhere (shelf, tab, mobile pivot bar, search), automatically open `/shorts/` links in the normal video player, and optionally hide the Home feed, sidebar recommendations, end screens, and comments.
- **Instagram:** Hide Reels, Explore, and suggested posts.
- **Facebook, X, Reddit, and LinkedIn:** Hide Facebook Reels, X's "For you" feed, Reddit's home feed, and LinkedIn's home feed.
- **Kids Lock (PIN):** Lock switches behind a local Keychain-backed 4-digit PIN inside the SaneBar app, paired with a quick Apple Screen Time guide for parents on iPhone and iPad.
- **Focus Hours:** Keep blocking Always On or limit it to daily, weekday, weekend, or overnight windows.
- **Saved on Your Device:** Your toggles are saved on your device. Zero SaneApps accounts or servers.
- **Versioned Ruleset:** Site selectors live in a versioned JSON ruleset (`SafariExtension/Resources/rules.json`) backed by automated tests so layout changes are fixed fast.

## Privacy & Architecture

- **100% on-device:** No SaneApps servers and no browsing history collection. The App Store edition sends no analytics or telemetry. The Setapp edition tells Setapp that the app is being used, and nothing about what you do with it.
- **Least-privilege permissions:** Safari host permissions are scoped strictly to the six supported sites (`youtube.com`, `instagram.com`, `facebook.com`, `x.com`/`twitter.com`, `reddit.com`, `linkedin.com`).
- **Safari scope note:** On iPhone and iPad, Safari Web Extensions only apply inside Safari (not inside native third-party apps like the YouTube app). Kids Mode includes a 60-second Apple Screen Time walkthrough to hide native video apps on kids' devices.

## Running Tests Locally

```bash
# Safari Web Extension engine, ruleset, Focus Hours, and Kids Lock tests
node --test SafariExtension/tests/engine.test.mjs
```

## License

SaneBar (Safari Web Extension and universal macOS/iOS/iPadOS container app) is **source-available (100% Transparent Code)** under the **[PolyForm Shield License 1.0.0](LICENSE)**. You may inspect, audit, and build the code for personal or non-competing use; you may not use it to ship a competing product.

---

Built by Stephan Joseph at [SaneApps](https://saneapps.com) · Support: `hi@saneapps.com`
