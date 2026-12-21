import XCTest

final class LittleRouteUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"] + arguments
        app.launch()
        return app
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testMapOpensWithoutBlockingManualLibraryAccess() {
        let app = launch("--zones-fixture", "--sample-library")
        let disc = app.buttons["mapDisc"]
        XCTAssertTrue(disc.waitForExistence(timeout: 10))
        disc.tap()
        let status = app.staticTexts["contextStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        let ready = NSPredicate(format: "label CONTAINS %@", "Parks")
        let confirmation = XCTNSPredicateExpectation(predicate: ready, object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmation], timeout: 15), .completed, "Zone status: \(status.label)")
        attach(app, "Full map")
        app.buttons["Songs by context"].tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        attach(app, "Song preview")
        close.tap()
        app.buttons["Back"].firstMatch.tap()
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    @MainActor
    func testFirstLaunchHasOneThingToPress() {
        let app = launch("-adaptationEnabled", "NO")
        let add = app.buttons["firstImport"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertTrue(add.isHittable)
        XCTAssertTrue(app.staticTexts["Add your MP3s"].exists)
        XCTAssertFalse(app.buttons["mapDisc"].exists)
        XCTAssertFalse(app.buttons["Play"].exists)
        attach(app, "First launch")
    }

    @MainActor
    func testPlayerControlsStayVisibleAtTheLargestTextSize() {
        let app = launch("--sample-library", "--context", "beach",
                         "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
        for name in ["Play", "Previous song", "Next song", "Shuffle", "Repeat all", "Library", "Queue", "Settings"] {
            let button = app.descendants(matching: .any)[name].firstMatch
            XCTAssertTrue(button.isHittable, name)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(button.frame), name)
            XCTAssertGreaterThanOrEqual(button.frame.width.rounded(), 44, name)
            XCTAssertGreaterThanOrEqual(button.frame.height.rounded(), 44, name)
        }
        attach(app, "Player at the largest text size")
    }

    @MainActor
    func testQueueHasAccessibleDismissal() {
        let app = launch("--sample-library")
        let queue = app.buttons["openQueue"]
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.tap()
        let close = app.buttons["Close queue"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertFalse(close.waitForExistence(timeout: 1))
    }

    @MainActor
    func testSettingsOffersEqualizerAndCustomPlaces() {
        let app = launch()
        let settings = app.buttons["openSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.sliders["60 Hz gain"].waitForExistence(timeout: 5))
        attach(app, "Settings")
        app.tabBars.buttons["Places"].tap()
        XCTAssertTrue(app.navigationBars["My Places"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["addCustomPlace"].exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
    }

    @MainActor
    func testDegradedStoreDisablesImportAndExplainsRecovery() {
        let app = launch("--store-unavailable")
        XCTAssertTrue(app.descendants(matching: .any)["libraryStoreWarning"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["firstImport"].exists)
        attach(app, "Library unavailable")
    }

    @MainActor
    func testLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-testing"]
            app.launch()
        }
    }
}
