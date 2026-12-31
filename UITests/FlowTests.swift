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
        testAlbums(app)
        testPrivate(app)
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

    /// Albums, search, a real swipe with the finger, and the screen with the marked photos.
    private func testAlbums(_ app: XCUIApplication) {
        app.buttons["Albums"].tap()
        let chats = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chats'")).firstMatch
        for _ in 0..<4 where !chats.isHittable { app.swipeUp() }
        chats.tap()
        // Normal browsing opens the photo and marks nothing.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Swipe from here"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.navigationBars["1 of 1"].exists)
        // One tap shows only the picture, another brings the rest back.
        app.images["Picture"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Swipe from here"].waitForNonExistence(timeout: 5), app.debugDescription)
        app.images["Picture"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Swipe from here"].waitForExistence(timeout: 5), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Swipe"].tap()
        XCTAssertTrue(app.staticTexts["Made-up picture number 4"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Open full screen"].tap()
        XCTAssertTrue(app.buttons["Close full screen"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Close full screen"].tap()
        XCTAssertTrue(app.buttons["Close full screen"].waitForNonExistence(timeout: 5))
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4))
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.4)))
        let review = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Review 1 marked'")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 5), app.debugDescription)
        review.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete 1 ('")).firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Undo last"].tap()
        XCTAssertTrue(app.staticTexts["1 of 1"].waitForExistence(timeout: 5))
        for _ in 0..<3 { app.navigationBars.buttons.firstMatch.tap() }

        app.buttons["Search and swipe all photos"].tap()
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.swipeDown() }
        field.tap()
        field.typeText("number 10")
        let one = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1 items'")).firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5), app.debugDescription)
        // A protected photo can't be swiped away. Number 11 is a favourite.
        field.typeText(XCUIKeyboardKey.delete.rawValue + "1")
        sleep(1)
        app.buttons["Swipe"].tap()
        XCTAssertTrue(app.staticTexts["Protected: favourite"].waitForExistence(timeout: 5), app.debugDescription)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.4)))
        sleep(1)
        XCTAssertTrue(app.staticTexts["Protected: favourite"].exists && app.staticTexts["1 of 1"].exists, "a protected photo was swiped away")
        app.navigationBars.buttons.firstMatch.tap()

        // Browse all photos: one finger swipe goes to the next one.
        for name in ["Cancel", "Close", "close"] where app.buttons[name].exists { app.buttons[name].firstMatch.tap(); break }
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Swipe from here"].waitForExistence(timeout: 5))
        let before = app.navigationBars.firstMatch.identifier
        app.swipeLeft()
        sleep(1)
        print("UITEST browse \(before) -> \(app.navigationBars.firstMatch.identifier)")
        XCTAssertTrue(before.hasPrefix("1 of ") && app.navigationBars.firstMatch.identifier.hasPrefix("2 of "))
        app.navigationBars.buttons.firstMatch.tap()

        // Leave the search, then the screen.
        for name in ["Cancel", "Close", "close"] where app.buttons[name].exists { app.buttons[name].firstMatch.tap(); break }
        app.navigationBars.buttons.firstMatch.tap()
        print("UITEST albums and search passed")
    }

    /// Private shows nothing before Face ID. The test script answers Face ID on the simulator.
    private func testPrivate(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Private"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Private"].tap()
        XCTAssertTrue(app.buttons["Unlock"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Swipe"].exists, "Private is visible before it is unlocked")
        app.buttons["Unlock"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.element(boundBy: 1)
        if allow.waitForExistence(timeout: 5) { print("UITEST question: \(allow.label)"); allow.tap() }
        // The simulator sometimes reports a failed match. The app must then stay closed and let us try again.
        for attempt in 1...4 where !app.buttons["Swipe"].waitForExistence(timeout: 8) {
            print("UITEST Face ID attempt \(attempt): \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
            if app.buttons["Unlock"].exists { app.buttons["Unlock"].tap() }
        }
        if !app.buttons["Swipe"].waitForExistence(timeout: 8) {
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            print("UITEST SPRINGBOARD \(system.staticTexts.allElementsBoundByIndex.map(\.label)) \(system.buttons.allElementsBoundByIndex.map(\.label))")
            print("UITEST APP \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
            XCTFail("Private did not open")
        }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1 items'")).firstMatch.exists)
        // Going to the home screen locks it again.
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.buttons["Unlock"].waitForExistence(timeout: 5), "Private stayed open")
        app.navigationBars.buttons.firstMatch.tap()
        print("UITEST private passed")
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
