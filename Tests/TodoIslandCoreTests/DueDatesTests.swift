import Foundation
import Testing
@testable import TodoIslandCore

struct DueDatesTests {
    private var calendar: Calendar { .shanghai }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func todayIsMidnightInTheGivenCalendar() {
        let now = date(2026, 12, 6)
        #expect(DueDates.today(now, calendar: calendar) == calendar.startOfDay(for: now))
    }

    @Test func tomorrowCrossesTheMonthAndYear() {
        #expect(DueDates.tomorrow(date(2026, 12, 31), calendar: calendar) == date(2027, 1, 1, hour: 0))
    }

    @Test func nextWeekIsTheSameWeekdaySevenDaysOut() {
        // A Sunday: "next week" must not collapse onto tomorrow (Monday).
        #expect(DueDates.nextWeek(date(2026, 12, 6), calendar: calendar) == date(2026, 12, 13, hour: 0))
        #expect(DueDates.nextWeek(date(2026, 12, 28), calendar: calendar) == date(2027, 1, 4, hour: 0))
    }

    @Test func monthPageFollowsTheFirstWeekday() {
        // December 2026 starts on a Tuesday.
        var monday = calendar
        monday.firstWeekday = 2
        let page = DueDates.monthPage(containing: date(2026, 12, 6), calendar: monday)
        #expect(page.leading == 1)
        #expect(page.days.count == 31)
        #expect(page.days.first == date(2026, 12, 1, hour: 0))
        #expect(page.days.last == date(2026, 12, 31, hour: 0))

        var sunday = calendar
        sunday.firstWeekday = 1
        #expect(DueDates.monthPage(containing: date(2026, 12, 6), calendar: sunday).leading == 2)
        #expect(DueDates.monthPage(containing: date(2028, 2, 10), calendar: monday).days.count == 29)
    }
}
