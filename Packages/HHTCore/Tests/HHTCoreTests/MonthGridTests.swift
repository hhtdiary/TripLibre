import Foundation
import Testing
@testable import HHTCore

@Suite("Calendar grid and range (issue #139)")
struct MonthGridTests {
    static func calendar(firstWeekday: Int = 1) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        c.firstWeekday = firstWeekday
        return c
    }

    static func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        calendar().date(from: DateComponents(year: y, month: m, day: d, hour: h)) ?? .distantPast
    }

    @Test func coversTheMonthInWholeWeeks() {
        let g = MonthGrid(containing: Self.day(2026, 10, 22, 15), calendar: Self.calendar())
        #expect(g.month == Self.day(2026, 10, 1))
        #expect(g.weeks.count == 5)
        #expect(g.weeks.first?.first == Self.day(2026, 9, 27))
        #expect(g.weeks.last?.last == Self.day(2026, 10, 31))
        #expect(g.weekIndex(of: Self.day(2026, 10, 22, 9)) == 3)
        #expect(g.weekIndex(of: Self.day(2026, 9, 30)) == 0)
        #expect(g.weekIndex(of: Self.day(2026, 11, 1)) == nil)
    }

    @Test func followsTheFirstWeekday() {
        let g = MonthGrid(containing: Self.day(2026, 11, 5), calendar: Self.calendar(firstWeekday: 2))
        #expect(g.weeks.first?.first == Self.day(2026, 10, 26))   // Monday; 1 November is a Sunday
        #expect(g.weeks.count == 6)
        #expect(MonthGrid(containing: Self.day(2026, 2, 5), calendar: Self.calendar()).weeks.count == 4)
    }

    /// 8 March and 1 November 2026 have 23 and 25 hours in New York.
    @Test func daysAreMidnightsAcrossClockChanges() {
        let cal = Self.calendar()
        for m in [3, 11] {
            let days = MonthGrid(containing: Self.day(2026, m, 15), calendar: cal).weeks.flatMap { $0 }
            #expect(days.allSatisfy { $0 == cal.startOfDay(for: $0) })
            #expect(Set(days).count == days.count)
        }
    }

    @Test func positionsClampToTheMonth() {
        let g = MonthGrid(containing: Self.day(2026, 10, 1), calendar: Self.calendar())
        #expect(g.day(row: 3, column: 4) == Self.day(2026, 10, 22))
        #expect(g.day(row: 0, column: 0) == Self.day(2026, 10, 1))
        #expect(g.day(row: 99, column: 99) == Self.day(2026, 10, 31))
        #expect(MonthGrid(containing: Self.day(2026, 9, 1), calendar: Self.calendar()).day(row: 4, column: 6) == Self.day(2026, 9, 30))
    }

    @Test func onlyTheMonthsOwnCellsHaveADay() {
        let g = MonthGrid(containing: Self.day(2026, 10, 1), calendar: Self.calendar())
        #expect(g.ownDay(row: 3, column: 4) == Self.day(2026, 10, 22))
        #expect(g.ownDay(row: 0, column: 0) == nil)   // September's
        #expect(g.ownDay(row: 99, column: 0) == nil && g.ownDay(row: 0, column: -1) == nil && g.ownDay(row: 0, column: 7) == nil)
    }

    @Test func tappingTwoDaysMakesARangeInEitherOrder() {
        var r = DayRangeSelection(Self.day(2026, 9, 1), Self.day(2026, 9, 3), calendar: Self.calendar())
        r.tap(Self.day(2026, 10, 15))
        #expect(r.awaitingEnd && r.start == r.end)
        r.tap(Self.day(2026, 9, 28))
        #expect(!r.awaitingEnd && r.start == Self.day(2026, 9, 28) && r.end == Self.day(2026, 10, 15))
        #expect(r.dayCount(calendar: Self.calendar()) == 18)
    }

    @Test func draggingAnEndMovesThatEnd() {
        var r = DayRangeSelection(Self.day(2026, 10, 18, 13), Self.day(2026, 10, 12), calendar: Self.calendar())
        #expect(r.start == Self.day(2026, 10, 12) && r.end == Self.day(2026, 10, 18))
        r.paint(from: r.anchor(grabbing: r.end), to: Self.day(2026, 10, 21))
        #expect(r.start == Self.day(2026, 10, 12) && r.end == Self.day(2026, 10, 21))
        r.paint(from: r.anchor(grabbing: r.start), to: Self.day(2026, 10, 24))   // dragged past the other end
        #expect(r.start == Self.day(2026, 10, 21) && r.end == Self.day(2026, 10, 24))
        #expect(r.anchor(grabbing: Self.day(2026, 10, 5)) == Self.day(2026, 10, 5))
        #expect(r.contains(Self.day(2026, 10, 22)) && !r.contains(Self.day(2026, 10, 20)))
    }

    @Test func countsDaysAcrossAClockChange() {
        #expect(DayRangeSelection(Self.day(2026, 3, 7), Self.day(2026, 3, 9), calendar: Self.calendar()).dayCount(calendar: Self.calendar()) == 3)
    }
}
