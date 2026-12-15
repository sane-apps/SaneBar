# SaneBar Scripts

Canonical checked-in path is `Scripts/` with a capital `S`. Use `./Scripts/...`
in repo docs and commands; lowercase may work on default macOS volumes but is
not portable.

## Everyday Commands

These work for everyone on a fresh clone (no private infrastructure needed):

```bash
./Scripts/SaneMaster.rb verify     # Build + unit tests
./Scripts/SaneMaster.rb test_mode  # Kill -> Build -> Launch -> Logs
./Scripts/SaneMaster.rb launch    # Build and run
./Scripts/SaneMaster.rb build     # Build only
./Scripts/SaneMaster.rb test      # Tests only
```

`SaneMaster.rb` delegates to private SaneApps infrastructure when it exists
(maintainers only) and otherwise falls back to `SaneMaster_standalone.rb`,
which wraps plain `xcodebuild`. Only the verbs above exist in standalone mode.

After launch, turn the extension on in Safari > Settings > Extensions (a
person must do this tick).

## Project-Specific Scripts

| Script | Purpose |
|--------|---------|
| `SaneMaster.rb` | Build/test/launch dispatcher: uses private SaneApps infra when available, falls back to standalone mode |
| `SaneMaster_standalone.rb` | Minimal standalone build/test helper (plain `xcodebuild`) for contributors |
| `uninstall_sanebar.sh` | Old uninstall script written for the retired menu bar app (v2.1.91). Do not run it: it resets macOS privacy permissions |
| `customer_ui_action_sweep.rb` | Presses every customer control in `Tests/CustomerUIActions.yml` on the maintainer's Mac and writes a receipt |

The retired menu bar app's QA harness is only in git history; it does not apply to SaneBar 3.
