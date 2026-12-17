import Foundation

#if SETAPP
import Setapp
#endif

/// The Setapp build's hooks into the Setapp framework. Every body is empty unless the target
/// compiles with the SETAPP flag (the SaneBarSetapp target only), so the App Store builds are unchanged.
@MainActor
enum SetappIntegration {
    #if SETAPP
    private static var releaseNotesChecked = false
    #endif

    /// The main window holds all of SaneBar's settings, so opening it is the use Setapp counts.
    /// The first time per launch it also lets Setapp show this version's release notes.
    static func mainWindowOpened() {
        #if SETAPP
        SetappManager.shared.reportUsageEvent(.userInteraction)
        if !releaseNotesChecked {
            releaseNotesChecked = true
            SetappManager.shared.showReleaseNotesWindowIfNeeded()
        }
        #endif
    }

    /// The person came back to SaneBar's window or switched to another settings tab.
    static func settingsUsed() {
        #if SETAPP
        SetappManager.shared.reportUsageEvent(.userInteraction)
        #endif
    }
}
