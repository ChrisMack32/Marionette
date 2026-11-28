// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// A monitor attached to the simulator. XCUITest cannot attach one, so the monitor tests run only
/// from `Scripts/external-display.sh` (`MARIONETTE_EXTERNAL_DISPLAY=1`), which powers display 2 on
/// about 20 s after the test starts: the simulator does not reliably report a monitor already on
/// at launch.
final class ExternalDisplayTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testViewMenuSwitchesBetweenExternalOnlyAndMirror() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MARIONETTE_EXTERNAL_DISPLAY"] == "1", "run through Scripts/external-display.sh")
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-MarionetteScenario", "two-displays"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // On a phone, External Only is where a session starts when a monitor is there.
        XCTAssertTrue(app.element("external-only-trackpad").waitForExistence(timeout: 45), "the monitor did not reach the app")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))
        XCTAssertFalse(app.buttons["toggle-input-mode"].isEnabled, "the picture is on the monitor: trackpad only")

        app.openViewMenu()
        app.buttons["Both Displays"].waitToExist().tap()
        XCTAssertTrue(app.element("external-only-trackpad").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"), "the user's own input mode comes back")
        XCTAssertTrue(app.buttons["toggle-input-mode"].isEnabled)

        app.openViewMenu()
        app.buttons["Mirror This Device"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"))

        app.openViewMenu()
        app.buttons["External Display Only"].waitToExist().tap()
        app.element("external-only-trackpad").waitToExist()
    }

    /// iPad: another display of the session in a window of its own (with Stage Manager on an
    /// extended display, windows are the way onto the monitor).
    @MainActor
    func testOtherDisplayInANewWindowOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "windows of their own are an iPad feature")
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-MarionetteScenario", "two-displays"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openDisplayWindow()
        app.element("display-window").waitToExist(20)
    }
}
