import Foundation

/// Word counts, goals, and daily writing streaks.
public enum WritingStats {
    /// Words in Markdown text, not counting front matter or syntax-only tokens (#, -, >, |, ```).
    public static func words(in text: String) -> Int {
        FrontMatter(text).body.split(whereSeparator: { $0.isWhitespace }).filter { token in
            token.contains { $0.isLetter || $0.isNumber }
        }.count
    }

    /// The `goal:` word count from front matter, if any.
    public static func goal(in text: String) -> Int? {
        FrontMatter.fields(in: text)["goal"].flatMap { Int($0.filter(\.isNumber)) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// `yyyy-MM-dd` keys, so the log is stable across time zones and calendars.
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        DailyNote.name(for: date, calendar: calendar)
    }

    /// Consecutive days, ending today (or yesterday if today has not reached the threshold yet),
    /// on which at least `threshold` words were written.
    public static func streak(log: [String: Int], today: Date = .now, threshold: Int, calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: today)
        if (log[dayKey(day, calendar: calendar)] ?? 0) < threshold {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var count = 0
        while (log[dayKey(day, calendar: calendar)] ?? 0) >= threshold {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }
}
