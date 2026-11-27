import Foundation
import Testing
@testable import SeashellCore

struct NoteDateTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let locale = Locale(identifier: "en_US")

    /// Thursday 26 November 2026, 3 pm.
    private var now: Date { date(2026, 11, 26, 15, 0) }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// The date as the list shows it, with the narrow space macOS puts before AM and PM made plain.
    private func shown(_ date: Date) -> String {
        NoteDate.short(date, now: now, calendar: calendar, locale: locale).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    @Test func todayShowsTheTime() {
        #expect(shown(date(2026, 11, 26, 0, 5)) == "12:05 AM")
        #expect(shown(date(2026, 11, 26, 14, 59)) == "2:59 PM")
    }

    @Test func laterTodayStillShowsTheTime() {
        #expect(shown(date(2026, 11, 26, 23, 0)) == "11:00 PM")
    }

    @Test func yesterday() {
        #expect(shown(date(2026, 11, 25, 23, 59)) == "Yesterday")
        #expect(shown(date(2026, 11, 25, 0, 0)) == "Yesterday")
    }

    @Test func theWeekdayWithinTheLastWeek() {
        #expect(shown(date(2026, 11, 24, 12, 0)) == "Tuesday")
        #expect(shown(date(2026, 11, 20, 0, 0)) == "Friday")
    }

    @Test func olderShowsTheDateInNumbers() {
        #expect(shown(date(2026, 11, 19, 23, 59)) == "11/19/26")
        #expect(shown(date(2026, 10, 18, 17, 7)) == "10/18/26")
        #expect(shown(date(2025, 1, 2, 9, 0)) == "1/2/25")
    }

    @Test func aDayStillToComeShowsTheDate() {
        #expect(shown(date(2026, 11, 27, 9, 0)) == "11/27/26")
    }

    @Test func theTooltipShowsTheFullDate() {
        let full = NoteDate.full(date(2026, 10, 18, 17, 7), calendar: calendar, locale: locale)
        #expect(full.replacingOccurrences(of: "\u{202F}", with: " ") == "Oct 18, 2026 at 5:07 PM")
    }
}
