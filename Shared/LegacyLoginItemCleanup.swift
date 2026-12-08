import Foundation

/// Removes the "open at login" setting left by the retired menu-bar app.
///
/// That app used the same bundle ID (up to version 2.1.91) and could register itself to open at login.
/// macOS keeps the setting by bundle ID, so this app would inherit it and open at every login for no reason.
/// The system calls are passed in so the rule can be tested without touching the real setting.
public enum LegacyLoginItemCleanup {
    public static let doneKey = "legacyLoginItemCleanupDone"

    /// Runs once per install. Returns true when it removed a registration.
    /// If macOS refuses, nothing is marked done and the next launch tries again.
    @discardableResult
    public static func runOnce(
        defaults: UserDefaults,
        isRegistered: () -> Bool,
        unregister: () throws -> Void
    ) -> Bool {
        guard !defaults.bool(forKey: doneKey) else { return false }
        var removed = false
        if isRegistered() {
            do {
                try unregister()
                removed = true
            } catch {
                return false
            }
        }
        defaults.set(true, forKey: doneKey)
        return removed
    }
}
