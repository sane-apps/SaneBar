# SaneBar Agent Instructions

This repository is public. Keep agent instructions public-safe and do not commit local handoffs, private memory, generated agent state, local machine paths, support transcripts, or release secrets.

## What SaneBar Is

- SaneBar (version 3 and later, branch `main`) is the Safari extension that hides YouTube Shorts, Instagram and Facebook Reels, X "For you", and the Reddit and LinkedIn home feeds in Safari on Mac, iPhone and iPad. One $4.99 universal App Store purchase. When anyone says "SaneBar", this is the product.
- The old macOS menu bar icon manager (v2.1.91 and earlier) is retired, closed and gone. Never build, install, launch, test, fix, market or support it, and never check out `legacy-menubar` or `v2.1.91-menubar` to work on it. Do not run `Scripts/uninstall_sanebar.sh` (written for the old app).

## Source Of Truth

- Product behavior and setup: `README.md`
- Development workflow: `DEVELOPMENT.md`
- Architecture and known fragilities: `ARCHITECTURE.md`
- Privacy and security claims: `PRIVACY.md`, `SECURITY.md`
- Release history: `CHANGELOG.md`

## Workflow

- Prefer the project wrappers in `Scripts/SaneMaster.rb` for build, test, launch, and QA workflows.
- Releases are signed and published by the repo owner. Pull requests must never touch `docs/appcast.xml`, `docs/_redirects`, or release artifacts.
- Before claiming a change works, build it, and runtime-verify any customer-facing surface you touched.
- Visual-only SaneBar fixes still require a screenshot of the changed UI before claiming done.
- Settings and right-click menu items must be ordered from the customer's most likely/common need to the least likely/most advanced need.
- Settings text, helper text, highlights, badges, status messages, and subsection text must stay bright white, high contrast, and at least `13pt`.
- Settings sections should use plain language, balanced spacing, and visual symmetry.

## Public Repo Hygiene

- Do not track `.build-logs`, `DerivedData`, `.claude`, `.agent`, `.gemini`, `SESSION_HANDOFF.md`, generated outputs, or local screenshots.
- Keep dependency versions reproducible. Do not track internal packages from a moving branch when a revision or tag is available.
- SaneBar 3 (the Safari feed blocker on `main`) is source-available under the PolyForm Shield License 1.0.0. Say "100% Transparent Code" or name the licence; do not call it open source. The retired menu-bar app (branch `legacy-menubar`, tag `v2.1.91-menubar`) stays MIT.
