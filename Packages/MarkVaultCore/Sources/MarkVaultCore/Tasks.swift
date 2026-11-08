import Foundation

/// A checkbox task found in a note.
public struct TaskItem: Identifiable, Sendable, Equatable {
    /// Note path and line, unique across the vault.
    public var id: String { "\(url.path)#\(line)" }
    /// The note that contains the task.
    public let url: URL
    /// 1-based line in the full source.
    public let line: Int
    /// Task text with the due-date and priority markers removed.
    public let text: String
    /// Whether the box is checked (`[x]` or `[X]`).
    public let done: Bool
    /// Due date from a `📅`, `due:`, or `@` date marker, or nil.
    public let due: Date?
    /// Whether the task is marked `!!`, `!high`, or `⏫`.
    public let highPriority: Bool
    /// Number of whitespace characters before the list marker, for nesting.
    public let indent: Int
    /// Fingerprint of the source line, so a toggle can refuse to act if the line changed since it was read.
    public let lineHash: String
}

/// Reads and toggles GitHub-style tasks (`- [ ] text`), ignoring fenced code.
/// Due dates: `📅 2026-11-10`, `due:2026-11-10`, or `@2026-11-10`. High priority: `!!`, `!high`, or `⏫`.
public enum TaskParser {
    static let taskLine = SafeRegex("^(\\s*)[-*+] \\[([ xX])\\] (.*)$")
    static let duePattern = SafeRegex("(?:📅\\s?|\\bdue:\\s?|(?<![\\w@])@)(\\d{4}-\\d{2}-\\d{2})")
    static let priorityPattern = SafeRegex("(?:^|\\s)(?:!!|!high|⏫)(?=\\s|$)", options: .caseInsensitive)

    /// Every task in `source` outside front matter and fenced code, in line order.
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
            result.append(TaskItem(url: url, line: lineNumber, text: text, done: done, due: due, highPriority: high,
                                   indent: indent, lineHash: lineHash(line)))
        }
        return result
    }

    /// Flips `[ ]` ↔ `[x]` on `line` (1-based). Returns nil if that line is not a task, or if `expectedHash`
    /// is given and the line no longer matches it (the note changed since the task was read).
    public static func toggle(_ source: String, line target: Int, expectedHash: String? = nil) -> String? {
        var box: NSRange?
        forEachTaskLine(in: source) { lineNumber, line, match in
            if lineNumber == target, expectedHash == nil || lineHash(line) == expectedHash { box = match.range(at: 2) }
        }
        guard let range = box else { return nil }
        var lines = ProseScanner.splitLines(source)
        let content = lines[target - 1].content as NSString
        lines[target - 1].content = content.replacingCharacters(in: range, with: content.substring(with: range) == " " ? "x" : " ")
        return ProseScanner.join(lines)
    }

    /// FNV-1a of the line's UTF-8 bytes, as 8 hex digits.
    public static func lineHash<S: StringProtocol>(_ line: S) -> String {
        var hash: UInt32 = 0x811C_9DC5
        for byte in line.utf8 { hash = (hash ^ UInt32(byte)) &* 0x0100_0193 }
        return String(format: "%08x", hash)
    }

    /// Start of the `yyyy-MM-dd` day in `calendar`, or nil if `value` is not three dash-separated numbers.
    public static func parseDate(_ value: String, calendar: Calendar = .current) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func forEachTaskLine(in source: String, _ body: (Int, String, NSTextCheckingResult) -> Void) {
        let offset = FrontMatter(source).bodyLineOffset
        var fences = FenceTracker()
        for (index, sub) in ProseScanner.lines(of: source).enumerated() where index >= offset {
            let line = String(sub)
            if fences.consume(line) { continue }
            guard let match = taskLine.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
            else { continue }
            body(index + 1, line, match)
        }
    }
}
