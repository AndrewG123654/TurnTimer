import XCTest

/// A robot that uses the app the way a person would: search, pick a place, pick Apple Maps, drive, leave the app, lock the phone.
/// The drive itself (GPS) is played by drive.py. Pictures land in /tmp/tt-shots.
final class Trip: XCTestCase {
    private func shot(_ name: String) { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/tt-shots/\(name).png")) }
    private func rest(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

    /// What the floating sign holds, in the app and then floating.
    func testFloat() {
        let app = XCUIApplication(); app.launchArguments = ["--demo", "--show-float"]; app.launch()
        rest(14); shot("f1-in-app"); XCUIDevice.shared.press(.home); rest(5); shot("f2-floating"); rest(8); shot("f3-floating-later")
        app.activate(); rest(4); shot("f4-back"); app.terminate()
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
        let found = place.waitForExistence(timeout: 30); shot("01-found"); XCTAssert(found); place.tap()
        let maps = app.buttons["Apple Maps"], ready = maps.waitForExistence(timeout: 40)
        shot("02-routes"); XCTAssert(ready); maps.tap(); rest(1)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'min' AND label CONTAINS 'mi'")).firstMatch.tap()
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
