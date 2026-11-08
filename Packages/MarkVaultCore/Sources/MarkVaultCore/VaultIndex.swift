import Foundation

/// One source line and the exact terminator that ended it ("\n", "\r\n", "\r", or "" for the last line).
public struct SourceLine: Sendable, Equatable {
    /// Line text without its terminator.
    public var content: String
    /// The line's ending exactly as in the source, or empty for an unterminated last line.
    public let terminator: String
}

/// Tracks fenced code blocks: a fence of N backticks or tildes closes only with the same character, at least N long.
public struct FenceTracker {
    private var open: (character: Character, length: Int)?
    /// Starts outside any fenced block.
    public init() {}

    /// Returns true when `line` is a fence line or inside a fenced block.
    public mutating func consume<S: StringProtocol>(_ line: S) -> Bool {
        let trimmed = line.drop { $0 == " " }
        if line.count - trimmed.count < 4, let character = trimmed.first, character == "`" || character == "~" {
            let length = trimmed.prefix { $0 == character }.count
            if length >= 3 {
                let rest = trimmed.dropFirst(length)
                if let current = open {
                    if current.character == character, length >= current.length, rest.allSatisfy(\.isWhitespace) { open = nil }
                    return true
                }
                // A backtick fence's info string may not contain backticks (that is inline code instead).
                if character == "`", rest.contains("`") { return open != nil }
                open = (character, length)
                return true
            }
        }
        return open != nil
    }
}

/// Splits Markdown into prose and code so tags and links inside code are ignored.
public enum ProseScanner {
    /// Splits text into lines, keeping each line's terminator so rewrites never change line endings.
    public static func splitLines(_ text: String) -> [SourceLine] {
        var result: [SourceLine] = []
        var start = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            // "\r\n" is a single Character in Swift, so it is matched here as one terminator.
            if character == "\n" || character == "\r\n" || character == "\r" {
                result.append(SourceLine(content: String(text[start..<index]), terminator: String(character)))
                start = next
            }
            index = next
        }
        if start < text.endIndex { result.append(SourceLine(content: String(text[start...]), terminator: "")) }
        return result
    }

    /// Reassembles lines with their original terminators; the inverse of `splitLines`.
    public static func join(_ lines: [SourceLine]) -> String {
        lines.map { $0.content + $0.terminator }.joined()
    }

    /// Source lines without terminators; a trailing newline adds no extra line, and "" has no lines.
    public static func lines(of text: String) -> [Substring] {
        splitLines(text).map { Substring($0.content) }
    }

    /// The line ending the text already uses ("\n" when it has none).
    public static func newlineStyle(of text: String) -> String {
        splitLines(text).first { !$0.terminator.isEmpty }?.terminator ?? "\n"
    }

    /// Whether `text` ends with `\n`, `\r\n`, or `\r`.
    public static func endsWithNewline(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return last == "\n" || last == "\r\n" || last == "\r"
    }

    /// Calls `body` for every prose segment (outside fenced and inline code) with its 1-based source line.
    public static func forEachProseSegment(in text: String, _ body: (Substring, Int) -> Void) {
        var fences = FenceTracker()
        for (offset, line) in lines(of: text).enumerated() {
            let lineNumber = offset + 1
            if fences.consume(line) { continue }
            // Inline code: a run of N backticks closes only with a run of N backticks.
            var segmentStart = line.startIndex
            var index = line.startIndex
            while index < line.endIndex {
                guard line[index] == "`" else { index = line.index(after: index); continue }
                var runEnd = index
                while runEnd < line.endIndex, line[runEnd] == "`" { runEnd = line.index(after: runEnd) }
                let run = String(line[index..<runEnd])
                if let close = line.range(of: run, range: runEnd..<line.endIndex) {
                    body(line[segmentStart..<index], lineNumber)
                    segmentStart = close.upperBound
                    index = close.upperBound
                } else { index = runEnd }
            }
            body(line[segmentStart...], lineNumber)
        }
    }
}

/// Finds `#tags` in a note's front matter and prose.
public enum TagExtractor {
    // A tag starts after whitespace or punctuation, may contain letters, digits, _, -, / and ZWNJ,
    // and must contain at least one letter (so "#1" and "#123" are not tags).
    static let pattern = SafeRegex("(?<![\\p{L}\\p{N}_/&#\\]\\)])(?<!\\]\\()#([\\p{L}\\p{N}_][\\p{L}\\p{N}_\\-/\\u200C]*)")

    /// Unique tags from front matter and prose (not code), trailing `-`, `/`, and ZWNJ trimmed, in Finder sort order.
    public static func tags(in source: String) -> [String] {
        let matter = FrontMatter(source)
        var found = Set(matter.tags)
        ProseScanner.forEachProseSegment(in: matter.body) { segment, _ in
            let text = String(segment)
            let ns = text as NSString
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                var tag = ns.substring(with: match.range(at: 1))
                while let last = tag.last, "-/\u{200C}".contains(last) { tag.removeLast() }
                if tag.contains(where: \.isLetter) { found.insert(tag) }
            }
        }
        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// An outgoing link from one note to another.
public struct NoteLink: Hashable, Sendable {
    /// Note name or relative path, without any `#heading` part.
    public let target: String
    /// Display text from `[[Note|alias]]`, or nil.
    public let alias: String?
    /// 1-based line of the link in the full source, front matter included.
    public let line: Int
}

/// Parses, rewrites, and normalizes `[[wiki]]` links.
public enum WikiLinks {
    /// URL scheme for links to notes in rendered HTML (`vault-note:Title`).
    public static let scheme = "vault-note"
    static let pattern = SafeRegex("!?\\[\\[([^\\[\\]|\\n]+?)(?:\\|([^\\[\\]\\n]+?))?\\]\\]")
    // [text](relative/path.md) style links to other notes.
    static let markdownLink = SafeRegex("\\]\\(<?([^)<>:]+?\\.(?:md|markdown))(?:#[^)>]*)?>?\\)",
                                                                  options: .caseInsensitive)

    /// The target without its `#heading` part, trimmed of spaces.
    public static func stripAnchor(_ target: String) -> String {
        String(target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Outgoing links: `[[Note]]`, `[[Note|alias]]`, `[[Note#Heading]]`, and `[text](other.md)`.
    public static func links(in source: String) -> [NoteLink] {
        let matter = FrontMatter(source)
        var result: [NoteLink] = []
        ProseScanner.forEachProseSegment(in: matter.body) { segment, line in
            let text = String(segment)
            let ns = text as NSString
            let range = NSRange(location: 0, length: ns.length)
            for match in pattern.matches(in: text, range: range) {
                let target = stripAnchor(ns.substring(with: match.range(at: 1)))
                guard !target.isEmpty else { continue }
                let alias = match.range(at: 2).location == NSNotFound ? nil : ns.substring(with: match.range(at: 2))
                result.append(NoteLink(target: target, alias: alias, line: line + matter.bodyLineOffset))
            }
            for match in markdownLink.matches(in: text, range: range) {
                let raw = ns.substring(with: match.range(at: 1))
                let target = raw.removingPercentEncoding ?? raw
                result.append(NoteLink(target: target, alias: nil, line: line + matter.bodyLineOffset))
            }
        }
        return result
    }

    /// Rewrites `[[Note|alias]]` in prose into Markdown links with the `vault-note:` scheme so the
    /// renderer can treat them like any other link. Line structure is preserved.
    public static func rewriteForRendering(_ body: String) -> String {
        guard body.contains("[[") else { return body }
        let lines = ProseScanner.lines(of: body)
        var proseByLine: [Int: [Substring]] = [:]
        ProseScanner.forEachProseSegment(in: body) { segment, line in proseByLine[line, default: []].append(segment) }
        var output: [String] = []
        for (offset, line) in lines.enumerated() {
            var rewritten = String(line)
            // Right-to-left so earlier offsets stay valid after each replacement.
            for segment in (proseByLine[offset + 1] ?? []).reversed() where segment.contains("[[") {
                // Each segment is a slice of its own line string, so measure against `segment.base`.
                let lower = segment.base.utf16.distance(from: segment.base.startIndex, to: segment.startIndex)
                let length = segment.utf16.count
                let text = String(segment)
                let ns = text as NSString
                var replaced = text
                for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                    let rawTarget = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                    let alias = match.range(at: 2).location == NSNotFound ? rawTarget : ns.substring(with: match.range(at: 2))
                    let encoded = rawTarget.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                    let label = alias.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
                    replaced = (replaced as NSString).replacingCharacters(in: match.range, with: "[\(label)](<\(scheme):\(encoded)>)")
                }
                rewritten = (rewritten as NSString).replacingCharacters(in: NSRange(location: lower, length: length), with: replaced)
            }
            output.append(rewritten)
        }
        return output.joined(separator: "\n") + (body.hasSuffix("\n") ? "\n" : "")
    }

    /// Key used to match a link target against note titles: normalized, case- and diacritic-insensitive.
    public static func key(_ name: String) -> String {
        var value = stripAnchor(name)
        let lower = value.lowercased()
        if lower.hasSuffix(".md") { value.removeLast(3) } else if lower.hasSuffix(".markdown") { value.removeLast(9) }
        return SearchNormalizer.normalize(value)
    }
}

/// A note's text and metadata as input to the search engine.
public struct SearchDocument: Sendable {
    /// The note's location.
    public let url: URL
    /// Note title (file name without extension).
    public let title: String
    /// Vault-relative path, for `path:` filters and term matches.
    public let relativePath: String
    /// Full note text, front matter included.
    public let text: String
    /// The note's tags, for `tag:` filters.
    public let tags: [String]
    /// Modification date, for `modified:` filters and recency order.
    public let modified: Date
    /// Creates a document; tags default to none and the date to `distantPast`.
    public init(url: URL, title: String, relativePath: String, text: String, tags: [String] = [], modified: Date = .distantPast) {
        self.url = url; self.title = title; self.relativePath = relativePath; self.text = text
        self.tags = tags; self.modified = modified
    }
}

/// A search result for one note.
public struct SearchHit: Sendable, Equatable {
    /// The matching note.
    public let url: URL
    /// Whether every term appears in the title; such hits rank first.
    public let titleMatch: Bool
    /// Total occurrences of the terms in the text (0 for filter-only queries).
    public let count: Int
    /// The first matching line, trimmed around the match.
    public let snippet: String
    /// 1-based line of `snippet`, or 0 when no line of the text matched.
    public let line: Int
}

/// In-memory search over `SearchDocument`s with normalization and simple ranking.
public enum SearchEngine {
    /// Every term must appear in the title, path, or text. Title matches rank first, then match count.
    public static func search(_ query: String, in documents: [SearchDocument]) -> [SearchHit] {
        search(SearchQuery.parse(query), in: documents)
    }

    /// Filters first, then ranks by the free-text terms. A filters-only query lists matches by recency.
    public static func search(_ query: SearchQuery, in documents: [SearchDocument]) -> [SearchHit] {
        let terms = query.textTerms.map(SearchNormalizer.normalize).filter { !$0.isEmpty }
        let filtered = documents.filter(query.matchesFilters)
        guard !terms.isEmpty else {
            guard !query.isEmpty else { return [] }
            return filtered.sorted { $0.modified > $1.modified }.map { document in
                let first = ProseScanner.lines(of: FrontMatter(document.text).body).enumerated()
                    .first { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
                return SearchHit(url: document.url, titleMatch: false, count: 0,
                                 snippet: first.map { String($0.element).trimmingCharacters(in: .whitespaces) } ?? "",
                                 line: (first?.offset ?? 0) + 1 + FrontMatter(document.text).bodyLineOffset)
            }
        }
        var hits: [SearchHit] = []
        for document in filtered {
            if Task.isCancelled { return [] }
            let title = SearchNormalizer.normalize(document.title)
            let path = SearchNormalizer.normalize(document.relativePath)
            let body = SearchNormalizer.normalize(document.text)
            guard terms.allSatisfy({ title.contains($0) || path.contains($0) || body.contains($0) }) else { continue }
            let count = terms.reduce(0) { $0 + body.components(separatedBy: $1).count - 1 }
            var snippet = ""
            var snippetLine = 0
            for (offset, line) in ProseScanner.lines(of: document.text).enumerated() {
                let normalized = SearchNormalizer.normalize(String(line))
                guard let term = terms.first(where: { normalized.contains($0) }) else { continue }
                snippet = excerpt(String(line), around: normalized.range(of: term), in: normalized)
                snippetLine = offset + 1
                break
            }
            hits.append(SearchHit(url: document.url, titleMatch: terms.allSatisfy { title.contains($0) },
                                  count: count, snippet: snippet, line: snippetLine))
        }
        return hits.sorted {
            if $0.titleMatch != $1.titleMatch { return $0.titleMatch }
            return $0.count > $1.count
        }
    }

    private static func excerpt(_ line: String, around match: Range<String.Index>?, in normalized: String) -> String {
        let clean = line.trimmingCharacters(in: .whitespaces)
        guard clean.count > 140, let match else { return clean }
        // Normalization can shorten text, so map the match position proportionally.
        let ratio = Double(normalized.distance(from: normalized.startIndex, to: match.lowerBound)) / Double(max(1, normalized.count))
        let center = Int(ratio * Double(clean.count))
        let start = max(0, center - 60)
        let end = min(clean.count, start + 140)
        let lower = clean.index(clean.startIndex, offsetBy: start)
        let upper = clean.index(clean.startIndex, offsetBy: end)
        return (start > 0 ? "…" : "") + clean[lower..<upper] + (end < clean.count ? "…" : "")
    }
}
