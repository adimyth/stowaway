import XCTest

/// Drives the app in the simulator with real taps while the screen is recorded, for the demo clip.
/// Each test is one take; the shell script that runs them sets up the recordings and the clock.
final class DemoDriver: XCTestCase {
    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["DEMO_APP"] ?? "com.adimyth.exposcribe")
        app.launchArguments = args + ["-showTouches", "-consentSeen", "YES"]
        app.launch()
        return app
    }
    private func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
    private func text(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch
    }

    func testStart() {
        let app = launch(["-nowIs", "2026-12-30T18:17:04"])
        pause(2.5)
        app.buttons["Start recording"].tap()
        pause(7.5)
        app.buttons["Stop recording"].tap()
        pause(1.5)
    }

    func testStop() {
        let app = launch(["-nowIs", "2026-12-30T19:33:20", "-stageElapsed", "4573", "-autostart", "60"])
        pause(5.0)
        app.buttons["Stop recording"].tap()
        pause(3.0)
    }

    func testBrowse() {
        let app = launch(["-nowIs", "2026-12-30T19:36:00"])
        pause(3.0)
        text(app, "Corporate Communication").tap()
        pause(3.5)
        text(app, "TRANSCRIPT").tap()
        pause(2.0)
        text(app, "And we will start").tap()
        pause(3.5)
        if app.buttons["Pause"].exists { app.buttons["Pause"].tap() }
        pause(1.0)
        app.buttons["Share"].tap()
        pause(2.2)
        app.buttons["PDF"].firstMatch.tap()
        pause(5.0)
    }

    func testAsk() {
        let app = launch(["-nowIs", "2026-12-30T19:37:00", "-demoAsk"])
        pause(2.5)
        app.buttons["Ask"].firstMatch.tap()
        pause(12.0)
    }

    func testLanguages() {
        let app = launch(["-nowIs", "2026-12-30T19:38:00"])
        pause(2.5)
        app.buttons["Settings"].tap()
        pause(2.5)
        app.buttons["Spanish"].firstMatch.tap()
        pause(2.0)
        app.buttons["Spanish"].firstMatch.tap()
        pause(1.5)
    }
}
