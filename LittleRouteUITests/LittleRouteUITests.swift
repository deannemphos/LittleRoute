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
    func testLoadingScreenGivesWayToThePlayer() {
        let app = launch("--sample-library", "--loading-screen")
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["loadingScreen"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testFirstLaunchHasOneThingToPress() {
        let app = launch("-adaptationEnabled", "NO")
        let add = app.buttons["firstImport"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertTrue(add.isHittable)
        XCTAssertTrue(app.staticTexts["Add your music"].exists)
        XCTAssertFalse(app.buttons["mapDisc"].exists)
        XCTAssertFalse(app.buttons["Play"].exists)
        attach(app, "First launch")
    }

    @MainActor
    func testPlayerControlsStayVisibleAtTheLargestTextSize() {
        let app = launch("--sample-library", "--context", "beach",
                         "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10))
        for name in ["Play", "Previous song", "Next song", "Shuffle", "Repeat all", "Library", "Queue", "Settings",
                     "Playback device"] {
            let button = app.descendants(matching: .any)[name].firstMatch
            XCTAssertTrue(button.isHittable, name)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(button.frame), name)
            XCTAssertGreaterThanOrEqual(button.frame.width.rounded(), 44, name)
            XCTAssertGreaterThanOrEqual(button.frame.height.rounded(), 44, name)
        }
        attach(app, "Player at the largest text size")
    }

    @MainActor
    private func openLibrary(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--sample-library"] + arguments
        app.launch()
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
        library.tap()
        let title = app.buttons["playlist.library"]
        // The simulator sometimes drops the first tap after a launch.
        if !title.waitForExistence(timeout: 3) { library.tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func expect(_ element: XCUIElement, value: String) {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 5), .completed, "\(element): \(element.value ?? "nil")")
    }

    @MainActor
    func testTipsFollowThePersonOneAtATime() {
        let app = launch("--sample-library", "--tips", "-adaptationEnabled", "NO")
        XCTAssertTrue(app.staticTexts["Music that follows you"].waitForExistence(timeout: 10))
        attach(app, "Player tip")
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
        library.tap()
        let drag = app.staticTexts["Give a song a place"]
        // The simulator sometimes drops the first tap after a launch.
        if !drag.waitForExistence(timeout: 3) { library.tap() }
        XCTAssertTrue(drag.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Look inside a bubble"].exists)
        attach(app, "Library tip")
        app.buttons["Close tip"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Look inside a bubble"].waitForExistence(timeout: 5))
        app.buttons["contextBubble.beach"].tap()
        XCTAssertTrue(app.staticTexts["Take a song out"].waitForExistence(timeout: 5))
        attach(app, "Bubble tip")
    }

    @MainActor
    func testQueueStartsWithTheCurrentSong() {
        let app = launch("--sample-library")
        let queue = app.buttons["openQueue"]
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.tap()
        let title = app.staticTexts["Queue"]
        // The simulator sometimes drops the first tap after a launch.
        if !title.waitForExistence(timeout: 3) { queue.tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Tidewater Radio, Marrow Coast"].exists)
        attach(app, "Queue")
        app.buttons["Back"].tap()
        XCTAssertTrue(queue.wait(for: \.isHittable, toEqual: true, timeout: 5))
        queue.tap()
        XCTAssertTrue(app.staticTexts["Queue"].waitForExistence(timeout: 5))
        func swipeBack() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        }
        swipeBack()
        // The simulator sometimes drops an edge swipe.
        if !queue.wait(for: \.isHittable, toEqual: true, timeout: 3) { swipeBack() }
        XCTAssertTrue(queue.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    @MainActor
    func testSearchFiltersAndCloses() {
        let app = openLibrary()
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("falk")
        XCTAssertTrue(app.buttons["song.Carrier Wave"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["song.Harbour Lights Out"].exists)
        app.buttons["Close search"].tap()
        XCTAssertTrue(app.buttons["playlist.library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["song.Carrier Wave"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAPlaylistShowsAndPlaysOnlyItsSongs() {
        let app = openLibrary("--context", "beach")
        attach(app, "Library title")
        app.buttons["addMenu"].tap()
        XCTAssertTrue(app.buttons["Add songs"].waitForExistence(timeout: 5))
        attach(app, "Add menu")
        app.buttons["Create playlist"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Road trip")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["pick.Gravel"].waitForExistence(timeout: 5))
        app.buttons["pick.Gravel"].tap()
        app.buttons["pick.Carrier Wave"].tap()
        attach(app, "Choosing songs")
        app.buttons["Add to playlist"].tap()

        let addSongs = app.buttons["addSongsToPlaylist"]
        XCTAssertTrue(addSongs.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["song.Gravel"].exists)
        XCTAssertFalse(app.buttons["song.Corner Table"].exists)
        XCTAssertTrue(app.buttons["playlist.Road trip"].isSelected)
        let play = app.buttons["Play from Road trip"]
        XCTAssertFalse(play.isSelected)
        play.tap()
        XCTAssertTrue(play.wait(for: \.isSelected, toEqual: true, timeout: 5))
        attach(app, "Playlist")
        addSongs.tap()
        XCTAssertTrue(app.buttons["pick.Corner Table"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pick.Gravel"].exists)
        app.buttons["Back"].firstMatch.tap()

        XCTAssertTrue(addSongs.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["Back"].firstMatch.tap()
        let queue = app.buttons["openQueue"]
        XCTAssertTrue(queue.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].exists)
        queue.tap()
        XCTAssertTrue(app.buttons["Gravel, Otto Ganz"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Tidewater Radio, Marrow Coast"].exists)
        app.buttons["Back"].firstMatch.tap()

        app.buttons["openLibrary"].tap()
        let library = app.buttons["playlist.library"]
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
        library.tap()
        XCTAssertTrue(app.buttons["song.Corner Table"].waitForExistence(timeout: 5))
        XCTAssertFalse(addSongs.exists)
        XCTAssertTrue(app.buttons["Play from Library"].exists)
        attach(app, "Library beside a playlist")

        app.buttons["addMenu"].tap()
        app.buttons["Create playlist"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Late night focus")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["pick.Gravel"].waitForExistence(timeout: 5))
        app.buttons["Back"].firstMatch.tap()
        let second = app.buttons["playlist.Late night focus"]
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(addSongs.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThan(library.frame.minX, 0)
        XCTAssertEqual(addSongs.frame.midX, app.frame.midX, accuracy: 1)
        attach(app, "Empty playlist")
        second.swipeRight()
        let first = app.buttons["playlist.Road trip"]
        first.press(forDuration: 1.2)
        // The titles can still be moving when the press lands.
        if !app.buttons["Delete"].waitForExistence(timeout: 3) { first.press(forDuration: 1.2) }
        app.buttons["Delete"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["playlist.Road trip"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testDraggingASongOntoABubbleAddsItsContext() {
        let app = openLibrary()
        let bubble = app.buttons["contextBubble.beach"]
        expect(bubble, value: "7 songs")
        attach(app, "Library")
        app.buttons["song.Carrier Wave"].press(forDuration: 0.35, thenDragTo: bubble)
        expect(bubble, value: "8 songs")
        expect(app.buttons["contextBubble.work"], value: "2 songs")
    }

    @MainActor
    func testHoldingASongOffersFavoritePlayNextAndDelete() {
        let app = openLibrary()
        app.buttons["song.Carrier Wave"].press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Play next"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Favorite"].exists)
        attach(app, "Song menu")
        app.buttons["Delete"].tap()
        let confirm = app.alerts.buttons["Delete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["song.Carrier Wave"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testDoubleTappingInsideABubbleRemovesASong() {
        let app = openLibrary()
        let bubble = app.buttons["contextBubble.beach"]
        bubble.tap()
        let song = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Peach Weather'")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 5))
        XCTAssertTrue(song.wait(for: \.isHittable, toEqual: true, timeout: 5))
        song.doubleTap()
        let remove = app.buttons["Remove Peach Weather"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        attach(app, "Inside a bubble")
        remove.tap()
        XCTAssertTrue(song.waitForNonExistence(timeout: 5))
        app.buttons["Back"].firstMatch.tap()
        expect(bubble, value: "6 songs")
    }

    @MainActor
    func testSelectingSeveralSongsSharesOneContextGrid() {
        let app = openLibrary()
        app.buttons["Edit contexts"].tap()
        XCTAssertTrue(app.staticTexts["Contexts"].waitForExistence(timeout: 5))
        app.buttons["Carrier Wave, Static Hotel"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chip.work"].waitForExistence(timeout: 5))
        attach(app, "Contexts, one song open")
        app.buttons["Select songs"].tap()
        app.buttons["Carrier Wave, Static Hotel"].tap()
        app.buttons["Corner Table, Pilar Voss"].tap()
        XCTAssertTrue(app.staticTexts["2"].waitForExistence(timeout: 5))
        let work = app.descendants(matching: .any)["chip.work"]
        expect(work, value: "On for some songs")
        attach(app, "Contexts, several songs")
        work.tap()
        expect(work, value: "On")
    }

    @MainActor
    func testFirstImportEndsOnItsResultsAndLeadsToContexts() {
        let app = launch("--sample-import")
        XCTAssertTrue(app.staticTexts["14 added"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Harbour demo.ogg"].exists)
        XCTAssertTrue(app.staticTexts["Not supported"].exists)
        attach(app, "First import results")
        app.buttons["Choose contexts for these songs"].tap()
        XCTAssertTrue(app.staticTexts["14"].waitForExistence(timeout: 5))
        expect(app.descendants(matching: .any)["chip.all"], value: "On")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["playlist.library"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["importResults"].exists)
    }

    @MainActor
    func testLaterImportsWaitInTheLibraryAndDuplicatesCanBeReplaced() {
        let app = openLibrary("--sample-import")
        let results = app.buttons["importResults"]
        XCTAssertTrue(results.waitForExistence(timeout: 20))
        attach(app, "Library after an import")
        results.tap()
        XCTAssertTrue(app.staticTexts["4 added"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Already here"].exists)
        attach(app, "Import results")
        app.buttons["Replace Slow Ferry"].tap()
        XCTAssertTrue(app.staticTexts["Already here"].waitForNonExistence(timeout: 10))
        app.buttons["Play these songs"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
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
    func testDisablingAContextWarnsOnlyTheFirstTime() {
        func openContexts(_ app: XCUIApplication) {
            let settings = app.buttons["openSettings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5))
            settings.tap()
            let title = app.navigationBars["Settings"]
            // The simulator sometimes drops the first tap after a launch.
            if !title.waitForExistence(timeout: 3) { settings.tap() }
            XCTAssertTrue(title.waitForExistence(timeout: 10))
            let contexts = app.buttons["activeContexts"]
            // Along the left edge, where the equalizer's sliders cannot catch the drag.
            for _ in 0..<5 where !contexts.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.7))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.35)))
            }
            contexts.tap()
            XCTAssertTrue(app.navigationBars["Active Contexts"].waitForExistence(timeout: 5))
        }
        func flip(_ toggle: XCUIElement) {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }

        var app = launch("-adaptationEnabled", "YES", "-contextDisablingAcknowledged", "NO")
        openContexts(app)
        var gym = app.switches["contextEnabled.gym"].firstMatch
        let warning = app.alerts["Turn off this context?"]
        XCTAssertTrue(gym.waitForExistence(timeout: 5))
        if gym.value as? String == "0" { flip(gym) } // left off by an interrupted run
        expect(gym, value: "1")
        flip(gym)
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        attach(app, "Context warning")
        warning.buttons["Cancel"].tap()
        expect(gym, value: "1")
        flip(gym)
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        warning.buttons["Turn Off"].tap()
        expect(gym, value: "0")
        attach(app, "Active contexts")
        app.terminate()

        app = launch("-adaptationEnabled", "YES")
        openContexts(app)
        gym = app.switches["contextEnabled.gym"].firstMatch
        expect(gym, value: "0")
        flip(gym)
        expect(gym, value: "1")
        flip(gym)
        expect(gym, value: "0")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        flip(gym)
        expect(gym, value: "1")
    }

    @MainActor
    func testLiquidGlassSettingSurvivesARelaunch() {
        let app = launch("--sample-library")
        func setGlass(_ on: Bool) {
            let settings = app.buttons["openSettings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5))
            settings.tap()
            let glass = app.switches["Liquid Glass"].firstMatch
            XCTAssertTrue(glass.waitForExistence(timeout: 10))
            if (glass.value as? String == "1") != on {
                glass.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            }
            expect(glass, value: on ? "1" : "0")
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Play"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        setGlass(true)
        attach(app, "Player in glass")
        app.terminate()
        app.launch()
        app.buttons["openSettings"].tap()
        expect(app.switches["Liquid Glass"].firstMatch, value: "1")
        attach(app, "Glass setting")
        app.buttons["Done"].firstMatch.tap()
        setGlass(false)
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
