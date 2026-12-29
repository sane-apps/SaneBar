import AppKit
import StoreKitTest
import XCTest

/// Scripted driver for Scripts/customer_ui_action_sweep.rb: presses real controls in SaneBar and Safari through XCUITest.
/// Scripts/run_mac_driver.sh puts the command script (script.txt) and the path of the SaneBar copy to test (app.txt)
/// in this runner's own temporary folder, sbproof. Screenshots, trees and the log go to sbproof/out.
/// One command per line, fields separated by " | ". Lines starting with # are comments.
@MainActor
final class MacDriverUITests: XCTestCase {
    var out: URL!
    var logLines: [String] = []
    let safariID = "com.apple.Safari"

    func log(_ s: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(s)"
        print("DRV: \(line)")
        logLines.append(line)
        try? logLines.joined(separator: "\n").write(to: out.appendingPathComponent("driver.log"), atomically: true, encoding: .utf8)
    }

    // app.txt makes the driver launch that exact copy of SaneBar instead of whichever copy macOS picks for the bundle ID.
    // One instance is kept so launch, activate and the later steps all talk to the same process.
    var sbURLApp: XCUIApplication?
    var sbLaunchedByPath = false
    var sbOverridePath: String?
    /// Apple's local StoreKit test service with SaneBar/SaneBarProducts.storekit: no App Store account and no money.
    var storekit: SKTestSession?
    func app(_ id: String) -> XCUIApplication {
        if id == "com.sanebar.app", let p = sbOverridePath {
            if sbURLApp == nil { sbURLApp = XCUIApplication(url: URL(fileURLWithPath: p)) }
            return sbURLApp!
        }
        return XCUIApplication(bundleIdentifier: id)
    }

    // Frame recording: while on, every `wait` captures frames instead of sleeping (main thread only).
    var recDir: URL?
    var recIndex = 0
    var recList: [String] = []

    func recFrame() {
        guard let dir = recDir else { return }
        let img = XCUIScreen.main.screenshot().image
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return }
        recIndex += 1
        let name = String(format: "f%05d.jpg", recIndex)
        try? jpg.write(to: dir.appendingPathComponent(name))
        recList.append("\(name) \(Date().timeIntervalSince1970)")
    }

    func windowRect(_ a: XCUIApplication) -> CGRect { a.windows.element(boundBy: 0).frame }

    func cropShot(_ name: String, rect: CGRect) {
        let s = XCUIScreen.main.screenshot()
        guard let cg = s.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { log("cropshot NOIMAGE"); return }
        let scale = CGFloat(cg.width) / (NSScreen.main?.frame.width ?? CGFloat(cg.width))
        let r = CGRect(x: rect.origin.x * scale, y: rect.origin.y * scale, width: rect.width * scale, height: rect.height * scale).integral
        guard let c = cg.cropping(to: r) else { log("cropshot BADRECT \(r)"); return }
        let rep = NSBitmapImageRep(cgImage: c)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        let n = name.hasSuffix(".png") ? name : name + ".png"
        try? data.write(to: out.appendingPathComponent(n))
        log("cropshot \(n) \(c.width)x\(c.height) px from rect \(r) scale=\(scale)")
    }

    func shot(_ name: String) {
        let data = XCUIScreen.main.screenshot().pngRepresentation
        let n = name.hasSuffix(".png") ? name : name + ".png"
        try? data.write(to: out.appendingPathComponent(n))
        log("shot \(n) \(data.count) bytes")
    }

    func paste(_ text: String, into a: XCUIApplication) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        a.typeKey("v", modifierFlags: .command)
    }

    func openURL(_ url: String) {
        let s = app(safariID)
        s.activate()
        usleep(600_000)
        if s.windows.count == 0 { s.typeKey("n", modifierFlags: .command); sleep(2) }
        // paste, then check the address field really holds the URL before pressing Return (paste sometimes misses)
        let field = s.textFields.matching(identifier: "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD").firstMatch   // a Private start page has two fields with this id
        let core = url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "www.", with: "")
        var tries = 0
        var held = ""
        repeat {
            tries += 1
            s.typeKey("l", modifierFlags: .command)
            usleep(600_000)
            paste(url, into: s)
            usleep(500_000)
            held = (field.value as? String) ?? ""
        } while !held.contains(core) && tries < 4
        s.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        log("url \(url) tries=\(tries) fieldOK=\(held.contains(core))")
    }

    func mods(_ s: String) -> XCUIElement.KeyModifierFlags {
        var m: XCUIElement.KeyModifierFlags = []
        for p in s.lowercased().split(separator: ",") {
            switch p.trimmingCharacters(in: .whitespaces) {
            case "cmd": m.insert(.command)
            case "shift": m.insert(.shift)
            case "opt": m.insert(.option)
            case "ctrl": m.insert(.control)
            default: break
            }
        }
        return m
    }

    func keyValue(_ k: String) -> String {
        switch k.lowercased() {
        case "return", "enter": XCUIKeyboardKey.return.rawValue
        case "escape", "esc": XCUIKeyboardKey.escape.rawValue
        case "tab": XCUIKeyboardKey.tab.rawValue
        case "space": XCUIKeyboardKey.space.rawValue
        case "delete": XCUIKeyboardKey.delete.rawValue
        case "down": XCUIKeyboardKey.downArrow.rawValue
        case "up": XCUIKeyboardKey.upArrow.rawValue
        case "pagedown": XCUIKeyboardKey.pageDown.rawValue
        case "home": XCUIKeyboardKey.home.rawValue
        default: k
        }
    }

    func find(_ a: XCUIApplication, kind: String, text: String) -> XCUIElement? {
        let p = NSPredicate(format: "label CONTAINS[c] %@ OR identifier CONTAINS[c] %@ OR title CONTAINS[c] %@ OR value CONTAINS[c] %@", text, text, text, text)
        let queries: [XCUIElementQuery] = switch kind {
        case "button": [a.buttons]
        case "switch": [a.switches, a.checkBoxes, a.toggles]
        case "checkbox": [a.checkBoxes, a.switches]
        case "text": [a.staticTexts]
        case "link": [a.links]
        case "menuitem": [a.menuItems]
        case "cell": [a.cells]
        case "radio": [a.radioButtons]
        case "tab": [a.tabs, a.radioButtons, a.buttons]
        case "label": [a.descendants(matching: .any)]   // any element by its label or value (SwiftUI headings are not found as static texts)
        default: [a.buttons, a.switches, a.checkBoxes, a.toggles, a.radioButtons, a.links, a.staticTexts, a.cells, a.menuItems, a.popUpButtons]
        }
        // exact identifier first (stable), then fuzzy text match; firstMatch + wait avoids snapshot races
        for q in queries {
            let e = q.matching(identifier: text).firstMatch
            if e.waitForExistence(timeout: 1.0) { return e }
        }
        for q in queries {
            let e = q.matching(p).firstMatch
            if e.waitForExistence(timeout: 1.0) { return e }
        }
        return nil
    }

    func isOn(_ e: XCUIElement) -> Bool {
        if let v = e.value as? String { return v == "1" || v.lowercased() == "true" || v.lowercased() == "on" }
        if let n = e.value as? NSNumber { return n.boolValue }
        if let b = e.value as? Bool { return b }
        return false
    }

    func run(_ line: String) {
        let f = line.components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let cmd = f.first, !cmd.isEmpty else { return }
        func arg(_ i: Int) -> String { i < f.count ? f[i] : "" }
        switch cmd {
        case "wait":
            let secs = Double(arg(1)) ?? 1
            if recDir != nil {
                let end = Date().addingTimeInterval(secs)
                repeat { recFrame() } while Date() < end
            } else { Thread.sleep(forTimeInterval: secs) }
        case "rec":
            if arg(1) == "start" {
                let d = out.appendingPathComponent(arg(2).isEmpty ? "rec" : arg(2), isDirectory: true)
                try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                recDir = d; recIndex = 0; recList = []
                log("rec start \(d.lastPathComponent)")
            } else {
                recFrame()
                if let d = recDir { try? recList.joined(separator: "\n").write(to: d.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8) }
                log("rec stop frames=\(recIndex)")
                recDir = nil
            }
        case "shotwin":
            // screenshot cropped to the app's first window, pixel for pixel (no resampling)
            cropShot(arg(2), rect: windowRect(app(arg(1))))
        case "shotrect":
            // shotrect | name | x | y | w | h   (screen points)
            cropShot(arg(1), rect: CGRect(x: Double(arg(2)) ?? 0, y: Double(arg(3)) ?? 0, width: Double(arg(4)) ?? 100, height: Double(arg(5)) ?? 100))
        case "winsize":
            // winsize | bundleId | width | height : drag the bottom-right corner of window 0
            let a = app(arg(1))
            let w = a.windows.element(boundBy: 0)
            let fr = w.frame
            let tw = CGFloat(Double(arg(2)) ?? 1440), th = CGFloat(Double(arg(3)) ?? 900)
            // corners are rounded, so drag the right edge, then the bottom edge
            let o = w.coordinate(withNormalizedOffset: .zero)
            o.withOffset(CGVector(dx: fr.width - 1, dy: fr.height / 2)).press(forDuration: 0.6, thenDragTo: o.withOffset(CGVector(dx: tw - 1, dy: fr.height / 2)), withVelocity: .slow, thenHoldForDuration: 0.4)
            usleep(700_000)
            let fr2 = w.frame
            let o2 = w.coordinate(withNormalizedOffset: .zero)
            o2.withOffset(CGVector(dx: fr2.width / 2, dy: fr2.height - 1)).press(forDuration: 0.6, thenDragTo: o2.withOffset(CGVector(dx: fr2.width / 2, dy: th - 1)), withVelocity: .slow, thenHoldForDuration: 0.4)
            usleep(700_000)
            log("winsize want=\(tw)x\(th) before=\(fr) mid=\(fr2) after=\(w.frame)")
        case "drag":
            // drag | bundleId | x1 | y1 | x2 | y2 : slow drag between two screen points (anchored to the app's window 0)
            let a = app(arg(1))
            let w = a.windows.element(boundBy: 0)
            let fr = w.frame
            let o = w.coordinate(withNormalizedOffset: .zero)
            let p1 = o.withOffset(CGVector(dx: (Double(arg(2)) ?? 0) - fr.minX, dy: (Double(arg(3)) ?? 0) - fr.minY))
            let p2 = o.withOffset(CGVector(dx: (Double(arg(4)) ?? 0) - fr.minX, dy: (Double(arg(5)) ?? 0) - fr.minY))
            p1.press(forDuration: 0.8, thenDragTo: p2, withVelocity: .slow, thenHoldForDuration: 0.5)
            usleep(700_000)
            log("drag (\(arg(2)),\(arg(3))) -> (\(arg(4)),\(arg(5))) window before=\(fr) after=\(w.frame)")
        case "winmove":
            // winmove | bundleId | grabDx | grabDy | toX | toY : drag window 0 by a point inside it to a screen point
            let a = app(arg(1))
            let w = a.windows.element(boundBy: 0)
            let fr = w.frame
            let gx = CGFloat(Double(arg(2)) ?? 200), gy = CGFloat(Double(arg(3)) ?? 10)
            let tx = CGFloat(Double(arg(4)) ?? 0), ty = CGFloat(Double(arg(5)) ?? 40)
            let o = w.coordinate(withNormalizedOffset: .zero)
            let from = o.withOffset(CGVector(dx: gx, dy: gy))
            let to = o.withOffset(CGVector(dx: tx - fr.origin.x + gx, dy: ty - fr.origin.y + gy))
            from.press(forDuration: 0.6, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
            usleep(700_000)
            log("winmove before=\(fr) after=\(w.frame)")
        case "shot":
            shot(arg(1))
        case "url":
            openURL(arg(1))
        case "urlfast":
            // urlfast | url : keys only (Command-L, paste, Return), no reading of Safari's window.
            // For pages so heavy that Safari's accessibility snapshot times out. Check the result by eye.
            let s = app(safariID)
            s.activate(); usleep(700_000)
            s.typeKey("l", modifierFlags: .command); usleep(700_000)
            paste(arg(1), into: s); usleep(600_000)
            s.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
            log("urlfast \(arg(1))")
        case "activate":
            if arg(1) == "com.sanebar.app", sbOverridePath != nil, !sbLaunchedByPath {
                // first touch of the path-based copy: stop any other copy, then start this one
                let running = XCUIApplication(bundleIdentifier: arg(1))
                if running.state != .notRunning { running.terminate(); sleep(2) }
                app(arg(1)).launch(); sbLaunchedByPath = true; sleep(2)
                log("launch \(arg(1)) from \(sbOverridePath!)")
            }
            app(arg(1)).activate(); log("activate \(arg(1))")
        case "launch":
            let a = app(arg(1))
            a.launchArguments = f.count > 2 ? Array(f[2...]) : []
            a.launch(); if arg(1) == "com.sanebar.app" { sbLaunchedByPath = true }; log("launch \(arg(1)) args=\(a.launchArguments)" + (sbOverridePath != nil && arg(1) == "com.sanebar.app" ? " from \(sbOverridePath!)" : ""))
        case "terminate":
            if arg(1) == "com.sanebar.app", sbOverridePath != nil {
                // stop whichever copy is running, by bundle id; the path-based instance relaunches on "launch"
                let running = XCUIApplication(bundleIdentifier: arg(1))
                if running.state != .notRunning { running.terminate() }
                log("terminate \(arg(1)) (any copy)")
            } else {
                app(arg(1)).terminate(); log("terminate \(arg(1))")
            }
        case "key":
            if arg(1) == safariID && arg(2) == "w" && arg(3) == "cmd" {
                let safari = app(safariID)
                guard safari.state == .runningForeground else { log("skip close: Safari inactive"); return }
                let window = safari.windows.firstMatch
                guard window.exists && (window.title.contains("YouTube") || window.checkBoxes["com.sanebar.app.SafariExtension (M78L6FXD48)-checkbox"].exists) else {
                    log("skip close: unrecognized window")
                    return
                }
            }
            app(arg(1)).typeKey(keyValue(arg(2)), modifierFlags: mods(arg(3))); log("key \(arg(2)) \(arg(3))")
        case "type":
            app(arg(1)).typeText(arg(2)); log("type \(arg(2).count) chars")
        case "paste":
            paste(arg(2), into: app(arg(1))); log("paste \(arg(2).count) chars")
        case "tap":
            let a = app(arg(1))
            if let e = find(a, kind: arg(2), text: arg(3)) {
                // read everything before the click: the element may be gone right after it
                let label = e.label
                let c = e.isHittable ? e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) : nil
                if let c { c.click() } else { e.click() }
                log("tap OK \(arg(2)) '\(arg(3))' label='\(label)'")
            } else { log("tap MISSING \(arg(2)) '\(arg(3))'") }
        case "press":
            // press | bundleId | kind | text : click the centre of the element even when it is disabled.
            // Unlike tap it never fails the run, so it can prove that a locked control does nothing.
            let a = app(arg(1))
            if let e = find(a, kind: arg(2), text: arg(3)) {
                let label = e.label, en = e.isEnabled
                e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
                log("press OK \(arg(2)) '\(arg(3))' label='\(label)' enabled=\(en)")
            } else { log("press MISSING \(arg(2)) '\(arg(3))'") }
        case "set":
            let a = app(arg(1))
            let want = arg(3).lowercased() == "on"
            if let e = find(a, kind: "switch", text: arg(2)) {
                let before = isOn(e)
                if before != want {
                    // bring the row into view, then click the switch at the row's right end
                    var tries = 0
                    let w = a.windows.element(boundBy: 0)
                    while !e.isHittable && tries < 10 {
                        let below = e.frame.midY > w.frame.midY
                        w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).scroll(byDeltaX: 0, deltaY: below ? -120 : 120)
                        usleep(400_000); tries += 1
                    }
                    // keep the row clear of the window's bottom edge and of the header, so the click lands on the switch
                    var nudges = 0
                    while nudges < 6 {
                        let f = e.frame, wf = w.frame
                        if f.maxY > wf.maxY - 24 { w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).scroll(byDeltaX: 0, deltaY: -120) }
                        else if f.minY < wf.minY + 170 { w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).scroll(byDeltaX: 0, deltaY: 120) }
                        else { break }
                        usleep(400_000); nudges += 1
                    }
                    e.coordinate(withNormalizedOffset: CGVector(dx: 0.955, dy: 0.5)).click()
                    usleep(900_000)
                }
                log("set '\(arg(2))' want=\(want) before=\(before) after=\(isOn(e)) rawValue=\(String(describing: e.value))")
            } else { log("set MISSING '\(arg(2))'") }
        case "exists":
            let a = app(arg(1))
            if let e = find(a, kind: arg(2), text: arg(3)) {
                log("exists YES \(arg(2)) '\(arg(3))' label='\(e.label)' value=\(String(describing: e.value)) frame=\(e.frame) enabled=\(e.isEnabled)")
            } else { log("exists NO \(arg(2)) '\(arg(3))'") }
        case "tree":
            let a = app(arg(1))
            let d = a.debugDescription
            try? d.write(to: out.appendingPathComponent(arg(2) + ".txt"), atomically: true, encoding: .utf8)
            log("tree \(arg(1)) -> \(arg(2)).txt \(d.count) chars")
        case "menu":
            let a = app(arg(1))
            a.activate()
            let bar = a.menuBars.menuBarItems[arg(2)]
            if bar.exists {
                bar.click(); usleep(500_000)
                let item = a.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH[c] %@", arg(3))).element(boundBy: 0)
                if item.exists { item.click(); log("menu OK \(arg(2)) > \(arg(3))") } else { a.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []); log("menu ITEM MISSING \(arg(2)) > \(arg(3))") }
            } else { log("menu BAR MISSING \(arg(2))") }
        case "clickat":
            let a = app(arg(1))
            // the biggest window: window 0 can be a tooltip or popover
            let w = a.windows.allElementsBoundByIndex.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) ?? a.windows.element(boundBy: 0)
            let x = Double(arg(2)) ?? 0.5, y = Double(arg(3)) ?? 0.5
            w.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).click()
            log("clickat \(x),\(y) window frame=\(w.frame)")
        case "scroll":
            let a = app(arg(1))
            let w = a.windows.element(boundBy: 0)
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).scroll(byDeltaX: 0, deltaY: CGFloat(Double(arg(2)) ?? -400))
            log("scroll \(arg(2))")
        case "windows":
            let a = app(arg(1))
            var names: [String] = []
            for i in 0 ..< min(a.windows.count, 12) { let w = a.windows.element(boundBy: i); names.append("\(w.title) \(w.frame)") }
            log("windows \(arg(1)) state=\(a.state.rawValue) count=\(a.windows.count): \(names)")
        case "storekit":
            // storekit | basic : no purchases. storekit | bought : what was bought. storekit | refund : give it back.
            do {
                switch arg(1) {
                case "basic":
                    let session = try SKTestSession(configurationFileNamed: "SaneBarProducts")
                    session.resetToDefaultState()
                    session.clearTransactions()
                    session.disableDialogs = true
                    storekit = session
                    log("storekit basic OK purchases=\(session.allTransactions().count)")
                case "bought":
                    log("storekit bought OK products=\(storekit?.allTransactions().map(\.productIdentifier) ?? [])")
                case "refund":
                    guard let session = storekit, let bought = session.allTransactions().first else {
                        log("storekit refund FAILED nothing bought")
                        return
                    }
                    try session.refundTransaction(identifier: UInt(bought.identifier))
                    log("storekit refund OK product=\(bought.productIdentifier)")
                default: log("storekit \(arg(1)) FAILED unknown")
                }
            } catch { log("storekit \(arg(1)) FAILED \(error)") }
        case "screeninfo":
            let s = NSScreen.main
            log("screen frame=\(String(describing: s?.frame)) scale=\(String(describing: s?.backingScaleFactor))")
        default:
            log("UNKNOWN \(line)")
        }
    }

    func testDriver() throws {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("sbproof", isDirectory: true)
        out = base.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let scriptPath = base.appendingPathComponent("script.txt").path
        guard fm.fileExists(atPath: scriptPath) else { throw XCTSkip("Scripts/run_mac_driver.sh starts this with a script") }
        let script = try String(contentsOfFile: scriptPath, encoding: .utf8)
        sbOverridePath = try? String(contentsOf: base.appendingPathComponent("app.txt"), encoding: .utf8)
        log("script \(scriptPath) out=\(out.path)")
        continueAfterFailure = true
        for raw in script.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            run(line)
        }
        log("DRIVER_DONE")
    }
}
