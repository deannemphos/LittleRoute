import XCTest

final class LittleRouteUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testMapExpandsWithoutBlockingManualLibraryAccess() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--zones-fixture"]
        app.launch()
        let expand = app.buttons["expandContextMap"]
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        if !expand.isHittable { app.swipeUp() }
        expand.tap()
        XCTAssertTrue(app.navigationBars["Music Zones"].waitForExistence(timeout: 10))
        let status = app.staticTexts["contextStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts.matching(identifier: "contextStatus").count, 1)
        let ready = NSPredicate(format: "label CONTAINS %@", "Parks")
        let confirmation = XCTNSPredicateExpectation(predicate: ready, object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmation], timeout: 15), .completed, "Zone status: \(status.label)")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Weighted context polygons"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Done"].firstMatch.tap()
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
        library.tap()
        XCTAssertTrue(app.navigationBars["My Music"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testFirstLaunchExplainsLocationWithoutRequiringIt() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-adaptationEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["firstImport"].waitForExistence(timeout: 10))
        let details = app.buttons["musicDetails"]
        if !details.isHittable { app.swipeUp() }
        details.tap()
        let enable = app.buttons["Enable Location Adaptation"]
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        XCTAssertFalse(enable.isEnabled)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["firstImport"].isEnabled)
    }

    @MainActor
    func testPaletteChangesOnPlayer() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-appTheme", "Cherry"]
        app.launch()
        let palette = app.buttons["changeTheme"]
        XCTAssertTrue(palette.waitForExistence(timeout: 10))
        palette.tap()
        let lemon = app.buttons["Lemon"].firstMatch
        XCTAssertTrue(lemon.waitForExistence(timeout: 5))
        lemon.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Lemon'"), object: palette)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    }

    @MainActor
    func testQueueHasAccessibleDismissal() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        let queue = app.buttons["openQueue"]
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        if !queue.isHittable { app.swipeUp() }
        queue.tap()
        let close = app.buttons["Close queue"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertFalse(close.waitForExistence(timeout: 1))
    }

    @MainActor
    func testSettingsOffersEqualizerAndCustomPlaces() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        let settings = app.buttons["openSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.sliders["60 Hz gain"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Places"].tap()
        XCTAssertTrue(app.navigationBars["My Places"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["addCustomPlace"].exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
    }

    @MainActor
    func testDegradedStoreDisablesImportAndExplainsRecovery() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--store-unavailable"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["libraryStoreWarning"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Import songs"].isEnabled)
        app.buttons["openLibrary"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["libraryUnavailable"].waitForExistence(timeout: 10))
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
