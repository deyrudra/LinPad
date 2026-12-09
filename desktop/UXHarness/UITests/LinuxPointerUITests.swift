import XCTest

/// Touch and mouse input into Linux window *content*, as opposed to the window's own chrome.
///
/// The bug this exists for: on a device, tapping a Linux window selects it and the keyboard
/// works, but nothing inside the application responds. Window selection and keyboard focus
/// both come from the window manager (`DesktopController.windowFocusChanged`), not from a
/// touch, so they keep working even when no touch reaches the Linux surface at all. That makes
/// the failure invisible from the outside — hence `harness.linuxPointer`, which reports what
/// actually got through to the bridge.
@MainActor
final class LinuxPointerUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(style: String = "ish", window spec: String = "pointerprobe") -> XCUIElement {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = ["-desktop.resetSession", "YES", "-desktop.autostart", "", "-desktop.style", style,
                               "-desktop.tiling", "", "-desktop.onboarded", "YES", "-wallhaven.mock", "YES",
                               "-desktop.colorTheme", "", "-desktop.fakeLinuxWindow", spec]
        app.launch()
        let window = app.descendants(matching: .any)["window:linux:\(spec)"].firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20), "the fake Linux window never mapped")
        return window
    }

    /// "<count>|<last line>" from LinuxPointerProbe.
    private func probe() -> (count: Int, last: String) {
        let raw = app.descendants(matching: .any)["harness.linuxPointer"].firstMatch.value as? String ?? "0|none"
        let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
        return (Int(parts.first ?? "0") ?? 0, parts.count > 1 ? parts[1] : "none")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
    }

    /// A tap in the middle of the window's content must reach the bridge as a button press.
    /// The titlebar is excluded: tapping that is the thing that already works.
    func testTapOnLinuxContentReachesTheBridge() throws {
        let window = launch()
        settle()
        let before = probe()

        let frame = window.frame
        XCTAssertGreaterThan(frame.height, 120, "window too small to aim below its titlebar")
        // Normalised offset so the tap lands well inside the content, clear of the titlebar
        // at the top and the resize handles at the edges.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        settle()

        let after = probe()
        XCTAssertGreaterThan(after.count, before.count,
                             "no pointer line reached the bridge from a tap on Linux content — "
                             + "the touch never got past iOS hit-testing. last=\(after.last)")
        XCTAssertTrue(after.last.hasPrefix("button "),
                      "a tap should end in a button line, got: \(after.last)")
    }

    /// A drag is a different host path (pointerAxis, not pointerButton). If this passes while
    /// the tap test fails, touches do reach the view and only the button path is broken.
    func testDragOnLinuxContentReachesTheBridge() throws {
        let window = launch()
        settle()
        let before = probe()

        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        start.press(forDuration: 0.1, thenDragTo: end)
        settle()

        let after = probe()
        XCTAssertGreaterThan(after.count, before.count,
                             "no pointer line reached the bridge from a drag on Linux content. last=\(after.last)")
    }

    /// What is actually on top of the content, printed for diagnosis. Never fails; the point
    /// is the hierarchy in the log.
    func testPrintWhatCoversLinuxContent() throws {
        let window = launch()
        settle()
        print("=== WINDOW FRAME === \(window.frame)")
        print("=== ELEMENT TREE ===")
        print(app.debugDescription)
    }
}

/// The popup layer's gate (`bridge.hasPopups`) is written only from the layer's own
/// subview add/remove. Nothing recomputes it if the layer is rebuilt while it is true, or
/// if a client dies holding a popup open — the gate then stays open over an empty layer and
/// `LinuxPopupLayerHost` keeps taking every touch aimed at the desktop.
///
/// On a device that looks exactly like the reported bug: LinPad's own chrome outside the
/// desktop area still works, everything inside it is dead.
@MainActor
final class StuckPopupGateUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(window spec: String = "stuckgate") -> XCUIElement {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = ["-desktop.resetSession", "YES", "-desktop.autostart", "", "-desktop.style", "ish",
                               "-desktop.tiling", "", "-desktop.onboarded", "YES", "-wallhaven.mock", "YES",
                               "-desktop.colorTheme", "", "-desktop.fakeLinuxWindow", spec,
                               "-desktop.linux.simulateStuckPopupLayer", "YES"]
        app.launch()
        let window = app.descendants(matching: .any)["window:linux:\(spec)"].firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20), "the fake Linux window never mapped")
        return window
    }

    private func probeCount() -> Int {
        let raw = app.descendants(matching: .any)["harness.linuxPointer"].firstMatch.value as? String ?? "0|none"
        return Int(raw.split(separator: "|").first.map(String.init) ?? "0") ?? 0
    }

    /// With no popup actually open, a stuck gate must not cost the user their input.
    func testTapStillReachesTheBridgeWithAStuckPopupGate() throws {
        let window = launch()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let before = probeCount()

        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))

        XCTAssertGreaterThan(probeCount(), before,
                             "the popup layer swallowed the touch while holding no popups")
    }
}
