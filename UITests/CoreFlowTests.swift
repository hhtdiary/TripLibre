import XCTest

/// Baseline flows (issue #64): every tab, trip and visit details, map layers, Settings › Export.
/// They also check that the controls VoiceOver users depend on are reachable by their labels.
final class CoreFlowTests: HHTUITestCase {
    func testEveryTabOpens() {
        waitForNavigationTitle("Today")
        for (tab, title) in [("Timeline", "Timeline"), ("Map", "Map"), ("Stats", "Stats"), ("Places", "Places"), ("Today", "Today")] {
            openTab(tab)
            waitForNavigationTitle(title)
            XCTAssertTrue(app.buttons["tab-\(tab)"].isSelected, "\(tab) tab is announced as selected")
        }
    }

    func testTripDetailOpensAndCloses() {
        showYesterday()
        reveal(tripRows.firstMatch)
        tripRows.firstMatch.tap()
        waitForNavigationTitle("Trip")
        dismissSheet()
        XCTAssertTrue(tripRows.firstMatch.waitForExistence(timeout: 5))
    }

    func testVisitDetailOpensAndCloses() {
        showYesterday()
        reveal(visitRows.firstMatch)
        visitRows.firstMatch.tap()
        waitForNavigationTitle("Visit")
        dismissSheet()
        XCTAssertTrue(visitRows.firstMatch.waitForExistence(timeout: 5))
    }

    func testCalendarControlsAreLabelled() {
        waitForNavigationTitle("Today")
        for label in ["Settings", "Previous week", "Next week"] {
            XCTAssertTrue(app.buttons[label].exists, "\(label) button")
        }
        XCTAssertFalse(app.buttons["Next week"].isEnabled, "can't go past today")
        XCTAssertTrue(dayButton(daysAgo: 0).isSelected)
        XCTAssertFalse(app.buttons["Back to today"].exists)
    }

    /// Issue #139: pull down for the month, tap a day to fold it again.
    func testCalendarPullsDownIntoTheMonth() {
        waitForNavigationTitle("Today")
        let title = app.buttons["calendarTitle"]
        let grab = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grab.press(forDuration: 0.05, thenDragTo: grab.withOffset(CGVector(dx: 0, dy: 220)))
        XCTAssertTrue(app.buttons["Previous month"].waitForExistence(timeout: 5), "unfolded")
        app.buttons["Previous month"].tap()
        XCTAssertTrue(app.buttons["Next month"].isEnabled)
        chooseDay(daysAgo: 40)
        XCTAssertTrue(app.buttons["Previous week"].waitForExistence(timeout: 5), "folded again")
        XCTAssertTrue(dayButton(daysAgo: 40).isSelected)
        app.buttons["Back to today"].tap()
        waitForNavigationTitle("Today")
        XCTAssertTrue(dayButton(daysAgo: 0).isSelected)
    }

    func testTimelineCalendarOpensADay() {
        openTab("Timeline")
        waitForSeededContent(text(containing: " trips · "), "day rows")
        let day = dayButton(daysAgo: 1)
        if !day.exists { app.buttons["Previous month"].tap() }
        day.tap()
        XCTAssertTrue(app.buttons["openDay"].waitForExistence(timeout: 5), "day summary under its week")
        app.buttons["openDay"].tap()
        XCTAssertTrue(app.buttons["calendarTitle"].waitForExistence(timeout: 5), "the day opens")
    }

    func testFindTripsRange() {
        openTab("Timeline")
        waitForSeededContent(text(containing: " trips · "), "day rows")
        text(containing: "Find trips").tap()
        waitForNavigationTitle("Find trips")
        let summary = app.descendants(matching: .any).matching(identifier: "rangeSummary").firstMatch
        app.buttons["Previous month"].tap()
        // the 10th to the 12th of last month: one row or two, but always there
        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'day-' AND (identifier ENDSWITH '-10' OR identifier ENDSWITH '-12')"))
        let first = days.element(boundBy: 0), last = days.element(boundBy: 1)
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(summary.label.contains("Now tap the last day"), summary.label)
        last.tap()
        XCTAssertTrue(summary.label.contains("3 days"), summary.label)
        first.press(forDuration: 0.05, thenDragTo: app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '-14'")).firstMatch)
        XCTAssertTrue(summary.label.contains("3 days"), "dragging the first end past the last one: 12th to 14th; \(summary.label)")

        // a day to come can't be chosen: tapping it leaves the range alone (none is shown on the last day of a month)
        app.buttons["Next month"].tap()
        let ahead = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'day-' AND enabled == NO")).firstMatch
        if ahead.waitForExistence(timeout: 2) {
            let before = summary.label
            ahead.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(summary.label, before, "tapped \(ahead.label)")
        }
    }

    func testMapLayersMenu() {
        openTab("Map")
        waitForNavigationTitle("Map")
        app.buttons["Map layers"].tap()
        XCTAssertTrue(app.switches["Routes"].waitForExistence(timeout: 5) || app.buttons["Routes"].exists)
    }

    func testSettingsExport() {
        waitForNavigationTitle("Today")
        app.buttons["Settings"].tap()
        waitForNavigationTitle("Settings")
        let export = app.buttons["Create export"]
        reveal(export)
        export.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Share '")).firstMatch.waitForExistence(timeout: 30),
                      "export finished and offers to share")
        dismissSheet()
    }
}
