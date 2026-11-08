import Foundation

/// Splits a note into slides.
/// Slides are separated by a `---` line that follows a blank line (so setext headings are not split).
/// Without separators, each `#` or `##` heading starts a slide. Fenced code is never split.
public enum Presentation {
    public static func slides(from source: String) -> [String] {
        let lines = ProseScanner.lines(of: FrontMatter(source).body).map(String.init)
        var fence: String?
        var separators: [Int] = []
        var headings: [Int] = []
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = ["```", "~~~"].first(where: { trimmed.hasPrefix($0) }) {
                if fence == nil { fence = marker } else if fence == marker { fence = nil }
                continue
            }
            guard fence == nil else { continue }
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
