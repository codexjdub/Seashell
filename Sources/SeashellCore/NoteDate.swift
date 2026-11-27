import Foundation

/// When a note was last edited, as the notes list shows it, the way Notes
/// does: the time for today, "Yesterday", the weekday within the last week,
/// and the date in numbers before that (or for a date still to come, from a
/// Mac whose clock runs ahead).
public enum NoteDate {
    public static func short(_ date: Date, now: Date = .now, calendar: Calendar = .current,
                             locale: Locale = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        switch days {
        case 0: return date.formatted(style.hour().minute())
        case 1: return "Yesterday"
        case 2..<7: return date.formatted(style.weekday(.wide))
        default: return date.formatted(style.month(.defaultDigits).day().year(.twoDigits))
        }
    }

    /// The full date and time, for the row's tooltip.
    public static func full(_ date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                        calendar: calendar, timeZone: calendar.timeZone))
    }
}
