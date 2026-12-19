import SwiftUI
#if os(macOS)
import ServiceManagement
#endif

@main
struct SaneBarUniversalApp: App {
    @State private var store = SaneBarStore()

    init() {
        #if os(macOS)
        // The retired menu-bar app shared this bundle ID and could open itself at login.
        // macOS keeps that setting by bundle ID, so remove it once: this app has nothing to do at login.
        LegacyLoginItemCleanup.runOnce(
            defaults: .standard,
            isRegistered: { SMAppService.mainApp.status == .enabled },
            unregister: { try SMAppService.mainApp.unregister() }
        )
        QuitWhileSheetOpen.shared.install()
        #endif
    }

    var body: some Scene {
        WindowGroup("SaneBar") {
            ContentView(store: store)
                #if os(macOS)
                .frame(minWidth: 560, idealWidth: 680, minHeight: 620, idealHeight: 760)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 680, height: 760)
        #endif
    }
}
