#if os(iOS)
import XCTest

/// The iOS touch gestures: tap toggles the transport, double-tap either
/// half seeks ±10 s, and the centre play/pause/skip cluster
/// (`PlayerTouchTransportCluster`).
final class TouchPlayerUITests: PlayerUITestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testTouchGrammarSeeksAndTogglesPlayback() throws {
        // An H.264 episode the simulator direct-plays.
        let app = launchPlayer(
            title: "touch-grammar-regression",
            extraArguments: [
                "-debug.regressionFindEpisodeWithSuccessor", "YES",
                "-debug.regressionRequireDirectH264Successor", "YES",
            ]
        )
        try requireRegressionFixture(in: app)
        waitForState(in: app, timeout: 45) { $0.int("ready") == 1 && $0.int("buffering") == 0 }
        let startTime = state(in: app).double("time")
        waitForState(in: app, timeout: 8) { $0.double("time") > startTime + 2 }

        // The iOS state probe is a 1pt overlay. Use the window for touches.
        let surface = app.windows.allElementsBoundByIndex.first { $0.frame.width > 100 && $0.frame.height > 100 }!
        let playPause = app.buttons["player.playPause"]

        // The double-tap recognizer delays a single tap ~0.3 s, hence the poll.
        // XCTest still sees opacity-hidden buttons, so check the probe instead.
        func revealTransportIfNeeded() {
            guard state(in: app).int("transport") != 1 else { return }
            surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            waitForState(in: app, timeout: 3) { $0.int("transport") == 1 }
        }

        revealTransportIfNeeded()
        // A slow simulator can land a tap after auto-hide. Retry only while
        // still playing, so a retry never undoes the pause.
        for _ in 0..<3 {
            if state(in: app).int("paused") == 1 { break }
            revealTransportIfNeeded()
            tapCenter(of: playPause)
        }
        waitForState(in: app, timeout: 5) { $0.int("paused") == 1 }
        attachFullScreenshot(named: "touch-transport")


        let beforeForwardSeek = state(in: app).double("time")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).doubleTap()
        attachFullScreenshot(named: "touch-double-tap")
        // The 0.7 s glyph may be gone before XCTest returns, so assert the seek.
        waitForState(in: app, timeout: 5) { $0.double("time") >= beforeForwardSeek + 8 }

        let beforeBackwardSeek = state(in: app).double("time")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).doubleTap()
        waitForState(in: app, timeout: 5) { $0.double("time") <= beforeBackwardSeek - 6 }

        // Seeking while paused stays paused.
        XCTAssertEqual(state(in: app).int("paused"), 1)
        let pausedTime = state(in: app).double("time")
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertLessThan(abs(state(in: app).double("time") - pausedTime), 0.8)

        revealTransportIfNeeded()
        let beforeSkipForward = state(in: app).double("time")
        tapCenter(of: app.buttons["player.skipForward"])
        waitForState(in: app, timeout: 5) { $0.double("time") >= beforeSkipForward + 8 }

        revealTransportIfNeeded()
        let beforeSkipBack = state(in: app).double("time")
        tapCenter(of: app.buttons["player.skipBack"])
        waitForState(in: app, timeout: 5) { $0.double("time") <= beforeSkipBack - 6 }

        revealTransportIfNeeded()
        let rail = app.descendants(matching: .any)["player.seek"]
        let start = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let end = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: end)
        waitForState(in: app, timeout: 8) { $0.double("lastScrub") > 100 && $0.int("scrubbing") == 0 }
        revealTransportIfNeeded()
        attachFullScreenshot(named: "touch-after-scrub")

        // Icon-only buttons still need VoiceOver labels.
        let playPauseLabel = playPause.label
        XCTAssertTrue(
            playPauseLabel == "Play" || playPauseLabel == "Pause",
            "unexpected play/pause label: \(playPauseLabel)"
        )
        XCTAssertEqual(app.buttons["player.skipBack"].label, "Back 10 seconds")
        XCTAssertEqual(app.buttons["player.skipForward"].label, "Forward 10 seconds")

        // Paused, the transport outlasts the 4 s dwell. Resuming re-arms auto-hide.
        Thread.sleep(forTimeInterval: 4.5)
        XCTAssertTrue(playPause.isHittable, "paused transport should remain available")
        tapCenter(of: playPause)
        waitForState(in: app, timeout: 5) { $0.int("paused") == 0 }

        func assertTransportAutoHides() throws {
            // The cluster must not move as it fades. One snapshot reads both
            // visibility and position. A fading button's hit point can fail.
            let centerY = playPause.frame.midY
            let fadeDeadline = Date().addingTimeInterval(6)
            while Date() < fadeDeadline {
                let hierarchy = try app.snapshot()
                let probe = elementSnapshot("player.regression.state", in: hierarchy)
                let visibility = RegressionState(probe?.value as? String ?? "")
                if visibility.int("transport") == 0 { break }
                let button = try XCTUnwrap(elementSnapshot("player.playPause", in: hierarchy))
                XCTAssertLessThan(abs(button.frame.midY - centerY), 2,
                                  "center controls moved while fading out")
                Thread.sleep(forTimeInterval: 0.05)
            }
            waitForState(in: app, timeout: 1) {
                $0.int("transport") == 0 && $0.int("paused") == 0 && $0.int("panel") == 0
            }
            // The toolbar leaves the hierarchy. The opacity overlays do not.
            for identifier in ["player.close", "player.info"] {
                XCTAssertTrue(app.buttons[identifier].waitForNonExistence(timeout: 1),
                              "\(identifier) should auto-hide during playback")
            }
        }

        revealTransportIfNeeded()
        try assertTransportAutoHides()
        attachFullScreenshot(named: "touch-auto-hidden")

        // A tap after a completed auto-hide must reveal and hide again.
        revealTransportIfNeeded()
        XCTAssertTrue(app.buttons["player.skipBack"].isHittable)
        XCTAssertTrue(app.buttons["player.skipForward"].isHittable)
        attachFullScreenshot(named: "touch-revealed-again")
        try assertTransportAutoHides()

        revealTransportIfNeeded()
        app.buttons["player.close"].tap()
        let probe = app.descendants(matching: .any)["player.regression.state"]
        let deadline = Date().addingTimeInterval(10)
        while probe.exists && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertFalse(probe.exists, "Close should dismiss the player and its probe")
    }

    /// Swipe up opens the options panel. Swipe down minimizes into Picture
    /// in Picture, or closes where PiP is unavailable (the simulator).
    func testSwipesOpenThePanelAndMinimize() throws {
        let app = launchPlayer(
            title: "swipe-grammar-regression",
            extraArguments: [
                "-debug.regressionFindEpisodeWithSuccessor", "YES",
                "-debug.regressionRequireDirectH264Successor", "YES",
            ]
        )
        try requireRegressionFixture(in: app)
        waitForState(in: app, timeout: 45) { $0.int("ready") == 1 && $0.int("buffering") == 0 }
        let surface = app.windows.allElementsBoundByIndex.first { $0.frame.width > 100 && $0.frame.height > 100 }!

        // Start low, clear of the toolbar and centre cluster.
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
            .press(forDuration: 0.05, thenDragTo: surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        let tabs = app.descendants(matching: .any)["player.panel.tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5), "a swipe up should open the options panel")
        attachFullScreenshot(named: "touch-swipe-up-panel")
        app.buttons["player.panel.close"].tap()
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 5))

        let probe = app.descendants(matching: .any)["player.regression.state"]
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(probe.waitForNonExistence(timeout: 10), "a swipe down should minimize, which closes without PiP")
    }

    /// Presenting from inside a `NavigationStack` destination let the stack
    /// drop the destination and close the player a second later, so every
    /// screen requests playback from the tab root's host.
    func testPlayerStartedFromDetailPageStaysOpen() throws {
        let app = launchSignedIn()
        // iPad's adaptive tab controls are buttons outside a TabBar node.
        let home = app.buttons.matching(NSPredicate(format: "label == %@", "Home")).firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 30))
        let library = app.buttons.matching(NSPredicate(format: "label == %@", "Library")).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.view"].waitForExistence(timeout: 15))

        let poster = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'media.poster.'"))
            .firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 25), "the library grid should list at least one title")
        let itemID = poster.identifier.replacingOccurrences(of: "media.poster.", with: "")
        poster.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail.item.\(itemID)"].waitForExistence(timeout: 15))

        let play = app.buttons["Play"].exists ? app.buttons["Play"] : app.buttons["Resume"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "the detail page should offer Play")
        play.tap()

        let probe = app.descendants(matching: .any)["player.regression.state"]
        XCTAssertTrue(probe.waitForExistence(timeout: 30), "the player should present")
        waitForState(in: app, timeout: 45) { $0.int("ready") == 1 && $0.int("buffering") == 0 }
        let startTime = state(in: app).double("time")
        // Several times longer than the teardown took to fire.
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(probe.exists, "the player should still be up after its presentation settles")
        XCTAssertGreaterThan(state(in: app).double("time"), startTime, "playback should still be advancing")
        attachFullScreenshot(named: "touch-detail-page-player")
    }

    // MARK: - Helpers

    /// Pinching out fills the screen and pinching in fits the picture again,
    /// the toolbar button does the same without a gesture, and the choice
    /// is still there when the player opens again.
    func testAPinchFillsTheScreenAndTheChoiceIsKept() throws {
        // Upright, filling a phone would cut most of a 16:9 picture, so
        // nothing is on offer there.
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let fixture = [
            "-debug.regressionFindEpisodeWithSuccessor", "YES",
            "-debug.regressionRequireDirectH264Successor", "YES",
        ]
        let app = launchPlayer(title: "picture-scale-regression", extraArguments: fixture)
        try requireRegressionFixture(in: app)
        waitForState(in: app, timeout: 45) { $0.int("ready") == 1 && $0.int("buffering") == 0 }

        func surface(of app: XCUIApplication) -> XCUIElement {
            app.windows.allElementsBoundByIndex.first { $0.frame.width > 100 && $0.frame.height > 100 }!
        }
        func revealTransportIfNeeded() {
            guard state(in: app).int("transport") != 1 else { return }
            surface(of: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            waitForState(in: app, timeout: 3) { $0.int("transport") == 1 }
        }
        /// XCTest starts a pinch in from the window's corners. With the
        /// controls up those are the toolbar's own buttons, which keep their
        /// touches, so the bare picture is where a whole-window pinch in goes.
        func pinchInOnBarePicture(in app: XCUIApplication) {
            waitForState(in: app, timeout: 8) { $0.int("transport") == 0 }
            surface(of: app).pinch(withScale: 0.5, velocity: -2)
            waitForState(in: app, timeout: 5) { $0.string("scale") == "fit" && $0.double("zoom") == 1 }
        }

        // The choice belongs to the device, so the lane's reset keeps it,
        // and a run that failed midway may have left the screen filled.
        if state(in: app).string("scale") == "fill" {
            pinchInOnBarePicture(in: app)
        }
        XCTAssertEqual(state(in: app).string("scale"), "fit")
        attachFullScreenshot(named: "picture-scale-fit")

        // With the controls up, where two fingers land on the transport.
        revealTransportIfNeeded()
        surface(of: app).pinch(withScale: 2, velocity: 2)
        waitForState(in: app, timeout: 5) { $0.string("scale") == "fill" && $0.double("zoom") > 1.1 }
        attachFullScreenshot(named: "picture-scale-fill")
        // Filled means out to the screen's edges, past the safe area: the
        // layer is the whole window, and the picture is scaled to cover it.
        let filled = state(in: app)
        let window = surface(of: app).frame.size
        let layer = filled.string("pictureSurface").split(separator: "x").compactMap { Double($0) }
        let video = filled.string("video").split(separator: "x").compactMap { Double($0) }
        XCTAssertEqual(layer.count, 2)
        XCTAssertEqual(video.count, 2)
        XCTAssertEqual(layer[0], window.width, accuracy: 1)
        XCTAssertEqual(layer[1], window.height, accuracy: 1)
        let across = window.width / video[0]
        let down = window.height / video[1]
        XCTAssertEqual(filled.double("zoom"), max(across, down) / min(across, down), accuracy: 0.005)
        // A pinch is not the swipe down that minimizes: the player is still
        // here and still playing.
        let filledAt = state(in: app).double("time")
        waitForState(in: app, timeout: 8) { $0.double("time") > filledAt + 1 && $0.int("paused") == 0 }

        // Back in over the centre buttons, still with the controls up.
        revealTransportIfNeeded()
        app.buttons["player.playPause"].pinch(withScale: 0.5, velocity: -2)
        waitForState(in: app, timeout: 5) { $0.string("scale") == "fit" && $0.double("zoom") == 1 && $0.int("paused") == 0 }

        // And both ways on the bare picture.
        waitForState(in: app, timeout: 8) { $0.int("transport") == 0 }
        surface(of: app).pinch(withScale: 2, velocity: 2)
        waitForState(in: app, timeout: 5) { $0.string("scale") == "fill" && $0.double("zoom") > 1.1 }
        pinchInOnBarePicture(in: app)
        attachFullScreenshot(named: "picture-scale-fit-again")

        revealTransportIfNeeded()
        let button = app.buttons["player.pictureScale"]
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        XCTAssertEqual(button.label, "Zoom to Fill")
        button.tap()
        waitForState(in: app, timeout: 5) { $0.string("scale") == "fill" && $0.double("zoom") > 1.1 }
        revealTransportIfNeeded()
        XCTAssertEqual(app.buttons["player.pictureScale"].label, "Fit to Screen")
        attachFullScreenshot(named: "picture-scale-button")

        // Again without the reset the lane starts from, as a viewer's next
        // title would find it.
        app.terminate()
        let again = XCUIApplication.regression(
            extra: ["-debug.playbackHUD", "NO", "-debug.simulatorTranscode", "YES",
                    "-debug.benchSearchTerm", "picture-scale-regression"] + fixture,
            forwardFixtureServer: true
        )
        let reset = try XCTUnwrap(again.launchArguments.firstIndex(of: "-debug.regressionResetState"))
        again.launchArguments.removeSubrange(reset...reset + 1)
        again.launch()
        try requireRegressionFixture(in: again)
        waitForState(in: again, timeout: 45) { $0.int("ready") == 1 && $0.string("scale") == "fill" && $0.double("zoom") > 1.1 }

        // Leave the simulator as the other journeys expect it.
        pinchInOnBarePicture(in: again)
    }

    private func tapCenter(of button: XCUIElement) {
        // XCTest's activation point can fall outside a circular contentShape.
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func elementSnapshot(
        _ identifier: String,
        in snapshot: XCUIElementSnapshot
    ) -> XCUIElementSnapshot? {
        if snapshot.identifier == identifier { return snapshot }
        for child in snapshot.children {
            if let match = elementSnapshot(identifier, in: child) { return match }
        }
        return nil
    }
}
#endif
