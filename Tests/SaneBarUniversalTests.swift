import AppKit
import Foundation
import Testing

final class InMemoryKeychain: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func save(data: Data, service: String, account: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        storage["\(service):\(account)"] = data
        return true
    }

    func load(service: String, account: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return storage["\(service):\(account)"]
    }

    func delete(service: String, account: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        storage.removeValue(forKey: "\(service):\(account)")
        return true
    }
}

/// Stands in for iCloud key-value storage.
final class FakeCloudStore: CloudKeyValueStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func data(forKey key: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return storage[key]
    }

    func set(_ data: Data?, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        storage[key] = data
    }

    func synchronize() -> Bool { true }

    func settings() -> SaneBarSettings? {
        data(forKey: SaneBarSettings.storageKey).flatMap(SaneBarSettings.decode(from:))
    }

    func put(_ settings: SaneBarSettings) {
        set(try? settings.encodedJSONData(), forKey: SaneBarSettings.storageKey)
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.current = start
    }

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

@Suite("SaneBar 3.0 Universal Core Tests")
struct SaneBarUniversalTests {

    private func makeDefaults() -> UserDefaults {
        let suite = "com.sanebar.app.test.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suite)!
        ud.removePersistentDomain(forName: suite)
        return ud
    }

    @Test("Default settings match SafariExtension JS schemaVersion 1 contract across all 6 sites")
    func defaultSchemaParity() throws {
        let defaults = SaneBarSettings.default
        let data = try defaults.encodedJSONData()
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(obj["schemaVersion"] as? Int == 1)
        #expect(obj["globalEnabled"] as? Bool == true)

        let kidsLock = try #require(obj["kidsLock"] as? [String: Any])
        #expect(kidsLock["enabled"] as? Bool == false)

        let schedule = try #require(obj["focusSchedule"] as? [String: Any])
        #expect(schedule["mode"] as? String == "always")
        #expect(schedule["startHour"] as? Int == 8)
        #expect(schedule["startMinute"] as? Int == 0)
        #expect(schedule["endHour"] as? Int == 18)
        #expect(schedule["endMinute"] as? Int == 0)

        let sites = try #require(obj["sites"] as? [String: Any])
        let yt = try #require(sites["youtube"] as? [String: Any])
        #expect(yt["enabled"] as? Bool == true)
        #expect(yt["hideShorts"] as? Bool == true)
        #expect(yt["redirectShorts"] as? Bool == true)
        #expect(yt["hideHomeFeed"] as? Bool == false)
        #expect(yt["hideSidebar"] as? Bool == false)
        #expect(yt["hideEndScreens"] as? Bool == false)
        #expect(yt["hideComments"] as? Bool == false)

        let ig = try #require(sites["instagram"] as? [String: Any])
        #expect(ig["enabled"] as? Bool == true)
        #expect(ig["hideReels"] as? Bool == true)
        #expect(ig["hideExplore"] as? Bool == true)
        #expect(ig["hideSuggested"] as? Bool == false)

        let fb = try #require(sites["facebook"] as? [String: Any])
        #expect(fb["enabled"] as? Bool == true)
        #expect(fb["hideReels"] as? Bool == true)

        let xSite = try #require(sites["x"] as? [String: Any])
        #expect(xSite["enabled"] as? Bool == true)
        #expect(xSite["hideForYou"] as? Bool == true)

        let reddit = try #require(sites["reddit"] as? [String: Any])
        #expect(reddit["enabled"] as? Bool == true)
        #expect(reddit["hideHomeFeed"] as? Bool == false)

        let linkedin = try #require(sites["linkedin"] as? [String: Any])
        #expect(linkedin["enabled"] as? Bool == true)
        #expect(linkedin["hideHomeFeed"] as? Bool == false)

        let roundTripped = try #require(SaneBarSettings.decode(from: data))
        #expect(roundTripped == defaults)
        #expect(defaults.activeRuleCount == 6)
    }

    @Test("Site activeRuleCount drops to zero when site or global toggle is disabled")
    func siteActiveRuleCounts() {
        var s = SaneBarSettings.default
        #expect(s.activeRuleCount == 6)

        s.sites.reddit.hideHomeFeed = true
        s.sites.linkedin.hideHomeFeed = true
        #expect(s.activeRuleCount == 8)

        s.sites.youtube.enabled = false
        #expect(s.sites.youtube.activeRuleCount == 0)
        #expect(s.activeRuleCount == 6)

        s.globalEnabled = false
        #expect(s.activeRuleCount == 0)
    }

    @Test("FocusSchedule handles always, weekdays, weekends, equal times, and overnight wrap")
    func focusScheduleBoundaries() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!

        let tuesdayMorning = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 10, minute: 30)))
        let saturdayMorning = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 10, minute: 30)))
        let tuesdayNight = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 22, minute: 30)))

        #expect(FocusSchedule(mode: .always).isActive(at: tuesdayNight, calendar: cal) == true)

        let workHours = FocusSchedule(mode: .weekdays, startHour: 9, startMinute: 0, endHour: 17, endMinute: 0)
        #expect(workHours.isActive(at: tuesdayMorning, calendar: cal) == true)
        #expect(workHours.isActive(at: tuesdayNight, calendar: cal) == false)
        #expect(workHours.isActive(at: saturdayMorning, calendar: cal) == false)

        let weekend = FocusSchedule(mode: .weekends, startHour: 8, startMinute: 0, endHour: 20, endMinute: 0)
        #expect(weekend.isActive(at: saturdayMorning, calendar: cal) == true)
        #expect(weekend.isActive(at: tuesdayMorning, calendar: cal) == false)

        let bedtime = FocusSchedule(mode: .daily, startHour: 21, startMinute: 0, endHour: 7, endMinute: 0)
        #expect(bedtime.isActive(at: tuesdayNight, calendar: cal) == true)
        #expect(bedtime.isActive(at: tuesdayMorning, calendar: cal) == false)

        let equalTimes = FocusSchedule(mode: .daily, startHour: 8, startMinute: 0, endHour: 8, endMinute: 0)
        #expect(equalTimes.isActive(at: tuesdayMorning, calendar: cal) == true)

        #expect(FocusSchedule.formatTime(0, 5) == "12:05 AM")
        #expect(FocusSchedule.formatTime(12, 0) == "12:00 PM")
        #expect(FocusSchedule.formatTime(18, 30) == "6:30 PM")
    }

    @Test("KidsLockPINManager validates 4 digits, hashes with random salt, and clears cleanly")
    func kidsLockPINSecurity() {
        let kc = InMemoryKeychain()
        let manager = KidsLockPINManager(keychain: kc)

        #expect(manager.hasPIN == false)
        #expect(manager.setPIN("12") == false)
        #expect(manager.setPIN("abcd") == false)
        #expect(manager.setPIN("12345") == false)
        #expect(manager.setPIN("4829") == true)
        #expect(manager.hasPIN == true)

        let storedData = kc.load(service: KidsLockPINManager.service, account: KidsLockPINManager.account)
        #expect(storedData != nil)
        let storedString = String(data: storedData ?? Data(), encoding: .utf8) ?? ""
        #expect(!storedString.contains("4829"))

        #expect(manager.verifyPIN("4829") == true)
        #expect(manager.verifyPIN("0000") == false)
        #expect(manager.verifyPIN("482") == false)

        #expect(manager.clearPIN() == true)
        #expect(manager.hasPIN == false)
        #expect(manager.verifyPIN("4829") == false)
    }

    @Test("KidsLockPINManager pauses progressively after 5 wrong PINs, persists across relaunch, and resets on success")
    func kidsLockPauseAfterWrongPINs() {
        let kc = InMemoryKeychain()
        let clock = TestClock()
        let manager = KidsLockPINManager(keychain: kc, now: { clock.now })
        #expect(manager.setPIN("4829") == true)

        // First 4 wrong attempts do not pause yet
        for attempt in 1...4 {
            #expect(manager.verifyPINWithThrottle("0000") == .incorrect(failedAttempts: attempt, pauseSeconds: nil))
            #expect(manager.remainingPauseSeconds() == 0)
        }

        // 5th wrong attempt triggers a 30-second pause
        #expect(manager.verifyPINWithThrottle("0000") == .incorrect(failedAttempts: 5, pauseSeconds: 30))
        #expect(manager.remainingPauseSeconds() == 30)

        // During the pause, even the correct PIN is rejected fail-closed and wrong tries do not escalate count
        clock.advance(by: 10)
        #expect(manager.verifyPINWithThrottle("4829") == .paused(remainingSeconds: 20))
        #expect(manager.verifyPIN("4829") == false)
        #expect(manager.verifyPINWithThrottle("1111") == .paused(remainingSeconds: 20))
        #expect(manager.failedAttemptCount == 5)

        // A fresh manager instance (simulating app relaunch) still enforces the remaining pause
        let relaunched = KidsLockPINManager(keychain: kc, now: { clock.now })
        #expect(relaunched.remainingPauseSeconds() == 20)
        #expect(relaunched.verifyPIN("4829") == false)

        // After the 30s pause ends, further wrong tries escalate: 60s -> 300s -> 900s (capped)
        clock.advance(by: 20)
        #expect(manager.remainingPauseSeconds() == 0)
        #expect(manager.verifyPINWithThrottle("0000") == .incorrect(failedAttempts: 6, pauseSeconds: 60))

        clock.advance(by: 60)
        #expect(manager.verifyPINWithThrottle("0000") == .incorrect(failedAttempts: 7, pauseSeconds: 300))

        clock.advance(by: 300)
        #expect(manager.verifyPINWithThrottle("0000") == .incorrect(failedAttempts: 8, pauseSeconds: 900))

        clock.advance(by: 900)
        #expect(manager.verifyPINWithThrottle("0000") == .incorrect(failedAttempts: 9, pauseSeconds: 900))

        // Once the pause expires, the right PIN succeeds and resets failed attempts cleanly
        clock.advance(by: 900)
        #expect(manager.verifyPINWithThrottle("4829") == .verified)
        #expect(manager.failedAttemptCount == 0)
        #expect(manager.remainingPauseSeconds() == 0)
        #expect(manager.verifyPINWithThrottle("0000") == .incorrect(failedAttempts: 1, pauseSeconds: nil))
    }

    @Test("SaneBarStore enforces Kids Lock pause on unlock and PIN removal, and formats countdowns")
    @MainActor
    func storeKidsLockPauseEnforcement() {
        let defaults = makeDefaults()
        let kc = InMemoryKeychain()
        let clock = TestClock()
        let pinManager = KidsLockPINManager(keychain: kc, now: { clock.now })
        let store = SaneBarStore(defaults: defaults, useICloud: false, pinManager: pinManager)

        #expect(store.enableKidsLock(withNewPIN: "7391") == true)
        #expect(store.pinLockoutUntil == nil)

        for attempt in 1...4 {
            #expect(store.attemptUnlockKidsLock(withPIN: "1111") == .incorrect(failedAttempts: attempt, pauseSeconds: nil))
        }
        #expect(store.attemptUnlockKidsLock(withPIN: "1111") == .incorrect(failedAttempts: 5, pauseSeconds: 30))
        #expect(store.pinLockoutUntil != nil)
        #expect(store.remainingPINPauseSeconds(at: clock.now) == 30)

        // Both unlock and PIN removal are rejected while paused
        #expect(store.unlockKidsLock(withPIN: "7391") == false)
        #expect(store.removeKidsLockPIN(verifyingCurrentPIN: "7391") == false)
        #expect(store.isKidsLocked == true)

        // After 30s, the right PIN unlocks and clears lockout state
        clock.advance(by: 30)
        #expect(store.attemptUnlockKidsLock(withPIN: "7391") == .verified)
        #expect(store.isKidsLocked == false)
        #expect(store.pinLockoutUntil == nil)

        #expect(KidsLockPINManager.formatPauseDuration(1) == "1s")
        #expect(KidsLockPINManager.formatPauseDuration(29.2) == "30s")
        #expect(KidsLockPINManager.formatPauseDuration(60) == "1 minute")
        #expect(KidsLockPINManager.formatPauseDuration(125) == "2m 5s")
        #expect(KidsLockPINManager.formatPauseDuration(300) == "5 minutes")
        #expect(KidsLockPINManager.formatPauseDuration(900) == "15 minutes")
    }

    @Test("SaneBarStore enforces fail-closed Kids Lock, unlock, re-lock, and PIN removal")
    @MainActor
    func storeKidsLockLifecycle() {
        let defaults = makeDefaults()
        let kc = InMemoryKeychain()
        let store = SaneBarStore(defaults: defaults, useICloud: false, pinManager: KidsLockPINManager(keychain: kc))

        #expect(store.isKidsLocked == false)
        #expect(store.hasConfiguredPIN == false)
        #expect(store.lockWithExistingPIN() == false)
        #expect(store.mutate { $0.sites.youtube.hideComments = true } == .applied)
        #expect(store.settings.sites.youtube.hideComments == true)

        #expect(store.enableKidsLock(withNewPIN: "7391") == true)
        #expect(store.isKidsLocked == true)
        #expect(store.hasConfiguredPIN == true)

        let blocked = store.mutate { $0.sites.youtube.hideShorts = false }
        #expect(blocked == .blockedByKidsLock)
        #expect(store.settings.sites.youtube.hideShorts == true)
        #expect(store.showingUnlockPrompt == true)

        #expect(store.unlockKidsLock(withPIN: "1111") == false)
        #expect(store.isKidsLocked == true)

        #expect(store.unlockKidsLock(withPIN: "7391") == true)
        #expect(store.isKidsLocked == false)
        #expect(store.showingUnlockPrompt == false)
        #expect(store.mutate { $0.sites.youtube.hideShorts = false } == .applied)

        // Re-lock with existing PIN
        #expect(store.lockWithExistingPIN() == true)
        #expect(store.isKidsLocked == true)

        // Remove PIN requires valid current PIN
        #expect(store.removeKidsLockPIN(verifyingCurrentPIN: "0000") == false)
        #expect(store.hasConfiguredPIN == true)
        #expect(store.isKidsLocked == true)

        #expect(store.removeKidsLockPIN(verifyingCurrentPIN: "7391") == true)
        #expect(store.hasConfiguredPIN == false)
        #expect(store.isKidsLocked == false)
    }

    @Test("SafariWebExtensionHandler native bridge enforces Kids Lock and blocks popup PIN tampering")
    func nativeBridgeContract() throws {
        let defaults = makeDefaults()

        // 1. Unlocked setSettings works, but popup cannot enable Kids Lock
        var payload = SaneBarSettings.default
        payload.sites.reddit.hideHomeFeed = true
        payload.kidsLock.enabled = true // Popup tries to tamper
        let setReply = SaneBarSharedStorage.handleNativeMessage(
            ["type": "setSettings", "settings": payload.encodedDictionary()],
            defaults: defaults,
            iCloud: nil,
            isPro: true
        )
        #expect(setReply["ok"] as? Bool == true)
        let saved = SaneBarSharedStorage.load(from: defaults, iCloud: nil)
        #expect(saved.sites.reddit.hideHomeFeed == true)
        #expect(saved.kidsLock.enabled == false)

        // 2. Unknown message type fails cleanly
        let unknownReply = SaneBarSharedStorage.handleNativeMessage(["type": "bogus"], defaults: defaults, iCloud: nil)
        #expect(unknownReply["ok"] as? Bool == false)

        // 3. Malformed setSettings payload fails cleanly without wiping existing settings
        let badPayloadReply = SaneBarSharedStorage.handleNativeMessage(["type": "setSettings", "settings": "not-a-dict"], defaults: defaults, iCloud: nil)
        #expect(badPayloadReply["ok"] as? Bool == false)
        #expect(SaneBarSharedStorage.load(from: defaults, iCloud: nil).sites.reddit.hideHomeFeed == true)

        // 4. When Kids Lock is enabled, popup setSettings is rejected fail-closed
        var locked = saved
        locked.kidsLock.enabled = true
        SaneBarSharedStorage.save(locked, to: defaults, iCloud: nil)

        var attack = locked
        attack.sites.youtube.hideShorts = false
        attack.kidsLock.enabled = false
        let blockedReply = SaneBarSharedStorage.handleNativeMessage(
            ["type": "setSettings", "settings": attack.encodedDictionary()],
            defaults: defaults,
            iCloud: nil
        )
        #expect(blockedReply["ok"] as? Bool == false)
        #expect(blockedReply["locked"] as? Bool == true)
        #expect(SaneBarSharedStorage.load(from: defaults, iCloud: nil).sites.youtube.hideShorts == true)
        #expect(SaneBarSharedStorage.load(from: defaults, iCloud: nil).kidsLock.enabled == true)
    }

    @Test("The old menu-bar app's open-at-login setting is removed once, and retried if macOS refuses")
    func legacyLoginItemCleanup() {
        struct Refused: Error {}
        let suite = "com.sanebar.app.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var calls = 0

        // macOS refuses: nothing is marked done.
        #expect(LegacyLoginItemCleanup.runOnce(defaults: defaults, isRegistered: { true }, unregister: { calls += 1; throw Refused() }) == false)
        #expect(defaults.bool(forKey: LegacyLoginItemCleanup.doneKey) == false)

        // Next launch it works, and is then never asked again.
        #expect(LegacyLoginItemCleanup.runOnce(defaults: defaults, isRegistered: { true }, unregister: { calls += 1 }) == true)
        #expect(LegacyLoginItemCleanup.runOnce(defaults: defaults, isRegistered: { true }, unregister: { calls += 1 }) == false)
        #expect(calls == 2)

        // A Mac that never had the old setting: nothing to remove, marked done without a system call.
        let clean = UserDefaults(suiteName: suite + ".clean")!
        defer { clean.removePersistentDomain(forName: suite + ".clean") }
        #expect(LegacyLoginItemCleanup.runOnce(defaults: clean, isRegistered: { false }, unregister: { calls += 1 }) == false)
        #expect(clean.bool(forKey: LegacyLoginItemCleanup.doneKey) == true)
        #expect(calls == 2)
    }

    @Test("One bundle ID serves every platform")
    func bundleIdentifiers() {
        #expect(SaneBarSharedStorage.appBundleID == "com.sanebar.app")
        #expect(SaneBarSharedStorage.extensionBundleID == SaneBarSharedStorage.appBundleID + ".SafariExtension")
        #expect(SaneBarSettings.appGroupID == "group." + SaneBarSharedStorage.appBundleID)
    }

    @Test("iCloud build flag reads YES/NO text from the Info file and defaults to off")
    func iCloudBuildFlag() {
        #expect(SaneBarSharedStorage.infoFlagEnabled("YES") == true)
        #expect(SaneBarSharedStorage.infoFlagEnabled("true") == true)
        #expect(SaneBarSharedStorage.infoFlagEnabled(true) == true)
        #expect(SaneBarSharedStorage.infoFlagEnabled("NO") == false)
        #expect(SaneBarSharedStorage.infoFlagEnabled("$(SANEBAR_ICLOUD_ENABLED)") == false)
        #expect(SaneBarSharedStorage.infoFlagEnabled(nil) == false)
    }

    @Test("Kids Lock stays on its own device: the iCloud copy never carries it and it is never taken from iCloud")
    func kidsLockNeverTravelsThroughICloud() {
        let defaults = makeDefaults()
        let cloud = FakeCloudStore()

        // A locked device sends its switches to iCloud without the lock.
        var locked = SaneBarSettings(updatedAt: 100)
        locked.kidsLock.enabled = true
        locked.sites.reddit.hideHomeFeed = true
        SaneBarSharedStorage.save(locked, to: defaults, iCloud: cloud)
        #expect(cloud.settings()?.kidsLock.enabled == false)
        #expect(cloud.settings()?.sites.reddit.hideHomeFeed == true)
        #expect(SaneBarSharedStorage.load(from: defaults, iCloud: nil).kidsLock.enabled == true)

        // A second device with no PIN takes the switches from iCloud but is not locked,
        // even if the iCloud copy claims to be locked.
        var tampered = locked
        tampered.updatedAt = 200
        cloud.put(tampered)
        let secondDevice = makeDefaults()
        let fresh = SaneBarSharedStorage.load(from: secondDevice, iCloud: cloud)
        #expect(fresh.sites.reddit.hideHomeFeed == true)
        #expect(fresh.kidsLock.enabled == false)

        var unlockedLocal = SaneBarSettings(updatedAt: 150)
        SaneBarSharedStorage.save(unlockedLocal, to: secondDevice, iCloud: nil)
        let merged = SaneBarSharedStorage.load(from: secondDevice, iCloud: cloud)
        #expect(merged.updatedAt == 200)
        #expect(merged.kidsLock.enabled == false)
        unlockedLocal.updatedAt = 300
        SaneBarSharedStorage.save(unlockedLocal, to: secondDevice, iCloud: nil)
        #expect(SaneBarSharedStorage.load(from: secondDevice, iCloud: cloud).updatedAt == 300)
    }

    @Test("A locked device ignores newer iCloud changes until a parent unlocks it")
    @MainActor
    func lockedDeviceIgnoresICloud() {
        let defaults = makeDefaults()
        let cloud = FakeCloudStore()
        let kc = InMemoryKeychain()
        let store = SaneBarStore(defaults: defaults, useICloud: false, cloudStore: cloud, pinManager: KidsLockPINManager(keychain: kc))
        #expect(store.isCloudSyncOn == true)
        #expect(store.settings.sites.youtube.hideShorts == true)
        #expect(store.enableKidsLock(withNewPIN: "7391") == true)

        // Another device on the same iCloud account switches Shorts back on, later.
        var loosened = store.settings
        loosened.kidsLock.enabled = false
        loosened.sites.youtube.hideShorts = false
        loosened.updatedAt = store.settings.updatedAt + 1_000
        cloud.put(loosened)

        store.reloadFromStorage()
        #expect(store.isKidsLocked == true)
        #expect(store.settings.sites.youtube.hideShorts == true)
        #expect(SaneBarSharedStorage.load(from: defaults, iCloud: nil).sites.youtube.hideShorts == true)

        // After the parent unlocks, the newer iCloud copy is taken and written where the
        // Safari extension reads it.
        #expect(store.unlockKidsLock(withPIN: "7391") == true)
        cloud.put({ var later = loosened; later.updatedAt = Date().timeIntervalSince1970 + 1_000; return later }())
        store.reloadFromStorage()
        #expect(store.settings.sites.youtube.hideShorts == false)
        #expect(store.isKidsLocked == false)
        #expect(SaneBarSharedStorage.load(from: defaults, iCloud: nil).sites.youtube.hideShorts == false)
    }

    @Test("With sync off the store reports it and records no sync time")
    @MainActor
    func syncOffIsReportedHonestly() {
        let store = SaneBarStore(defaults: makeDefaults(), useICloud: false, pinManager: KidsLockPINManager(keychain: InMemoryKeychain()))
        #expect(store.isCloudSyncOn == false)
        #expect(store.mutate { $0.sites.reddit.hideHomeFeed = true } == .applied)
        store.syncNow()
        #expect(store.lastSyncedAt == nil)
    }

    @Test("Setup guide sees the extension as on when Safari cannot answer but the extension just reported in")
    @MainActor
    func extensionReportCoversSafariQueryFailure() throws {
        let report = FileManager.default.temporaryDirectory.appendingPathComponent("sanebar-report-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: report) }
        let store = SaneBarStore(defaults: makeDefaults(), extensionReportFile: report, useICloud: false,
                                 pinManager: KidsLockPINManager(keychain: InMemoryKeychain()))

        store.applySafariExtensionQuery(nil)
        #expect(store.safariExtensionState == .unknown)

        // The extension messages the app, which Safari lets it do only while SaneBar is switched on.
        SaneBarSharedStorage.recordExtensionReport(at: report)
        store.applySafariExtensionQuery(nil)
        #expect(store.safariExtensionState == .enabled)

        // Safari says off: the report stops counting, and a later failed query keeps the off answer.
        store.applySafariExtensionQuery(false)
        #expect(store.safariExtensionState == .disabled)
        store.applySafariExtensionQuery(nil)
        #expect(store.safariExtensionState == .disabled)
    }

    @Test("The header says Active only when the Safari extension is known to be on", arguments: [
        (SafariExtensionState.enabled, true, false, "Status: Active"),
        (.disabled, true, false, "Status: Off"),
        (.unknown, true, false, "Check Safari settings"),
        (.enabled, false, false, "Status: Paused"),
        (.disabled, false, false, "Status: Off"),
        (.unknown, false, false, "Status: Paused"),
        (.enabled, true, true, "Status: PIN Locked"),
        (.disabled, true, true, "Status: Off"),
        (.unknown, true, true, "Status: PIN Locked"),
    ])
    func headerStatusFollowsTheExtension(state: SafariExtensionState, on: Bool, locked: Bool, label: String) {
        #expect(ProtectionStatus(extensionState: state, globalEnabled: on, kidsLocked: locked).label == label)
    }

    @Test("The store's header status follows Safari's answer: can't tell yet, on, then off")
    @MainActor
    func storeStatusFollowsSafari() {
        let store = SaneBarStore(defaults: makeDefaults(), extensionReportFile: nil, useICloud: false,
                                 pinManager: KidsLockPINManager(keychain: InMemoryKeychain()))
        store.applySafariExtensionQuery(nil)
        #expect(store.protectionStatus == .checkSafari)
        store.applySafariExtensionQuery(true)
        #expect(store.protectionStatus == .active)
        store.applySafariExtensionQuery(false)
        #expect(store.protectionStatus == .extensionOff)
    }

    @Test("An old report does not keep a switched-off extension looking on; Safari's last answer stands")
    @MainActor
    func staleExtensionReportIsIgnored() throws {
        let report = FileManager.default.temporaryDirectory.appendingPathComponent("sanebar-report-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: report) }
        let store = SaneBarStore(defaults: makeDefaults(), extensionReportFile: report, useICloud: false,
                                 pinManager: KidsLockPINManager(keychain: InMemoryKeychain()))
        SaneBarSharedStorage.recordExtensionReport(at: report)
        let later = Date().addingTimeInterval(SaneBarSharedStorage.extensionReportLifetime + 1)

        store.applySafariExtensionQuery(nil, now: later)
        #expect(store.safariExtensionState == .unknown)

        store.applySafariExtensionQuery(true, now: later)
        store.applySafariExtensionQuery(nil, now: later)
        #expect(store.safariExtensionState == .enabled)
    }

    @Test("Corrupted stored JSON falls back cleanly to SaneBarSettings.default")
    func corruptedStorageRecovery() {
        let defaults = makeDefaults()
        defaults.set(Data("{{{corrupt json".utf8), forKey: SaneBarSettings.storageKey)
        let loaded = SaneBarSharedStorage.load(from: defaults, iCloud: nil)
        #expect(loaded == SaneBarSettings.default)
    }

    @Test("Native bridge accepts popup setSettings payload even when updatedAt is omitted by JS")
    func nativeBridgeAcceptsPopupPayloadWithoutUpdatedAt() {
        let defaults = makeDefaults()
        var jsShaped = SaneBarSettings.default.encodedDictionary()
        jsShaped.removeValue(forKey: "updatedAt")
        if var sites = jsShaped["sites"] as? [String: Any],
           var reddit = sites["reddit"] as? [String: Any] {
            reddit["hideHomeFeed"] = true
            sites["reddit"] = reddit
            jsShaped["sites"] = sites
        }
        let reply = SaneBarSharedStorage.handleNativeMessage(
            ["type": "setSettings", "settings": jsShaped],
            defaults: defaults,
            iCloud: nil,
            isPro: true
        )
        #expect(reply["ok"] as? Bool == true)
        #expect(SaneBarSharedStorage.load(from: defaults, iCloud: nil).sites.reddit.hideHomeFeed == true)
    }

    @Test("Without Pro the popup switches no Pro rule on, and rules already on stay on until switched off")
    func popupNeedsProForProRules() throws {
        let rulesFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SafariExtension/Resources/rules.json")
        let ruleset = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: rulesFile)) as? [String: Any])
        let sites = try #require(ruleset["sites"] as? [String: [String: Any]])

        func settings(_ site: String, _ rule: String, on: Bool) throws -> SaneBarSettings {
            var all = SaneBarSettings.default.encodedDictionary()
            var values = try #require(all["sites"] as? [String: [String: Any]])
            values[site]?[rule] = on
            all["sites"] = values
            return try #require(SaneBarSettings.decode(from: all))
        }

        let defaults = makeDefaults()
        var proRules = 0
        for (site, definition) in sites {
            for (rule, entry) in try #require(definition["rules"] as? [String: [String: Any]]) {
                let needsPro = entry["pro"] as? Bool ?? false
                if needsPro { proRules += 1 }
                for isPro in [false, true] {
                    for wasOn in [false, true] {
                        for turnOn in [false, true] {
                            let before = try settings(site, rule, on: wasOn)
                            let wanted = try settings(site, rule, on: turnOn)
                            SaneBarSharedStorage.save(before, to: defaults)
                            let reply = SaneBarSharedStorage.handleNativeMessage(
                                ["type": "setSettings", "settings": wanted.encodedDictionary()],
                                defaults: defaults, isPro: isPro
                            )
                            let refused = needsPro && !isPro && turnOn && !wasOn
                            #expect(reply["ok"] as? Bool == !refused, "\(site).\(rule) pro=\(isPro) \(wasOn)->\(turnOn)")
                            #expect(SaneBarSharedStorage.load(from: defaults).sites == (refused ? before : wanted).sites)
                        }
                    }
                }
            }
        }
        #expect(proRules == 7)
    }

    @Test("The popup learns whether Pro is unlocked and can never change the schedule")
    func popupSeesProAndKeepsSchedule() {
        let defaults = makeDefaults()
        for isPro in [false, true] {
            let reply = SaneBarSharedStorage.handleNativeMessage(["type": "getSettings"], defaults: defaults, isPro: isPro)
            #expect(reply["isPro"] as? Bool == isPro)
        }
        var payload = SaneBarSettings.default
        payload.focusSchedule.mode = .weekdays
        _ = SaneBarSharedStorage.handleNativeMessage(
            ["type": "setSettings", "settings": payload.encodedDictionary()], defaults: defaults, isPro: true
        )
        #expect(SaneBarSharedStorage.load(from: defaults).focusSchedule.mode == .always)
    }

    @Test("App toggle reaches the extension handler through the shared file even when the defaults suites differ")
    @MainActor
    func appToggleReachesExtensionAcrossSeparateDefaults() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("sanebar-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }

        // App side: its own defaults instance.
        let appStore = SaneBarStore(
            defaults: makeDefaults(), settingsFile: file, useICloud: false,
            pinManager: KidsLockPINManager(keychain: InMemoryKeychain())
        )
        appStore.mutate { $0.sites.reddit.hideHomeFeed = true }

        // Extension side: a different, empty defaults instance, as when cfprefsd keeps suites apart.
        let reply = SaneBarSharedStorage.handleNativeMessage(
            ["type": "getSettings"], defaults: makeDefaults(), iCloud: nil, fileURL: file
        )
        let raw = try #require(reply["settings"] as? [String: Any])
        let seen = try #require(SaneBarSettings.decode(from: raw))
        #expect(seen.sites.reddit.hideHomeFeed == true)

        // Reverse: popup toggle (setSettings) reaches the app through the same file.
        var popup = seen
        popup.sites.reddit.hideHomeFeed = false
        _ = SaneBarSharedStorage.handleNativeMessage(
            ["type": "setSettings", "settings": popup.encodedDictionary()],
            defaults: makeDefaults(), iCloud: nil, fileURL: file
        )
        let appSide = SaneBarSharedStorage.load(from: makeDefaults(), iCloud: nil, fileURL: file)
        #expect(appSide.sites.reddit.hideHomeFeed == false)
    }

    @Test("Onboarding steps run welcome, sites, turn on, privacy, all set and navigation stops at the ends")
    func onboardingStepOrder() {
        #expect(OnboardingStep.allCases == [.welcome, .sites, .turnOn, .privacy, .allSet])
        #expect(OnboardingStep.welcome.previous == nil)
        #expect(OnboardingStep.welcome.next == .sites)
        #expect(OnboardingStep.allSet.next == nil)
        #expect(OnboardingStep.allSet.isLast)
        #expect(OnboardingSite.all.map(\.name) == ["YouTube", "Instagram", "Facebook", "X", "Reddit", "LinkedIn"])
    }

    @Test("Onboarding shows once, can be forced, and never mentions iCloud")
    func onboardingShowsOnce() {
        let defaults = makeDefaults()
        #expect(OnboardingProgress.shouldShow(defaults: defaults) == true)
        OnboardingProgress.markCompleted(defaults: defaults)
        #expect(OnboardingProgress.shouldShow(defaults: defaults) == false)
        var forced = OnboardingLaunchOptions()
        forced.forceShow = true
        #expect(OnboardingProgress.shouldShow(defaults: defaults, options: forced) == true)
        let copy = OnboardingSite.all.map { $0.name + $0.hides }.joined()
        #expect(!copy.lowercased().contains("icloud"))
    }

    @Test("Onboarding launch arguments force the guide, pick a step, and fake the extension state")
    func onboardingLaunchArguments() {
        let none = OnboardingLaunchOptions(arguments: ["SaneBar"])
        #expect(none == OnboardingLaunchOptions())
        let forced = OnboardingLaunchOptions(arguments: ["SaneBar", "-SANEBAR_FORCE_ONBOARDING", "1"])
        #expect(forced.forceShow && forced.startStep == .welcome && !forced.fakeExtensionEnabled)
        let step = OnboardingLaunchOptions(arguments: ["SaneBar", "-SANEBAR_ONBOARDING_STEP", "4", "-SANEBAR_FAKE_EXTENSION_ENABLED", "1"])
        #expect(step.forceShow && step.startStep == .allSet && step.fakeExtensionEnabled)
        let bad = OnboardingLaunchOptions(arguments: ["SaneBar", "-SANEBAR_ONBOARDING_STEP", "99"])
        #expect(bad.startStep == .welcome && !bad.forceShow)
    }

    @Test("The debug Safari-query switch reads on, off and no answer, and the store settles on each")
    @MainActor
    func fakeSafariQueryDrivesTheStore() {
        #expect(FakeSafariQuery(arguments: ["SaneBar"]) == nil)
        #expect(FakeSafariQuery(arguments: ["SaneBar", FakeSafariQuery.argument]) == nil)
        #expect(FakeSafariQuery(arguments: ["SaneBar", FakeSafariQuery.argument, "maybe"]) == nil)
        #expect(FakeSafariQuery(arguments: ["SaneBar", FakeSafariQuery.argument, "ON"])?.answer == true)
        #expect(FakeSafariQuery(arguments: ["SaneBar", FakeSafariQuery.argument, "off"])?.answer == false)
        let noAnswer = FakeSafariQuery(arguments: ["SaneBar", FakeSafariQuery.argument, "none"])
        #expect(noAnswer == .noAnswer && noAnswer?.answer == nil)

        // What the guide's last page then shows: Safari's "on" celebrates, and a no-answer run
        // celebrates once the extension has reported in, which is what the app window shows.
        let report = FileManager.default.temporaryDirectory.appendingPathComponent("sanebar-report-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: report) }
        let store = SaneBarStore(defaults: makeDefaults(), extensionReportFile: report, useICloud: false,
                                 pinManager: KidsLockPINManager(keychain: InMemoryKeychain()))
        store.applySafariExtensionQuery(FakeSafariQuery.noAnswer.answer)
        #expect(store.safariExtensionState == .unknown)
        SaneBarSharedStorage.recordExtensionReport(at: report)
        store.applySafariExtensionQuery(FakeSafariQuery.noAnswer.answer)
        #expect(store.safariExtensionState == .enabled)
        store.applySafariExtensionQuery(FakeSafariQuery.on.answer)
        #expect(store.safariExtensionState == .enabled)
    }
}

/// Stands in for an open sheet, so the test puts nothing on screen.
@MainActor
private final class OpenSheet: NSWindow {
    override var isSheet: Bool { true }
}

@MainActor
struct QuitWhileSheetOpenTests {
    @Test("Quit works while a sheet or question is open, even after macOS blocks it again")
    func sheetDoesNotBlockQuit() {
        QuitWhileSheetOpen.shared.install()
        let sheet = OpenSheet()
        for _ in 1 ... 2 {
            sheet.preventsApplicationTerminationWhenModal = true
            NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: sheet)
            #expect(!sheet.preventsApplicationTerminationWhenModal)
        }
    }

    @Test("Ordinary windows are left alone")
    func ordinaryWindowIsLeftAlone() {
        QuitWhileSheetOpen.shared.install()
        let window = NSWindow()
        window.preventsApplicationTerminationWhenModal = true
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        #expect(window.preventsApplicationTerminationWhenModal)
    }
}
