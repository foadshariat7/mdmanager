import Foundation

public struct TaskItem: Identifiable, Sendable, Equatable {
    public var id: String { "\(url.path)#\(line)" }
    public let url: URL
    /// 1-based line in the full source.
    public let line: Int
    /// Task text with the due-date and priority markers removed.
    public let text: String
    public let done: Bool
    public let due: Date?
    public let highPriority: Bool
    public let indent: Int
}

/// Reads and toggles GitHub-style tasks (`- [ ] text`), ignoring fenced code.
/// Due dates: `📅 2026-11-10`, `due:2026-11-10`, or `@2026-11-10`. High priority: `!!`, `!high`, or `⏫`.
public enum TaskParser {
    private static let taskLine = try! NSRegularExpression(pattern: "^(\\s*)[-*+] \\[([ xX])\\] (.*)$")
    private static let duePattern = try! NSRegularExpression(pattern: "(?:📅\\s?|\\bdue:\\s?|(?<![\\w@])@)(\\d{4}-\\d{2}-\\d{2})")
    private static let priorityPattern = try! NSRegularExpression(pattern: "(?:^|\\s)(?:!!|!high|⏫)(?=\\s|$)", options: .caseInsensitive)

    public static func tasks(in source: String, url: URL, calendar: Calendar = .current) -> [TaskItem] {
        var result: [TaskItem] = []
        forEachTaskLine(in: source) { lineNumber, line, match in
            let ns = line as NSString
            let indent = match.range(at: 1).length
            let done = ns.substring(with: match.range(at: 2)) != " "
            var text = ns.substring(with: match.range(at: 3))
            var due: Date?
            if let dueMatch = duePattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                let value = (text as NSString).substring(with: dueMatch.range(at: 1))
                due = parseDate(value, calendar: calendar)
                text = (text as NSString).replacingCharacters(in: dueMatch.range, with: "")
            }
            let textRange = NSRange(location: 0, length: (text as NSString).length)
            let high = priorityPattern.firstMatch(in: text, range: textRange) != nil
            text = priorityPattern.stringByReplacingMatches(in: text, range: textRange, withTemplate: " ")
            text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            result.append(TaskItem(url: url, line: lineNumber, text: text, done: done, due: due, highPriority: high, indent: indent))
        }
        return result
    }

    /// Flips `[ ]` ↔ `[x]` on `line` (1-based). Returns nil if that line is not a task.
    public static func toggle(_ source: String, line target: Int) -> String? {
        var found: NSRange?
        var foundLine: String?
        forEachTaskLine(in: source) { lineNumber, line, match in
            if lineNumber == target { found = match.range(at: 2); foundLine = line }
        }
        guard let range = found, let line = foundLine else { return nil }
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        var lines = ProseScanner.lines(of: source).map(String.init)
        let current = (line as NSString).substring(with: range)
        lines[target - 1] = (line as NSString).replacingCharacters(in: range, with: current == " " ? "x" : " ")
        return lines.joined(separator: newline) + (source.hasSuffix("\n") ? newline : "")
    }

    public static func parseDate(_ value: String, calendar: Calendar = .current) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func forEachTaskLine(in source: String, _ body: (Int, String, NSTextCheckingResult) -> Void) {
        let offset = FrontMatter(source).bodyLineOffset
        var fence: String?
        for (index, sub) in ProseScanner.lines(of: source).enumerated() where index >= offset {
            let line = String(sub)
            let trimmed = line.drop { $0 == " " }
            if line.count - trimmed.count < 4, let marker = ["```", "~~~"].first(where: { trimmed.hasPrefix($0) }) {
                if fence == nil { fence = marker } else if fence == marker { fence = nil }
                continue
            }
            guard fence == nil,
                  let match = taskLine.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
            else { continue }
            body(index + 1, line, match)
        }
    }
}
