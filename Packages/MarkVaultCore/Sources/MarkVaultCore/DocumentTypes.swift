import Foundation

/// Writing direction of a note or block; raw values match the `dir` front-matter field and HTML attribute.
public enum TextDirection: String, CaseIterable, Codable, Sendable {
    /// `auto` follows the first strong character; `ltr` and `rtl` force a direction.
    case auto, ltr, rtl
}

/// A heading in a rendered note, used for the outline and preview anchors.
public struct Heading: Identifiable, Sendable, Equatable {
    /// Anchor id in the rendered HTML, e.g. `heading-0`, numbered in document order.
    public let id: String
    /// Heading text without Markdown syntax.
    public let title: String
    /// Heading level, 1 through 6.
    public let level: Int
    /// 1-based line in the full source, front matter included.
    public let line: Int
}

/// A Markdown note found in the vault, with the metadata the library shows.
public struct VaultFile: Identifiable, Sendable, Equatable {
    /// The file URL, which is unique within the vault.
    public var id: URL { url }
    /// Location of the note on disk.
    public let url: URL
    /// File name without its extension.
    public let title: String
    /// Path relative to the vault root, with `/` separators.
    public let relativePath: String
    /// Content modification date (`distantPast` when unknown).
    public let modified: Date
    /// File size in bytes (0 when unknown).
    public let size: Int
}

/// Errors from vault file operations, with user-facing descriptions.
public enum VaultError: LocalizedError, Sendable {
    /// Outside the authorized folder, not UTF-8, changed on disk, an unusable name, or a file that no longer exists.
    case outsideVault, invalidEncoding, conflict, invalidName, missingFile

    /// A user-facing explanation that says what happened to the user's edits and what to do next.
    public var errorDescription: String? {
        switch self {
        case .outsideVault: "This file is outside the folder you authorized. Open its folder as a vault."
        case .invalidEncoding: "This file is not valid UTF-8. It has not been modified. Convert a copy to UTF-8 before editing."
        case .conflict: "This file changed outside MarkVault. Your edits are preserved. Choose which version to keep."
        case .invalidName: "Use a nonempty filename without slashes, colons, or a leading dot."
        case .missingFile: "The file was moved or deleted. Your edits remain in recovery storage."
        }
    }
}

/// Folds text for matching so Persian/Arabic letter variants, case, and diacritics compare equal.
public enum SearchNormalizer {
    /// Maps Arabic yeh, alef maksura, and kaf to their Persian forms, drops ZWNJ, tatweel, and harakat, then folds case and diacritics.
    public static func normalize(_ value: String) -> String {
        var result = ""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x064A, 0x0649: result.append("ی")
            case 0x0643: result.append("ک")
            case 0x200C, 0x0640, 0x064B...0x065F, 0x0670: continue
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fa"))
    }
}

/// Reads simple scalar and inline-list metadata without rewriting unknown YAML.
public struct FrontMatter: Sendable {
    /// Note text with the front matter removed (the whole source when there is no closed `---` block).
    public let body: String
    /// Front-matter `key: value` pairs with surrounding quotes removed; empty when there is no front matter.
    public let fields: [String: String]
    /// Number of source lines before `body` starts (0 when there is no front matter).
    public let bodyLineOffset: Int
    /// The `dir:` field as a direction; `.auto` when it is missing or unrecognized.
    public var direction: TextDirection { TextDirection(rawValue: fields["dir"] ?? "auto") ?? .auto }
    /// The inline `tags:` field (`[a, b]` or `a, b`) split on commas, with brackets and quotes removed.
    public var tags: [String] {
        (fields["tags"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .filter { !$0.isEmpty }
    }

    /// Only the front-matter fields, reading no further than the closing `---` (cheap on huge notes).
    public static func fields(in source: String) -> [String: String] {
        guard source.hasPrefix("---") else { return [:] }
        var values: [String: String] = [:]
        var first = true
        var cursor = source.startIndex
        while cursor < source.endIndex {
            // Search bytes: "\r\n" is one Character, so a Character search would miss it.
            let end = source.utf8[cursor...].firstIndex(of: UInt8(ascii: "\n")) ?? source.endIndex
            let raw = source[cursor..<end]
            cursor = end < source.endIndex ? source.utf8.index(after: end) : end
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if first { guard line == "---" else { return [:] }; first = false; continue }
            if line == "---" { return values }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            values[key] = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return [:]   // never closed: not front matter
    }

    /// Splits `source` into front matter and body; text without a closed `---` block is all body.
    public init(_ source: String) {
        guard source.hasPrefix("---") else {
            body = source
            fields = [:]
            bodyLineOffset = 0
            return
        }
        let lines = ProseScanner.lines(of: source).map(String.init)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            body = source
            fields = [:]
            bodyLineOffset = 0
            return
        }
        var values: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            values[key] = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        fields = values
        bodyLineOffset = end + 1
        let rest = lines.dropFirst(end + 1)
        body = rest.isEmpty ? "" : rest.joined(separator: "\n") + (ProseScanner.endsWithNewline(source) ? "\n" : "")
    }

    /// Sets `key: value` in the front matter (adding a block if needed), replacing any existing value —
    /// including a multi-line list under the key. Everything else, and line endings, stay as they were.
    public static func setting(_ key: String, to value: String, in source: String) -> String {
        update(key, value: value, in: source)
    }

    /// Removes `key` (and any list lines under it) from the front matter.
    public static func removing(_ key: String, in source: String) -> String {
        update(key, value: nil, in: source)
    }

    /// Formats a value for YAML: lists as `[a, b]`, quoting text that YAML would misread.
    public static func yamlValue(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") { return trimmed }
        let needsQuotes = trimmed.isEmpty || trimmed.contains(": ") || trimmed.hasPrefix("#") || trimmed.hasPrefix("-")
            || trimmed.hasPrefix("{") || trimmed.hasPrefix("\"") || trimmed.hasPrefix("'") || trimmed.hasSuffix(":")
            || ["yes", "no", "true", "false", "null", "~", "on", "off"].contains(trimmed.lowercased())
        guard needsQuotes else { return trimmed }
        return "\"" + trimmed.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func update(_ key: String, value: String?, in source: String) -> String {
        var lines = ProseScanner.splitLines(source)
        let entry = value.map { key + ": " + yamlValue($0) }
        guard lines.first?.content == "---",
              let end = lines.indices.dropFirst().first(where: { lines[$0].content == "---" }) else {
            guard let entry else { return source }
            let newline = ProseScanner.newlineStyle(of: source)
            return "---" + newline + entry + newline + "---" + newline + source
        }
        func isKey(_ line: String) -> Bool { line.hasPrefix(key + ":") }
        guard let index = (1..<end).first(where: { isKey(lines[$0].content) }) else {
            guard let entry else { return source }
            lines.insert(SourceLine(content: entry, terminator: lines[0].terminator), at: end)
            return ProseScanner.join(lines)
        }
        // Continuation lines of a block value: indented, or "- item" list entries.
        var last = index
        while last + 1 < end, lines[last + 1].content.first.map({ $0 == " " || $0 == "\t" || $0 == "-" }) == true { last += 1 }
        if let entry {
            lines[index].content = entry
            if last > index { lines.removeSubrange((index + 1)...last) }
        } else {
            lines.removeSubrange(index...last)
        }
        return ProseScanner.join(lines)
    }

    /// Sets `dir:` in the front matter (adding a block if needed), changing nothing else and keeping line endings.
    public static func settingDirection(_ direction: TextDirection, in source: String) -> String {
        var lines = ProseScanner.splitLines(source)
        let value = "dir: \(direction.rawValue)"
        if lines.first?.content == "---",
           let end = lines.indices.dropFirst().first(where: { lines[$0].content == "---" }) {
            if let index = (1..<end).first(where: { lines[$0].content.hasPrefix("dir:") }) {
                lines[index].content = value
            } else {
                lines.insert(SourceLine(content: value, terminator: lines[0].terminator), at: end)
            }
            return ProseScanner.join(lines)
        }
        let newline = ProseScanner.newlineStyle(of: source)
        return "---" + newline + value + newline + "---" + newline + source
    }
}
