import XCTest

/// The app's own dialog (issue #139), in each of its forms: confirm, hold to confirm, name something, and a message
/// that follows another dialog.
final class DialogFlowTests: HHTUITestCase {
    private var confirm: XCUIElement { app.descendants(matching: .any).matching(identifier: "dialogConfirm").firstMatch }
    private var cancel: XCUIElement { app.buttons["dialogCancel"] }

    private func openSettings() {
        waitForNavigationTitle("Today")
        app.buttons["Settings"].tap()
        waitForNavigationTitle("Settings")
    }

    func testRemoveVisitAsksFirst() {
        showYesterday()
        // not the day's first stop: that one has no trip before it, so nothing to join
        let row = visitRows.matching(NSPredicate(format: "label CONTAINS 'Dr. Lee' OR label CONTAINS 'Co-working'")).firstMatch
        reveal(row)
        let name = row.label
        row.tap()
        waitForNavigationTitle("Visit")
        let remove = app.buttons["This wasn't a stop"]
        reveal(remove)

        remove.tap()
        XCTAssertTrue(app.staticTexts["Remove this visit?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "dialogJoin").firstMatch.exists, "shows the trips it joins")
        logForReview("visit")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "Keep it closes the dialog")
        XCTAssertTrue(app.navigationBars["Visit"].exists, "and nothing else")

        remove.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "so does a tap outside it")
        XCTAssertTrue(app.navigationBars["Visit"].exists)

        remove.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        waitForSheetToClose("Visit")
        XCTAssertTrue(visitRows.matching(NSPredicate(format: "label == %@", name)).firstMatch.waitForNonExistence(timeout: 5), "\(name) is gone")
    }

    func testEraseHasToBeHeld() {
        openSettings()
        let erase = app.buttons["Erase all data…"]
        reveal(erase)
        erase.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        logForReview("erase")
        confirm.tap()
        XCTAssertFalse(confirm.waitForNonExistence(timeout: 2), "a tap doesn't erase")
        confirm.press(forDuration: 2.5)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "holding does")
        dismissSheet()
        openTab("Places")
        XCTAssertTrue(text(containing: "No places yet").waitForExistence(timeout: 10))
    }

    func testMessageFollowsADialog() {
        openSettings()
        let backup = app.buttons["Back up database now"]
        reveal(backup)
        backup.tap()
        XCTAssertTrue(text(containing: "in Files › TripLibre › Backups").waitForExistence(timeout: 10))
        logForReview("done")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        let delete = app.buttons["Delete backups…"]
        reveal(delete)
        delete.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        logForReview("backups")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Backups deleted"].waitForExistence(timeout: 5), "the result shows once the question has gone")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Settings"].exists)
    }

    func testNewBrandIsNamedInTheDialog() {
        openTab("Places")
        waitForSeededContent(text(containing: " visits · "), "place rows")
        let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dr. Lee'")).firstMatch
        reveal(tile)
        tile.tap()
        let add = app.buttons["Add to a brand…"]
        reveal(add)
        add.tap()
        app.buttons["New brand…"].tap()
        let field = app.textFields["dialogField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "ready to type")
        logForReview("brand")
        field.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        field.typeText("Clinic Group")
        confirm.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element(labelContaining: "Clinic Group").waitForExistence(timeout: 5), "the place is in the new brand")
    }

    private func logForReview(_ name: String) {
        if Self.logsScreenshots { sleep(1); logScreenshot("dialog \(name)") }
    }
}
