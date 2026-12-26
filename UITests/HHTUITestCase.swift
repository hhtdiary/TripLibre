import UIKit
import XCTest

/// Launches the app on a fresh demo database (`-hhtUITest`, see AppModel.isUITest): three days of synthetic
/// Philadelphia travel, onboarding skipped, no location collection. Yesterday always has trips and visits.
class HHTUITestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // `-appLanguage en`: the in-app language choice (Settings, or the welcome screen's menu) is saved on the
        // simulator and would otherwise outlive the test that made it
        app.launchArguments += ["-hhtUITest", "YES", "-onboarded", "YES", "-hhtTab", "0", "-appLanguage", "en",
                                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    // MARK: navigation

    func openTab(_ title: String) {
        let tab = app.buttons["tab-\(title)"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "tab \(title)")
        tab.tap()
    }

    /// Today → yesterday, waiting until inference has turned the demo points into diary rows.
    func showYesterday() {
        chooseDay(daysAgo: 1)
        waitForSeededContent(tripRows.firstMatch, "yesterday's trips")
    }

    /// A day's button in whichever calendar is on screen.
    func dayButton(daysAgo n: Int) -> XCUIElement {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return app.buttons["day-" + f.string(from: Calendar.current.date(byAdding: .day, value: -n, to: Date()) ?? Date())]
    }

    /// Picks a day on Today's calendar, unfolding the month (and earlier ones) when it isn't in the week on screen.
    func chooseDay(daysAgo n: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["calendarTitle"].waitForExistence(timeout: 10), "calendar on Today", file: file, line: line)
        let day = dayButton(daysAgo: n)
        if !day.exists && app.buttons["Previous week"].exists { app.buttons["calendarTitle"].tap() }
        for _ in 0..<3 where !day.waitForExistence(timeout: 2) { app.buttons["Previous month"].tap() }
        XCTAssertTrue(day.waitForExistence(timeout: 5), "\(n) days ago on the calendar", file: file, line: line)
        day.tap()
    }

    /// Screens show their title at once but fill in only after the launch-time inference run turns the demo points
    /// into trips, visits and places. Wait for something that only exists afterwards, so audits see populated screens.
    /// If it's still missing once inference has had time, scroll down to look for it (on the day screen the rows sit
    /// below the cost prompt, banner and map, and a List only builds the rows near the screen), then back to the top,
    /// so the audit and the next step start there.
    func waitForSeededContent(_ element: XCUIElement, _ what: String, firstWait: TimeInterval = 20,
                              file: StaticString = #filePath, line: UInt = #line) {
        var found = element.waitForExistence(timeout: firstWait)
        var scrolled = 0
        while !found && scrolled < 12 {
            scrollDown()
            scrolled += 1
            found = element.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(found, "\(what) never appeared; demo inference unfinished?", file: file, line: line)
        for _ in 0..<scrolled { scrollUp() }
    }

    func text(containing s: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    func element(labelContaining s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    var tripRows: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "tripRow") }
    var visitRows: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "visitRow") }

    /// Scrolls until `element` sits fully above the floating tab bar (or the bottom of a sheet). XCUITest's own
    /// "scroll to visible" stops as soon as the element's centre is on screen, where the tab bar would take the tap.
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let limit = visibleBottom
        for _ in 0..<10 where !element.exists || element.frame.maxY > limit {
            scrollDown()
        }
        // a List drops the rows it has scrolled past, so an element above the screen isn't found on the way down
        for _ in 0..<20 where !element.exists { scrollUp() }
        // Today's calendar stays put while the diary scrolls under it, and a tap there would land on the calendar
        for _ in 0..<10 where element.exists && element.frame.minY < visibleTop {
            scrollDown(by: -120)
        }
        XCTAssertTrue(element.exists && element.frame.maxY <= limit, "couldn't scroll \(element) into view", file: file, line: line)
    }

    /// Bottom of the area not covered by the floating tab bar (or of a sheet). Not `isHittable`: right after a sheet
    /// closes the bar can read as not hittable, and `reveal` then left rows under it, where a tap hits a tab.
    private var visibleBottom: CGFloat {
        let tabBar = app.buttons["tab-Today"]
        return (tabBar.exists ? tabBar.frame.minY - 12 : app.windows.firstMatch.frame.maxY) - 24
    }

    /// Bottom of the calendar pinned above the diary on Today; the top of the screen anywhere else.
    private var visibleTop: CGFloat {
        guard app.buttons["calendarTitle"].exists else { return 0 }
        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'day-'"))
        return days.firstMatch.exists ? days.firstMatch.frame.maxY + 32 : 0
    }

    /// Drags the content up by 250 pt (down, if negative), in the left margin: the middle of the day screen is a map, which would pan
    /// instead of scrolling. Holding at the end stops it there, so it doesn't fling on under the next tap.
    private func scrollDown(by distance: CGFloat = 250) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 8, dy: visibleBottom - 20 + min(0, distance)))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)), withVelocity: .slow,
                    thenHoldForDuration: 0.2)
    }

    private func scrollUp() {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 8, dy: visibleBottom - 270))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 250)), withVelocity: .slow,
                    thenHoldForDuration: 0.2)
    }

    /// Taps the day's spend card and waits for Spending. Right after a cost is saved the day list can reload and jump
    /// back to the top between `reveal` and the tap, which then lands on the tab bar; so reveal and tap again.
    func openSpending(file: StaticString = #filePath, line: UInt = #line) {
        let card = app.descendants(matching: .any).matching(identifier: "daySpend").firstMatch
        let spending = app.navigationBars["Spending"]
        for attempt in 1...3 {
            reveal(card)
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
            if spending.waitForExistence(timeout: 5) { return }
            if Self.logsScreenshots { logScreenshot("tap \(attempt) on the spend card didn't open Spending") }
        }
        XCTFail("screen Spending", file: file, line: line)
    }

    func dismissSheet(_ button: String = "Done") {
        let done = app.navigationBars.buttons[button].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5), "\(button) button")
        done.tap()
        // until the sheet has gone, the screen under it (and its tab bar) isn't in the accessibility tree, and reveal()
        // would measure against the window's bottom and leave rows under the tab bar
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "sheet closes")
    }

    /// Closes a sheet shown over another sheet (the tutorial's real pages open over Settings, whose Done stays in
    /// the tree under them), so it waits for this sheet's own bar to go.
    func dismissSheet(titled title: String, button: String = "Done") {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "screen \(title)")
        bar.buttons[button].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5), "\(title) closes")
    }

    /// For sheets that close themselves (e.g. Add a cost on Save); see dismissSheet for why it matters.
    func waitForSheetToClose(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: 5), "\(title) closes", file: file, line: line)
    }

    func waitForNavigationTitle(_ title: String, timeout: TimeInterval = 10) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: timeout), "screen \(title)")
    }

    // MARK: screenshots in the log

    /// CI sets `TEST_RUNNER_HHT_LOG_SCREENSHOTS=1` (xcodebuild hands it to the tests without the prefix): each failure
    /// then also prints a screenshot to the log, base64-encoded, for when the .xcresult bundle isn't at hand.
    static let logsScreenshots = ProcessInfo.processInfo.environment["HHT_LOG_SCREENSHOTS"] == "1"

    override func record(_ issue: XCTIssue) {
        if Self.logsScreenshots { logScreenshot("failure") }
        super.record(issue)
    }

    /// Prints the screen (at 1x, JPEG) or, given a frame in points, that part of it (at 2x, PNG, so colours are exact)
    /// as one `[screenshot <name>] <base64>` line.
    func logScreenshot(_ name: String, crop: CGRect? = nil) {
        let shot = XCUIScreen.main.screenshot().image
        let bounds = CGRect(origin: .zero, size: shot.size)
        let rect = crop.map { $0.insetBy(dx: -8, dy: -8).intersection(bounds) } ?? bounds
        guard !rect.isEmpty else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = crop == nil ? 1 : 2
        let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            shot.draw(at: CGPoint(x: -rect.minX, y: -rect.minY))
        }
        guard let data = crop == nil ? image.jpegData(compressionQuality: 0.6) : image.pngData() else { return }
        print("[screenshot \(name)] \(data.base64EncodedString())")
    }
}
