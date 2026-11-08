import Foundation

public enum TextDirection: String, CaseIterable, Codable, Sendable {
    case auto, ltr, rtl
}

public struct Heading: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let level: Int
    public let line: Int
}

public struct VaultFile: Identifiable, Sendable, Equatable {
    public var id: URL { url }
    public let url: URL
    public let title: String
    public let relativePath: String
    public let modified: Date
    public let size: Int
}

public enum VaultError: LocalizedError, Sendable {
    case outsideVault, invalidEncoding, conflict, invalidName, missingFile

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

public enum SearchNormalizer {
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
    public let body: String
    public let fields: [String: String]
    /// Number of source lines before `body` starts (0 when there is no front matter).
    public let bodyLineOffset: Int
    public var direction: TextDirection { TextDirection(rawValue: fields["dir"] ?? "auto") ?? .auto }
    public var tags: [String] {
        (fields["tags"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .filter { !$0.isEmpty }
    }

    public init(_ source: String) {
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
