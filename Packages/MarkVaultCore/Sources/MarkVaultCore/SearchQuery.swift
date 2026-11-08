import Foundation

/// A parsed search: free-text terms plus filters.
///
/// Syntax: `budget "exact phrase" -draft tag:work path:projects modified:7d has:task title:plan`
/// - `modified:` accepts `today`, `yesterday`, `7d`, `2w`, `3m`, `1y`, `>2026-01-01`, `<2026-06-30`
/// - `has:` accepts `task` (open tasks), `done`, `link`, `image`, `code`, `math`, `table`
public struct SearchQuery: Equatable, Sendable {
    /// Free-text words, matched as substrings (as prefixes in the persistent index).
    public var terms: [String] = []
    /// Quoted phrases that must appear as written.
    public var phrases: [String] = []
    /// Words from `-word` that must not appear in the title or text.
    public var excluded: [String] = []
    /// Tags from `tag:` or `#tag`; a tag also matches its nested tags (`work` matches `work/q3`).
    public var tags: [String] = []
    /// Substrings from `path:`, `in:`, or `folder:` that the relative path must contain.
    public var paths: [String] = []
    /// Substrings from `title:` or `name:` that the title must contain.
    public var titles: [String] = []
    /// Lowercased `has:` or `is:` content flags, such as `task`, `link`, or `table`.
    public var has: [String] = []
    /// Code-block languages (`lang:swift`): the note must contain a fenced block in each.
    public var languages: [String] = []
    /// Earliest modification date allowed (inclusive).
    public var modifiedAfter: Date?
    /// Modification dates must be earlier than this (exclusive).
    public var modifiedBefore: Date?

    /// Whether the query has no terms, phrases, or filters.
    public var isEmpty: Bool {
        terms.isEmpty && phrases.isEmpty && excluded.isEmpty && tags.isEmpty && paths.isEmpty && titles.isEmpty && languages.isEmpty
            && has.isEmpty && modifiedAfter == nil && modifiedBefore == nil
    }

    /// Words and phrases that must appear in the text (used for ranking and snippets).
    public var textTerms: [String] { terms + phrases }

    /// Parses search syntax; unknown `key:value` tokens and invalid dates become plain terms. Relative dates count from the start of today.
    public static func parse(_ input: String, now: Date = .now, calendar: Calendar = .current) -> SearchQuery {
        var query = SearchQuery()
        for token in tokenize(input) {
            if token.quoted { query.phrases.append(token.text); continue }
            let text = token.text
            if text.hasPrefix("-"), text.count > 1 { query.excluded.append(String(text.dropFirst())); continue }
            if text.hasPrefix("#"), text.count > 1 { query.tags.append(String(text.dropFirst())); continue }
            guard let colon = text.firstIndex(of: ":"), colon != text.startIndex else { query.terms.append(text); continue }
            let key = text[..<colon].lowercased()
            let value = String(text[text.index(after: colon)...])
            guard !value.isEmpty else { query.terms.append(text); continue }
            switch key {
            case "tag": query.tags.append(value.hasPrefix("#") ? String(value.dropFirst()) : value)
            case "path", "in", "folder": query.paths.append(value)
            case "title", "name": query.titles.append(value)
            case "has", "is": query.has.append(value.lowercased())
            case "lang", "language", "code": query.languages.append(value.lowercased())
            case "modified", "mod", "updated":
                if let range = dateRange(value, now: now, calendar: calendar) {
                    query.modifiedAfter = range.after ?? query.modifiedAfter
                    query.modifiedBefore = range.before ?? query.modifiedBefore
                } else { query.terms.append(text) }
            default: query.terms.append(text)   // e.g. "10:30" or a URL
            }
        }
        return query
    }

    private static func tokenize(_ input: String) -> [(text: String, quoted: Bool)] {
        var tokens: [(String, Bool)] = []
        var current = ""
        var inQuotes = false
        for character in input {
            if character == "\"" || character == "“" || character == "”" {
                if inQuotes, !current.isEmpty {
                    tokens.append((current, true))
                } else if !current.isEmpty {
                    tokens.append((current, false))
                }
                current = ""
                inQuotes.toggle()
            } else if character.isWhitespace, !inQuotes {
                if !current.isEmpty { tokens.append((current, false)) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append((current, inQuotes)) }
        return tokens
    }

    private static func dateRange(_ value: String, now: Date, calendar: Calendar) -> (after: Date?, before: Date?)? {
        let today = calendar.startOfDay(for: now)
        switch value.lowercased() {
        case "today": return (today, nil)
        case "yesterday": return (calendar.date(byAdding: .day, value: -1, to: today), today)
        default: break
        }
        if value.hasPrefix(">") || value.hasPrefix("<") {
            guard let date = TaskParser.parseDate(String(value.dropFirst()), calendar: calendar) else { return nil }
            return value.hasPrefix(">") ? (date, nil) : (nil, date)
        }
        let unit = value.last.map(String.init)?.lowercased() ?? ""
        guard let amount = Int(value.dropLast()) else { return nil }
        let component: Calendar.Component
        switch unit {
        case "d": component = .day
        case "w": component = .weekOfYear
        case "m": component = .month
        case "y": component = .year
        default: return nil
        }
        return (calendar.date(byAdding: component, value: -amount, to: today), nil)
    }
}

extension SearchQuery {
    /// Whether a document passes every filter (not the free-text terms, which the engine ranks).
    public func matchesFilters(_ document: SearchDocument) -> Bool {
        guard matchesDates(document) else { return false }
        let title = SearchNormalizer.normalize(document.title)
        return matchesPathTitleAndTags(document, title: title) && matchesContent(document, title: title)
    }

    private func matchesDates(_ document: SearchDocument) -> Bool {
        if let after = modifiedAfter, document.modified < after { return false }
        if let before = modifiedBefore, document.modified >= before { return false }
        return true
    }

    /// `title` is the document's normalized title.
    private func matchesPathTitleAndTags(_ document: SearchDocument, title: String) -> Bool {
        let path = SearchNormalizer.normalize(document.relativePath)
        for filter in paths where !path.contains(SearchNormalizer.normalize(filter)) { return false }
        for filter in titles where !title.contains(SearchNormalizer.normalize(filter)) { return false }
        let documentTags = document.tags.map(SearchNormalizer.normalize)
        for filter in tags {
            let wanted = SearchNormalizer.normalize(filter)
            guard documentTags.contains(where: { $0 == wanted || $0.hasPrefix(wanted + "/") }) else { return false }
        }
        return true
    }

    /// `title` is the document's normalized title.
    private func matchesContent(_ document: SearchDocument, title: String) -> Bool {
        for flag in has where !document.has(flag) { return false }
        for language in languages {
            let pattern = "(?mi)^[ \\t]*(?:```|~~~)[ \\t]*" + NSRegularExpression.escapedPattern(for: language) + "\\b"
            if document.text.range(of: pattern, options: .regularExpression) == nil { return false }
        }
        if !excluded.isEmpty {
            let body = SearchNormalizer.normalize(document.text)
            for word in excluded {
                let normalized = SearchNormalizer.normalize(word)
                if body.contains(normalized) || title.contains(normalized) { return false }
            }
        }
        return true
    }
}

extension SearchDocument {
    func has(_ flag: String) -> Bool {
        switch flag {
        case "task", "tasks", "open-task", "todo": return text.range(of: "(?m)^\\s*[-*+] \\[ \\]", options: .regularExpression) != nil
        case "done": return text.range(of: "(?m)^\\s*[-*+] \\[[xX]\\]", options: .regularExpression) != nil
        case "link", "links": return text.contains("[[") || text.range(of: "\\]\\([^)]+\\)", options: .regularExpression) != nil
        case "image", "images": return text.contains("![")
        case "code": return text.contains("```") || text.contains("~~~")
        case "math": return text.contains("$")
        case "table", "tables": return text.range(of: "(?m)^\\s*\\|?\\s*:?-{3,}", options: .regularExpression) != nil
        // App-level flags (orphan, favorite) are checked by the library, which knows links and favorites.
        default: return true
        }
    }
}

/// Fuzzy matching for Quick Open and the command palette: the query's characters must appear in order;
/// consecutive runs and word starts score higher.
public enum FuzzyMatcher {
    /// Score for `query` in `candidate` (higher is better), or nil unless its characters appear in order; an empty query scores 0.
    public static func score(_ query: String, in candidate: String) -> Int? {
        let needle = Array(SearchNormalizer.normalize(query).filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return 0 }
        let haystack = Array(SearchNormalizer.normalize(candidate))
        var score = 0, position = 0, previous = -2, streak = 0
        for character in needle {
            guard let found = haystack[position...].firstIndex(of: character) else { return nil }
            let atWordStart = found == 0 || !haystack[found - 1].isLetter
                || (haystack[found - 1].isLowercase && haystack[found].isUppercase)
            if found == previous + 1 { streak += 1; score += 5 + streak * 2 } else { streak = 0; score -= min(found - previous - 1, 6) }
            if atWordStart { score += 8 }
            previous = found
            position = found + 1
        }
        if haystack.starts(with: needle) { score += 20 }
        return score - haystack.count / 8
    }

    /// Candidates that match, best first.
    public static func rank<T>(_ query: String, _ items: [T], text: (T) -> String) -> [T] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return items }
        return items.compactMap { item in score(query, in: text(item)).map { (item, $0) } }
            .sorted { $0.1 > $1.1 }.map(\.0)
    }
}
