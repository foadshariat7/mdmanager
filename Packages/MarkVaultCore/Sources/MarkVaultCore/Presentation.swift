import Foundation

/// Splits a note into slides.
/// Slides are separated by a `---` line that follows a blank line (so setext headings are not split).
/// Without separators, each `#` or `##` heading starts a slide. Fenced code is never split.
public enum Presentation {
    /// Slide Markdown with front matter removed, each trimmed; always returns at least one, possibly empty, slide.
    public static func slides(from source: String) -> [String] {
        let lines = ProseScanner.lines(of: FrontMatter(source).body).map(String.init)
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
        var chunks: [[String]] = []
        if !separators.isEmpty {
            var start = 0
            for separator in separators {
                chunks.append(Array(lines[start..<separator]))
                start = separator + 1
            }
            chunks.append(Array(lines[start...]))
        } else if headings.count > 1 {
            let starts = headings.first == 0 ? headings : [0] + headings
            for (offset, start) in starts.enumerated() {
                let end = offset + 1 < starts.count ? starts[offset + 1] : lines.count
                chunks.append(Array(lines[start..<end]))
            }
        } else {
            chunks = [lines]
        }
        let slides = chunks.map { $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return slides.isEmpty ? [""] : slides
    }
}

extension Presentation {
    /// A slide's visible Markdown and its speaker notes.
    public struct Slide: Sendable, Equatable {
        /// Markdown shown on the slide.
        public let content: String
        /// Speaker notes, or empty when the slide has none.
        public let notes: String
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
                let notes = ([first] + lines[(index + 1)...]).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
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
