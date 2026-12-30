import XCTest

final class FlowTests: XCTestCase {
    func testFakePhotos() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-selftest"]
        app.launch()

        let result = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'SELFTEST '")).firstMatch
        if !result.waitForExistence(timeout: 180) { XCTFail("no result: \(app.debugDescription)") }
        print("UITEST \(result.label)")
        XCTAssertTrue(result.label.hasPrefix("SELFTEST PASSED"), result.label)

        // Swipe: keep the only photo, then undo.
        app.swipeUp()
        app.buttons["Swipe through Unsure (1)"].tap()
        XCTAssertTrue(app.staticTexts["1 of 1"].waitForExistence(timeout: 5))
        app.buttons["Keep"].tap()
        XCTAssertTrue(app.staticTexts["All done"].waitForExistence(timeout: 5))
        app.buttons["Undo last"].tap()
        XCTAssertTrue(app.staticTexts["1 of 1"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        // The size screen opens.
        app.buttons["All photos by size or date"].tap()
        XCTAssertTrue(app.buttons["Biggest"].waitForExistence(timeout: 5))
        app.buttons["Oldest"].tap()
        XCTAssertFalse(app.buttons["Nothing marked to delete"].isEnabled)
        app.navigationBars.buttons.firstMatch.tap()

        // Not needed: three photos, one kept, one favourite, so one can be deleted.
        app.buttons["Not needed (3)"].tap()
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete 1 ('")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)

        // Cancel in the app deletes nothing.
        delete.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))

        // "Don't Allow" in the iPhone's own question deletes nothing.
        delete.tap()
        app.alerts.buttons["Delete"].tap()
        answerSystem(app, allow: false)
        XCTAssertTrue(delete.waitForExistence(timeout: 10))

        delete.tap()
        app.alerts.buttons["Delete"].tap()
        answerSystem(app, allow: true)
        XCTAssertTrue(app.buttons["Nothing marked to delete"].waitForExistence(timeout: 15), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Not needed (2)"].waitForExistence(timeout: 5), app.debugDescription)
        print("UITEST delete flow passed")
    }

    private func answerSystem(_ app: XCUIApplication, allow: Bool) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let names = allow ? ["Delete"] : ["Don’t Allow", "Don't Allow", "Cancel"]
        for _ in 0..<20 {
            for source in [springboard, app] {
                for name in names {
                    let button = source.alerts.buttons[name]
                    if button.exists { button.tap(); return }
                }
            }
            sleep(1)
        }
        XCTFail("the iPhone did not ask: \(springboard.debugDescription) \(app.debugDescription)")
    }
}
