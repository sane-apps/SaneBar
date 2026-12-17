This folder is for SaneBar's Setapp build (Setapp app 1848).

SaneBar 3 ships two ways: the App Store (bundle ID `com.sanebar.app`, one
purchase for Mac, iPhone and iPad) and Setapp. The Setapp build is a separate
pair of targets, `SaneBarSetapp` and `SaneBarSafariExtensionSetapp`, with the
`SaneBarSetapp` scheme and the `Release-Setapp` configuration. It:

- uses bundle ID `com.sanebar.app-setapp` and
  `com.sanebar.app-setapp.SafariExtension`. Setapp listing 1848 has always
  had that app ID, so SaneBar 3 reaches people who already have SaneBar from
  Setapp as an ordinary update;
- compiles with the `SETAPP` flag and links the Setapp framework (Swift
  Package, 5.6.0). The App Store targets never link it;
- shares settings between app and extension through the team-prefixed app
  group `M78L6FXD48.com.sanebar.app-setapp`, so it needs no provisioning
  profile (no keychain access groups, no iCloud);
- names no price or purchase; Setapp handles payment;
- reports a Setapp usage event when the main window opens, comes back to the
  front or switches tab, and lets Setapp show release notes after an update.

Files here:

- `setappPublicKey.pem`: Setapp's public key for app 1848 (a public key,
  safe to publish). The Setapp target copies it into the app's Resources so the
  Setapp framework can check the membership.

Build, sign, notarize and check the archive (maintainer only; needs the Developer ID key):

```bash
./Scripts/SaneMaster.rb setapp_package --project "$(pwd)" --app-name SaneBar --scheme SaneBarSetapp --version 3.0.1
```

Setapp release notes are public customer copy. Keep review-team context in
the private review comments. Never submit for review or release without the
owner's say-so.
