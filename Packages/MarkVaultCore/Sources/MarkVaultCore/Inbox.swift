import Foundation

/// Builds the text appended by quick capture: entries go under a `## YYYY-MM-DD` heading for the day.
public enum Inbox {
    /// Returns `existing` (or a new note titled `title`) with `entry` added as a timed bullet or open task
    /// under today's heading, keeping its line endings.
    public static func appending(_ entry: String, asTask: Bool, to existing: String?, date: Date = .now,
                                 calendar: Calendar = .current, title: String = "Inbox") -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let lines = ProseScanner.lines(of: entry.trimmingCharacters(in: .whitespacesAndNewlines)).map(String.init)
        let first = (asTask ? "- [ ] " : "- \(time) ") + (lines.first ?? "")
        let rest = lines.dropFirst().map { $0.isEmpty ? "" : "  " + $0 }
        guard var text = existing, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "# \(title)\n\n## \(day)\n\n" + ([first] + rest).joined(separator: "\n") + "\n"
        }
        // Match the note's existing line endings so a CRLF inbox stays CRLF.
        let nl = ProseScanner.newlineStyle(of: text)
        let item = ([first] + rest).joined(separator: nl) + nl
        let lastHeading = ProseScanner.lines(of: text).last { $0.hasPrefix("## ") }
        if !ProseScanner.endsWithNewline(text) { text += nl }
        if lastHeading.map(String.init) != "## \(day)" { text += nl + "## \(day)" + nl + nl }
        return text + item
    }
}
