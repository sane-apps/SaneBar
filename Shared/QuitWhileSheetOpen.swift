#if os(macOS)
import AppKit

/// macOS refuses Quit while a sheet is open unless the sheet says otherwise, so Command-Q did nothing there.
@MainActor
final class QuitWhileSheetOpen: NSObject {
    static let shared = QuitWhileSheetOpen()

    func install() {
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidUpdate(_:)),
            name: NSWindow.didUpdateNotification,
            object: nil
        )
    }

    // Clearing this once as the sheet opens is not enough: macOS switches it back on
    // a couple of seconds later for a confirmation question.
    @objc private func windowDidUpdate(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window.isSheet, window.preventsApplicationTerminationWhenModal else { return }
        window.preventsApplicationTerminationWhenModal = false
    }
}
#endif
