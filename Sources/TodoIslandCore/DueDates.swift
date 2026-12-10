import Foundation

/// The island's quick due-date choices. Always local start-of-day dates, so a backend save and the
/// chip's "今天 / 明天" labels agree.
public enum DueDates {
    public static func today(_ now: Date = .now, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: now)
    }

    public static func tomorrow(_ now: Date = .now, calendar: Calendar = .current) -> Date {
        adding(days: 1, to: today(now, calendar: calendar), calendar: calendar)
    }

    /// Same weekday next week. Unlike "next Monday" it never lands on tomorrow (on a Sunday).
    public static func nextWeek(_ now: Date = .now, calendar: Calendar = .current) -> Date {
        adding(days: 7, to: today(now, calendar: calendar), calendar: calendar)
    }

    /// The month holding `date` as a calendar page: blank cells before the 1st (per the
    /// calendar's first weekday), then every day of the month at start of day.
    public static func monthPage(containing date: Date, calendar: Calendar = .current) -> (leading: Int, days: [Date]) {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let count = calendar.range(of: .day, in: .month, for: date)?.count else { return (0, []) }
        let first = calendar.startOfDay(for: month.start)
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return (leading, (0..<count).map { adding(days: $0, to: first, calendar: calendar) })
    }

    private static func adding(days: Int, to day: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: days, to: day) ?? day
    }
}
