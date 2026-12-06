import Foundation

/// Splits a note into slides.
/// Slides are separated by a `---` line that follows a blank line (so setext headings are not split).
/// Without separators, each `#` or `##` heading starts a slide. Fenced code is never split.
public enum Presentation {
    /// Slide Markdown with front matter removed, each trimmed; always returns at least one, possibly empty, slide.
    public static func slides(from source: String) -> [String] {
        let lines = ProseScanner.lines(of: FrontMatter(source).body).map(String.init)
        let slides = slideRanges(in: lines).map { lines[$0].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        return slides.isEmpty ? [""] : slides
    }

    /// Line ranges (within `lines`, the body after front matter) of each non-empty slide, in order.
    /// Separator lines are not part of any range. Shared by reading slides and writing notes back.
    static func slideRanges(in lines: [String]) -> [Range<Int>] {
        var fences = FenceTracker()
        var separators: [Int] = []
        var headings: [Int] = []
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if fences.consume(line) { continue }
            if trimmed == "---", index == 0 || lines[index - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                separators.append(index)
            } else if line.hasPrefix("# ") || line.hasPrefix("## ") {
                headings.append(index)
            }
        }
        var chunks: [Range<Int>] = []
        if !separators.isEmpty {
            var start = 0
            for separator in separators {
                chunks.append(start..<separator)
                start = separator + 1
            }
            chunks.append(start..<lines.count)
        } else if headings.count > 1 {
            let starts = headings.first == 0 ? headings : [0] + headings
            for (offset, start) in starts.enumerated() {
                chunks.append(start..<(offset + 1 < starts.count ? starts[offset + 1] : lines.count))
            }
        } else {
            chunks = [0..<lines.count]
        }
        return chunks.filter { range in range.contains { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty } }
    }
}

extension Presentation {
    /// A slide's visible Markdown and its speaker notes.
    public struct Slide: Sendable, Equatable {
        /// Markdown shown on the slide.
        public let content: String
        /// Speaker notes, or empty when the slide has none.
        public let notes: String
        /// A slide with the given content and notes.
        public init(content: String, notes: String) { self.content = content; self.notes = notes }
    }

    private static let notesMarker = try? NSRegularExpression(pattern: "(?mi)^(?:notes?:|\\?\\?\\?)[ \\t]*", options: [])

    /// Slides with speaker notes. Notes start at a line beginning `Note:` / `Notes:` or a `???` line,
    /// and run to the end of the slide (outside code blocks).
    public static func deck(from source: String) -> [Slide] {
        slides(from: source).map { slide in
            var fences = FenceTracker()
            let lines = ProseScanner.lines(of: slide).map(String.init)
            for (index, line) in lines.enumerated() {
                if fences.consume(line) { continue }
                let ns = line as NSString
                guard let match = notesMarker?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
                let first = ns.substring(from: match.range.length)
                let notes = ([first] + lines[(index + 1)...].map(unescapedNoteLine)).joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let content = lines[..<index].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return Slide(content: content, notes: notes)
            }
            return Slide(content: slide, notes: "")
        }
    }

    /// The slide theme a note asks for in its front matter (`theme:` or `slides-theme:`).
    public static func theme(in source: String) -> PreviewTheme? {
        let fields = FrontMatter(source).fields
        let value = (fields["slides-theme"] ?? fields["theme"])?.lowercased()
        switch value {
        case "dark", "midnight": return .midnight
        case "light", "paper": return .paper
        case "sepia": return .sepia
        case "contrast", "high-contrast": return .contrast
        default: return nil
        }
    }
}

extension Presentation {
    /// Sets the speaker notes of slide `index` (as numbered by `deck(from:)`), returning the new note text.
    /// Existing notes (`Note:` / `Notes:` / `???` to the end of the slide) are replaced; a slide without notes gets a
    /// `Note:` block after its last line; empty `notes` removes the block. Every other line, and the line
    /// endings, stay exactly as they were. Lines that would start a new slide or code block are escaped.
    public static func settingNotes(_ notes: String, forSlide index: Int, in source: String) -> String {
        var lines = ProseScanner.splitLines(source)
        let offset = min(FrontMatter(source).bodyLineOffset, lines.count)
        let body = lines[offset...].map(\.content)
        let ranges = slideRanges(in: body)
        guard ranges.indices.contains(index) else { return source }
        let slide = (offset + ranges[index].lowerBound)..<(offset + ranges[index].upperBound)
        let found = locateNotes(in: lines, slide: slide)
        let newline = ProseScanner.newlineStyle(of: source)
        let replacement = notesBlock(notes)
        if let marker = found.marker {
            replaceNotes(in: &lines, slideStart: slide.lowerBound, notes: marker...max(marker, found.lastFilled),
                         with: replacement, newline: newline)
        } else if !replacement.isEmpty {
            insertNotes(into: &lines, after: found.lastFilled, slideStart: slide.lowerBound, block: replacement, newline: newline)
        }
        return ProseScanner.join(lines)
    }

    /// The first notes-marker line outside code, and the last non-blank line, of a slide (indices into `lines`).
    private static func locateNotes(in lines: [SourceLine], slide: Range<Int>) -> (marker: Int?, lastFilled: Int) {
        var fences = FenceTracker()
        var marker: Int?
        var lastFilled = slide.lowerBound - 1
        for index in slide {
            let line = lines[index].content
            if !line.trimmingCharacters(in: .whitespaces).isEmpty { lastFilled = index }
            if fences.consume(line) { continue }
            let range = NSRange(location: 0, length: (line as NSString).length)
            if marker == nil, notesMarker?.firstMatch(in: line, range: range) != nil { marker = index }
        }
        return (marker, lastFilled)
    }

    /// The `Note:` block for `notes`, or no lines when the notes are empty.
    private static func notesBlock(_ notes: String) -> [String] {
        let cleaned = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let noteLines = cleaned.components(separatedBy: .newlines)
        return ["Note: " + noteLines[0]] + noteLines.dropFirst().map(escapedNoteLine)
    }

    /// Replaces the `notes` lines with `block`; when removing, also drops the blank lines just above the notes.
    private static func replaceNotes(in lines: inout [SourceLine], slideStart: Int, notes: ClosedRange<Int>,
                                     with block: [String], newline: String) {
        var first = notes.lowerBound
        let end = notes.upperBound
        if block.isEmpty {
            while first > slideStart, lines[first - 1].content.trimmingCharacters(in: .whitespaces).isEmpty { first -= 1 }
        }
        let tail = lines[end].terminator
        var new = block.map { SourceLine(content: $0, terminator: newline) }
        if let last = new.indices.last { new[last] = SourceLine(content: new[last].content, terminator: tail) }
        if new.isEmpty, first > 0, tail.isEmpty {
            // The removed block ended the file: the line before it now does, without a line break.
            lines[first - 1] = SourceLine(content: lines[first - 1].content, terminator: "")
        }
        lines.replaceSubrange(first...end, with: new)
    }

    /// Inserts a blank line and `block` after line `after` (or at the slide's start when it is empty).
    private static func insertNotes(into lines: inout [SourceLine], after: Int, slideStart: Int, block: [String],
                                    newline: String) {
        var new = ([""] + block).map { SourceLine(content: $0, terminator: newline) }
        guard after >= slideStart, after < lines.count else {
            lines.insert(contentsOf: new.dropFirst(), at: slideStart)
            return
        }
        if lines[after].terminator.isEmpty {
            // Notes go after the file's unterminated last line: end it, and leave the notes unterminated.
            lines[after] = SourceLine(content: lines[after].content, terminator: newline)
            new[new.count - 1] = SourceLine(content: new[new.count - 1].content, terminator: "")
        }
        lines.insert(contentsOf: new, at: after + 1)
    }

    /// Removes the backslash `escapedNoteLine` added, so notes read back exactly as they were typed.
    static func unescapedNoteLine(_ line: String) -> String {
        guard line.hasPrefix("\\") else { return line }
        let rest = String(line.dropFirst())
        return escapedNoteLine(rest) == line ? rest : line
    }

    /// A notes line that would end the slide, start another one, or open a code block gets a leading backslash.
    private static func escapedNoteLine(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed == "---" || line.hasPrefix("# ") || line.hasPrefix("## ") || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
            return "\\" + line
        }
        return line
    }
}
