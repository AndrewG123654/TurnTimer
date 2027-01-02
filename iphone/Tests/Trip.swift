import XCTest

/// A robot that uses the app the way a person would: search, pick a place, pick Apple Maps, drive, leave the app, lock the phone.
/// The drive itself (GPS) is played by drive.py. Pictures land in /tmp/tt-shots.
final class Trip: XCTestCase {
    /// A busy cloud computer can take too long over a picture. That says nothing about the app, so it doesn't end the trip.
    private func shot(_ name: String) {
        let o = XCTExpectedFailure.Options(); o.isStrict = false; o.issueMatcher = { $0.compactDescription.contains("screenshot") }
        XCTExpectFailure("no picture", options: o) { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/tt-shots/\(name).png")) }
    }
    private func rest(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

    /// Runs last (the Z): drive.py plays the first route it sees, and that has to be the real trip.
    /// What the floating sign holds, in the app and then floating, in each size. Then the size menu.
    func testZFloat() {
        let app = XCUIApplication()
        for size in ["small", "big"] {
            app.launchArguments = ["--demo", "--show-float", "-sign", size]; app.launch()
            rest(12); shot("f1-\(size)-in-app"); XCUIDevice.shared.press(.home); rest(5); shot("f2-\(size)-floating")
            app.activate(); rest(3); shot("f3-\(size)-back"); app.terminate()
        }
        app.launchArguments = ["--demo", "--slow"]; app.launch(); rest(10)
        let menu = app.buttons["Sign size and voice"]; XCTAssert(menu.waitForExistence(timeout: 10)); menu.tap(); rest(2); shot("f4-menu")
        let top = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Locked'")).firstMatch
        if top.exists { top.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap(); rest(2); XCUIDevice.shared.press(.home); rest(12); shot("f5-top"); rest(10); shot("f6-top-later") }
        app.terminate()
    }

    func testTrip() {
        continueAfterFailure = false
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard"), app = XCUIApplication()
        app.launch()
        let allow = phone.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 15) { allow.tap() }
        let box = app.textFields.firstMatch
        XCTAssert(box.waitForExistence(timeout: 20)); box.tap(); rest(1); box.typeText("Los Angeles Memorial Coliseum")
        let place = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Coliseum'")).firstMatch
        var found = place.waitForExistence(timeout: 30); shot("01-found"); if !found { box.typeText("\n"); found = place.waitForExistence(timeout: 30); shot("01-found-again") }; XCTAssert(found); place.tap()
        let change = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Change'")).firstMatch, maps = app.buttons["Apple Maps"]
        let ready = app.staticTexts["Tap a route to start"].waitForExistence(timeout: 40); shot("02-routes"); if change.exists { change.tap(); rest(1) }; XCTAssert(ready); maps.tap(); let top = app.buttons["Locked"]; if top.exists { top.tap() }; rest(1); shot("02-routes-picked")
        app.buttons.matching(NSPredicate(format: "label CONTAINS ' mi' AND label CONTAINS 'min'")).firstMatch.tap()
        rest(6); let stay = app.alerts.buttons["Stay here"]; shot("03-maps-open"); if stay.exists { stay.tap() }; rest(10); shot("04-maps-later")
        XCUIDevice.shared.press(.home); rest(4); shot("05-home")
        let lock = NSSelectorFromString("pressLockButton")
        XCUIDevice.shared.perform(lock); rest(3); XCUIDevice.shared.perform(lock); rest(3); shot("06-locked"); rest(8); shot("07-locked-later")
        XCUIDevice.shared.press(.home); rest(2); app.activate(); rest(3)
        for n in 0..<16 { shot(String(format: "%02d-drive", 10 + n)); rest(7) }
        let end = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'End'")).firstMatch
        XCTAssert(end.exists, app.debugDescription); end.tap(); end.tap(); rest(2); shot("30-ended")
    }
}
