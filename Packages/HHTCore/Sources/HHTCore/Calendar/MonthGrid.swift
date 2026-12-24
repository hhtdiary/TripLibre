import Foundation

/// The whole weeks that cover one month, for the app's calendars (issue #139). Days are local midnights; the first and
/// last week also hold days of the neighbouring months. Follows the calendar's first weekday.
public struct MonthGrid: Equatable, Sendable {
    /// Midnight on the first of the month.
    public let month: Date
    public let weeks: [[Date]]
    private let calendar: Calendar

    public init(containing day: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        let first = Self.firstOfMonth(day, calendar: calendar)
        month = first
        let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let rows = (lead + days + 6) / 7
        weeks = (0..<rows).map { r in
            (0..<7).map { c in
                // step in calendar days, not seconds: a week with a clock change isn't 7 × 24 h
                calendar.startOfDay(for: calendar.date(byAdding: .day, value: r * 7 + c - lead, to: first) ?? first)
            }
        }
    }

    public static func firstOfMonth(_ day: Date, calendar: Calendar = .current) -> Date {
        calendar.date(from: calendar.dateComponents([.era, .year, .month], from: day)) ?? calendar.startOfDay(for: day)
    }

    public func contains(_ day: Date) -> Bool { calendar.isDate(day, equalTo: month, toGranularity: .month) }

    /// The row that shows `day`, including the neighbouring months' days in the first and last week.
    public func weekIndex(of day: Date) -> Int? {
        weeks.firstIndex { week in week.contains { calendar.isDate($0, inSameDayAs: day) } }
    }

    /// The month's own day at a grid position; nil outside the grid and on the neighbouring months' cells (a tap there).
    public func ownDay(row: Int, column: Int) -> Date? {
        guard weeks.indices.contains(row), (0..<7).contains(column) else { return nil }
        let d = weeks[row][column]
        return contains(d) ? d : nil
    }

    /// The month's own day at a grid position, clamped to the grid and to the month (a finger dragged past an edge).
    public func day(row: Int, column: Int) -> Date {
        let d = weeks[min(max(row, 0), weeks.count - 1)][min(max(column, 0), 6)]
        if contains(d) { return d }
        let own = weeks.joined().filter(contains)
        return (d < month ? own.first : own.last) ?? month
    }
}

/// A span of whole days picked on a calendar: painted with a finger, or tapped first day then last day (issue #139).
public struct DayRangeSelection: Equatable, Sendable {
    public private(set) var start: Date
    public private(set) var end: Date
    /// The first day has been tapped; the next tap sets the last one.
    public private(set) var awaitingEnd = false

    public init(_ a: Date, _ b: Date, calendar: Calendar = .current) {
        let x = calendar.startOfDay(for: a), y = calendar.startOfDay(for: b)
        start = min(x, y)
        end = max(x, y)
    }

    public func contains(_ day: Date) -> Bool { day >= start && day <= end }

    public func dayCount(calendar: Calendar = .current) -> Int {
        (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    /// First tap starts a new range on that day, second tap completes it, in either order.
    public mutating func tap(_ day: Date) {
        if awaitingEnd {
            paint(from: start, to: day)
        } else {
            start = day
            end = day
            awaitingEnd = true
        }
    }

    /// The fixed end of a drag that begins on `day`: grabbing an end of the range moves that end, any other day starts
    /// a new range there.
    public func anchor(grabbing day: Date) -> Date {
        guard start != end else { return day }
        if day == start { return end }
        if day == end { return start }
        return day
    }

    public mutating func paint(from anchor: Date, to day: Date) {
        start = min(anchor, day)
        end = max(anchor, day)
        awaitingEnd = false
    }
}
