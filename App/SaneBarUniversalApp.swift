import SwiftUI

@main
struct SaneBarUniversalApp: App {
    @State private var store = SaneBarStore()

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
