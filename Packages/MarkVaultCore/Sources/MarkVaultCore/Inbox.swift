import Foundation

/// Builds the text appended by quick capture: entries go under a `## YYYY-MM-DD` heading for the day.
public enum Inbox {
    public static func appending(_ entry: String, asTask: Bool, to existing: String?, date: Date = .now,
                                 calendar: Calendar = .current, title: String = "Inbox") -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let lines = ProseScanner.lines(of: entry.trimmingCharacters(in: .whitespacesAndNewlines)).map(String.init)
        let first = (asTask ? "- [ ] " : "- \(time) ") + (lines.first ?? "")
        let rest = lines.dropFirst().map { $0.isEmpty ? "" : "  " + $0 }
        let item = ([first] + rest).joined(separator: "\n") + "\n"

        guard var text = existing, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "# \(title)\n\n## \(day)\n\n" + item
        }
        let lastHeading = ProseScanner.lines(of: text).last { $0.hasPrefix("## ") }
        if !text.hasSuffix("\n") { text += "\n" }
        if lastHeading.map(String.init) != "## \(day)" { text += "\n## \(day)\n\n" }
        return text + item
    }
}
