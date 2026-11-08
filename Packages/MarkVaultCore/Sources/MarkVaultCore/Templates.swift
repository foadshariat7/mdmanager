import Foundation

/// Fills `{{title}}`, `{{date}}`, `{{time}}`, `{{weekday}}`, and `{{clipboard}}` in note templates.
/// Dates are ISO (`2026-11-08`) so they sort and link well in any language.
public enum TemplateEngine {
    /// Replaces `{{key}}` and `{{ key }}` placeholders; `{{date}}` is an ISO Gregorian date and `{{weekday}}` uses `locale`.
    /// Unknown placeholders stay.
    public static func expand(_ template: String, title: String, date: Date = .now, clipboard: String = "",
                              calendar: Calendar = .current, locale: Locale = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEE")
        let values = [
            "title": title,
            "date": DailyNote.name(for: date, calendar: calendar),
            "time": String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0),
            "weekday": formatter.string(from: date),
            "clipboard": clipboard
        ]
        var result = template
        for (key, value) in values {
            result = result.replacingOccurrences(of: "{{\(key)}}", with: value)
            result = result.replacingOccurrences(of: "{{ \(key) }}", with: value)
        }
        return result
    }
}

/// Names and default content for daily notes.
public enum DailyNote {
    /// Template for a new daily note: a date heading, the weekday, and empty Tasks and Notes sections.
    public static let defaultTemplate = "# {{date}}\n\n{{weekday}}\n\n## Tasks\n\n- [ ] \n\n## Notes\n\n"

    /// `2026-11-08`, always in the Gregorian calendar so names sort and match across locales.
    public static func name(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Suggestions for `[[` link autocompletion.
public enum NoteCompletion {
    /// Note titles matching what was typed after `[[`: prefix matches first, then other matches, then alphabetical.
    public static func matches(_ partial: String, titles: [String], limit: Int = 30) -> [String] {
        let needle = SearchNormalizer.normalize(partial.trimmingCharacters(in: .whitespaces))
        let scored = Set(titles).compactMap { title -> (Int, String)? in
            let normalized = SearchNormalizer.normalize(title)
            if needle.isEmpty { return (1, title) }
            if normalized.hasPrefix(needle) { return (0, title) }
            if normalized.contains(needle) { return (1, title) }
            return nil
        }
        return scored.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.localizedStandardCompare($1.1) == .orderedAscending }
            .prefix(limit).map(\.1)
    }
}
