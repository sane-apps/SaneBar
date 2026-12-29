import StoreKitTest
import XCTest

/// Walks the real app from Basic to Pro and back, buying through the paywall with Apple's local StoreKit test
/// service and SaneBar/SaneBarProducts.storekit. No App Store account and no money are involved.
/// Run on its own: xcodebuild test -scheme SaneBarProUITests (Mac) or SaneBarProUITestsiOS (iPhone and iPad).
/// Every screen is attached to the result bundle; look at them before a release.
@MainActor
final class ProPurchaseUITests: XCTestCase {
    private let product = "com.sanebar.app.pro"
    private let price = "$14.99"
    private var app: XCUIApplication!

    /// Accessibility ID on iPhone and iPad, words on Mac.
    private struct Switch {
        let id: String
        let words: String
    }

    private let proSwitches = [
        Switch(id: "rule.youtube.hideHomeFeed", words: "Hide Home feed"),
        Switch(id: "rule.youtube.hideSidebar", words: "Hide sidebar recommendations"),
        Switch(id: "rule.youtube.hideEndScreens", words: "Hide end screens"),
        Switch(id: "rule.youtube.hideComments", words: "Hide comments"),
        Switch(id: "rule.instagram.hideSuggested", words: "Hide suggested posts"),
        Switch(id: "reddit.hideHomeFeed", words: "Hide Reddit home feed"),
        Switch(id: "linkedin.hideHomeFeed", words: "Hide LinkedIn home feed"),
    ]
    private let freeSwitch = Switch(id: "rule.youtube.hideShorts", words: "Hide Shorts")

    func testBasicThenBuyThenRefund() throws {
        continueAfterFailure = false
        let session = try SKTestSession(configurationFileNamed: "SaneBarProducts")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true

        app = XCUIApplication()
        app.launch()
        closeGuide()

        // Basic
        openTab("Sites")
        XCTAssertTrue(app.staticTexts["PRO"].firstMatch.waitForExistence(timeout: 10), "Basic must show PRO badges")
        shot("basic-1-sites")
        flipBothWays(freeSwitch)
        var leftOn: Set<String> = []
        for item in proSwitches {
            // A Pro switch saved as on (from an earlier Pro test on this device) stays on in Basic, and can be turned off.
            if isOn(find(item)) {
                leftOn.insert(item.id)
                set(item, on: false)
            }
            click(find(item))
            expectPaywall(for: item.words)
            if item.words == proSwitches[0].words { shot("basic-2-paywall") }
            closePaywall()
            XCTAssertFalse(isOn(find(item)), "\(item.words) must stay off in Basic")
        }
        shot("basic-3-pro-switches")
        for mode in ["Daily", "Weekdays", "Weekends"] {
            tapSchedule(mode)
            expectPaywall(for: mode)
            closePaywall()
        }
        tapSchedule("Always On")
        XCTAssertFalse(paywallTitle.waitForExistence(timeout: 2), "Always On is free")
        openTab("Kids Lock")
        shot("basic-4-kids-lock")
        XCTAssertFalse(app.buttons["Set 4-Digit Kids Lock PIN"].exists)
        app.buttons["Upgrade to Pro to Use Kids Lock"].firstMatch.tapOrClick()
        expectPaywall(for: "Kids Lock")
        scrollPaywallToEnd()
        XCTAssertTrue(app.buttons["Restore Purchases"].firstMatch.exists)
        shot("basic-5-paywall-end")

        // Buy through the paywall
        app.buttons["Upgrade for \(price)"].firstMatch.tapOrClick()
        XCTAssertTrue(paywallTitle.waitForNonExistence(timeout: 20), "the paywall closes after the purchase")
        XCTAssertEqual(session.allTransactions().map(\.productIdentifier), [product])
        XCTAssertFalse(app.buttons["Upgrade to Pro to Use Kids Lock"].exists)
        shot("pro-1-kids-lock")
        openTab("Sites")
        XCTAssertFalse(app.staticTexts["PRO"].firstMatch.exists, "Pro shows no PRO badges")
        for item in proSwitches {
            flipBothWays(item)
            if leftOn.contains(item.id) { set(item, on: true) }
        }
        shot("pro-2-sites")
        tapSchedule("Daily")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Every day,' OR value BEGINSWITH 'Every day,'")).firstMatch.waitForExistence(timeout: 5))
        shot("pro-3-schedule")
        tapSchedule("Always On")

        // A relaunch keeps Pro
        app.terminate()
        app.launch()
        closeGuide()
        openTab("Kids Lock")
        XCTAssertFalse(app.buttons["Upgrade to Pro to Use Kids Lock"].waitForExistence(timeout: 5), "Pro survives a relaunch")
        openTab("Setup")
        shot("pro-4-setup")

        // A refund takes Pro away while the app is open
        let bought = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: UInt(bought.identifier))
        openTab("Kids Lock")
        XCTAssertTrue(app.buttons["Upgrade to Pro to Use Kids Lock"].firstMatch.waitForExistence(timeout: 30), "a refund returns the app to Basic")
        shot("refund-1-kids-lock")
        session.clearTransactions()
    }

    // MARK: - Steps

    private var isPad: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad
        #else
        return false
        #endif
    }

    private var paywallTitle: XCUIElement { app.staticTexts["Upgrade to SaneBar Pro"].firstMatch }

    private func shot(_ name: String) {
        #if os(iOS)
        let picture = XCUIScreen.main.screenshot()
        #else
        let picture = app.windows.firstMatch.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: picture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func closeGuide() {
        let skip = app.buttons["onboarding.skip"].firstMatch
        if skip.waitForExistence(timeout: 8) { skip.tapOrClick() }
        XCTAssertTrue(skip.waitForNonExistence(timeout: 5))
    }

    private func openTab(_ name: String) {
        let id = ["Sites": "sidebar.site.youtube", "Kids Lock": "sidebar.kidsLock", "Setup": "sidebar.setup"][name]!
        let button = isPad ? app.buttons[id].firstMatch : app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "tab \(name)")
        button.tapOrClick()
        sleep(1)
    }

    private func tapSchedule(_ mode: String) {
        openTab("Sites")
        let button = app.buttons[mode].firstMatch
        bringIntoView(button)
        button.tapOrClick()
    }

    private func find(_ item: Switch) -> XCUIElement {
        #if os(iOS)
        var id = item.id
        if !id.hasPrefix("rule.") {
            let site = String(id.prefix { $0 != "." })
            id = isPad ? "rule.\(id)" : "site.\(site).toggle"
        } else if !isPad {
            // iPhone: a site's switches show once its row is open.
            let site = id.split(separator: ".")[1]
            if !app.descendants(matching: .any)[id].firstMatch.exists {
                let row = app.buttons["site.\(site).row"].firstMatch
                bringIntoView(row)
                row.tap()
            }
        }
        let control = app.switches[id].firstMatch
        #else
        let words = NSPredicate(format: "label BEGINSWITH %@", item.words)
        let control = app.checkBoxes.matching(words).firstMatch
        #endif
        XCTAssertTrue(control.waitForExistence(timeout: 8), "\(item.words) is on the page")
        bringIntoView(control)
        return control
    }

    private func isOn(_ control: XCUIElement) -> Bool {
        if let number = control.value as? NSNumber { return number.boolValue }
        return ["1", "true", "on"].contains(String(describing: control.value ?? "").lowercased())
    }

    /// The custom switch sits at the right end of its row.
    private func click(_ control: XCUIElement) {
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tapOrClick()
    }

    private func flipBothWays(_ item: Switch) {
        let before = isOn(find(item))
        for want in [!before, before] { set(item, on: want) }
    }

    private func set(_ item: Switch, on want: Bool) {
        let control = find(item)
        click(control)
        let moved = expectation(for: NSPredicate { [self] _, _ in isOn(control) == want }, evaluatedWith: control)
        wait(for: [moved], timeout: 5)
    }

    private func expectPaywall(for what: String) {
        XCTAssertTrue(paywallTitle.waitForExistence(timeout: 8), "\(what) opens the paywall")
        XCTAssertTrue(app.buttons["Upgrade for \(price)"].firstMatch.waitForExistence(timeout: 15), "\(what): the paywall names the price")
    }

    private func closePaywall() {
        app.buttons["paywall.close"].firstMatch.tapOrClick()
        XCTAssertTrue(paywallTitle.waitForNonExistence(timeout: 8))
    }

    private func scrollPaywallToEnd() {
        let restore = app.buttons["Restore Purchases"].firstMatch
        for _ in 0 ..< 6 where !restore.isHittable { scroll(paywallTitle.exists ? -300 : 0, over: app.buttons["Upgrade for \(price)"].firstMatch) }
    }

    private func bringIntoView(_ element: XCUIElement) {
        let window = app.windows.firstMatch.frame
        for _ in 0 ..< 14 {
            // Clear of the header above and the tab bar below.
            if element.isHittable, element.frame.minY > window.minY + 150, element.frame.maxY < window.maxY - 90 { return }
            scroll(element.frame.midY > window.midY ? -160 : 160, over: element)
        }
    }

    private func scroll(_ points: CGFloat, over element: XCUIElement) {
        let window = app.windows.firstMatch
        #if os(iOS)
        // iPad scrolls the pane the element is in; its sidebar is 340 points wide.
        let x = isPad && element.frame.midX < 340 ? 170 / window.frame.width : (isPad ? 0.7 : 0.5)
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)))
        #else
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).scroll(byDeltaX: 0, deltaY: points)
        #endif
        usleep(400_000)
    }
}

private extension XCUIElement {
    func tapOrClick() {
        #if os(iOS)
        tap()
        #else
        click()
        #endif
    }
}

private extension XCUICoordinate {
    func tapOrClick() {
        #if os(iOS)
        tap()
        #else
        click()
        #endif
    }
}
