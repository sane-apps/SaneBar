import SwiftUI
#if os(macOS)
import ServiceManagement
#endif

@main
struct SaneBarUniversalApp: App {
    @State private var store = SaneBarStore()
    @State private var entitlementManager = SaneBarEntitlementManager()

    init() {
        #if os(macOS)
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
            ContentView(store: store, entitlementManager: entitlementManager)
                #if os(macOS)
                .frame(minWidth: 560, idealWidth: 680, minHeight: 620, idealHeight: 760)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 680, height: 760)
        .commands {
            CommandGroup(replacing: .help) {
                #if !SETAPP
                Button("Rate SaneBar on the App Store…") {
                    if let url = URL(string: "https://apps.apple.com/app/id6759464256?action=write-review") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Divider()
                #endif
                Link("Guides & Help", destination: URL(string: "https://sanebar.com/articles.html")!)
                Link("Email Support", destination: URL(string: "mailto:hi@saneapps.com")!)
            }
        }
        #endif
    }
}
