import Foundation

/// Converts pasted HTML (from browsers, Mail, Pages, Notion…) into clean Markdown.
/// Unknown tags keep their text; scripts, styles, and comments are dropped.
public enum HTMLToMarkdown {
    /// Converts an HTML fragment to Markdown; if it cannot be parsed, returns the text with tags stripped.
    public static func convert(_ html: String) -> String {
        let wrapped = "<html><body>\(html)</body></html>"
        guard let document = try? XMLDocument(xmlString: wrapped, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let body = (try? document.nodes(forXPath: "//body"))?.first else {
            return stripTags(html)
        }
        var context = Context()
        let markdown = blocks(of: body, context: &context)
        // Collapse runs of blank lines and trim.
        let collapsed = markdown.replacingOccurrences(of: lineBreak, with: "  \n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Context {
        var listDepth = 0
    }

    private static let blockTags: Set<String> = ["p", "div", "section", "article", "header", "footer", "main", "aside",
                                                 "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote",
                                                 "pre", "table", "hr", "figure", "dl", "dt", "dd", "nav"]

    private static func blocks(of node: XMLNode, context: inout Context) -> String {
        var output = ""
        var inline = ""
        func flushInline() {
            let text = inline.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { output += text + "\n\n" }
            inline = ""
        }
        for child in node.children ?? [] {
            let name = child.name?.lowercased() ?? ""
            if child.kind == .element, blockTags.contains(name) {
                flushInline()
                output += block(child, name: name, context: &context)
            } else {
                inline += inlineText(child)
            }
        }
        flushInline()
        return output
    }

    private static func block(_ node: XMLNode, name: String, context: inout Context) -> String {
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let level = Int(name.dropFirst()) ?? 1
            return String(repeating: "#", count: level) + " " + clean(inlineChildren(node)) + "\n\n"
        case "p", "dt", "dd", "figure":
            let text = clean(inlineChildren(node))
            return text.isEmpty ? "" : text + "\n\n"
        case "hr":
            return "---\n\n"
        case "pre":
            let code = node.stringValue ?? ""
            let language = ((node.children?.first as? XMLElement)?.attribute(forName: "class")?.stringValue ?? "")
                .components(separatedBy: " ").first { $0.hasPrefix("language-") }.map { String($0.dropFirst(9)) } ?? ""
            let trimmed = code.hasSuffix("\n") ? String(code.dropLast()) : code
            return "```\(language)\n\(trimmed)\n```\n\n"
        case "blockquote":
            var inner = Context()
            let text = blocks(of: node, context: &inner).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n") + "\n\n"
        case "ul", "ol":
            return list(node, ordered: name == "ol", context: &context) + (context.listDepth == 0 ? "\n" : "")
        case "table":
            return table(node) + "\n\n"
        default:
            return blocks(of: node, context: &context)
        }
    }

    private static func list(_ node: XMLNode, ordered: Bool, context: inout Context) -> String {
        var output = ""
        var number = Int((node as? XMLElement)?.attribute(forName: "start")?.stringValue ?? "") ?? 1
        let indent = String(repeating: "    ", count: context.listDepth)
        for item in node.children ?? [] where item.name?.lowercased() == "li" {
            var text = ""
            var nested = ""
            for child in item.children ?? [] {
                let name = child.name?.lowercased() ?? ""
                if name == "ul" || name == "ol" {
                    context.listDepth += 1
                    nested += list(child, ordered: name == "ol", context: &context)
                    context.listDepth -= 1
                } else if child.kind == .element, blockTags.contains(name) {
                    var inner = Context()
                    text += " " + blocks(of: child, context: &inner).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    text += inlineText(child)
                }
            }
            // Task list checkboxes from GitHub and similar sites.
            var marker = ordered ? "\(number)." : "-"
            if let box = (try? item.nodes(forXPath: ".//input[@type='checkbox']"))?.first as? XMLElement {
                marker += box.attribute(forName: "checked") != nil ? " [x]" : " [ ]"
            }
            output += indent + marker + " " + clean(text) + "\n" + nested
            number += 1
        }
        return output
    }

    private static func table(_ node: XMLNode) -> String {
        let rows = ((try? node.nodes(forXPath: ".//tr")) ?? []).map { row in
            (row.children ?? []).filter { ["td", "th"].contains($0.name?.lowercased() ?? "") }
                .map { clean(inlineChildren($0)).replacingOccurrences(of: "|", with: "\\|") }
        }.filter { !$0.isEmpty }
        guard let header = rows.first else { return "" }
        let width = rows.map(\.count).max() ?? header.count
        func pad(_ row: [String]) -> [String] { row + Array(repeating: "", count: width - row.count) }
        var lines = ["| " + pad(header).joined(separator: " | ") + " |",
                     "| " + Array(repeating: "---", count: width).joined(separator: " | ") + " |"]
        lines += rows.dropFirst().map { "| " + pad($0).joined(separator: " | ") + " |" }
        return lines.joined(separator: "\n")
    }

    private static func inlineChildren(_ node: XMLNode) -> String {
        (node.children ?? []).map(inlineText).joined()
    }

    private static func inlineText(_ node: XMLNode) -> String {
        switch node.kind {
        case .text:
            return (node.stringValue ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        case .element:
            let name = node.name?.lowercased() ?? ""
            let inner = inlineChildren(node)
            let element = node as? XMLElement
            switch name {
            case "script", "style", "head", "title", "meta", "noscript", "template": return ""
            case "strong", "b": return wrap(inner, "**")
            case "em", "i": return wrap(inner, "*")
            case "del", "s", "strike": return wrap(inner, "~~")
            case "mark": return wrap(inner, "==")
            case "code", "kbd", "samp": return inner.isEmpty ? "" : "`" + inner + "`"
            case "br": return lineBreak
            case "a":
                guard let href = element?.attribute(forName: "href")?.stringValue, !href.isEmpty,
                      !href.lowercased().hasPrefix("javascript:") else { return inner }
                let label = inner.trimmingCharacters(in: .whitespaces)
                return label.isEmpty ? "<\(href)>" : "[\(label)](\(href))"
            case "img":
                let source = element?.attribute(forName: "src")?.stringValue ?? ""
                let alt = element?.attribute(forName: "alt")?.stringValue ?? ""
                return source.isEmpty || source.hasPrefix("data:") ? alt : "![\(alt)](\(source))"
            case "sup": return "^" + inner
            case "input": return ""
            default: return inner
            }
        default:
            return ""
        }
    }

    private static func wrap(_ text: String, _ marker: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return text }
        // Keep surrounding spaces outside the markers ("** bold**" is not bold in Markdown).
        let leading = text.prefix { $0 == " " }, trailing = String(text.reversed().prefix { $0 == " " })
        return leading + marker + trimmed + marker + trailing
    }

    /// Stands in for <br> until whitespace is collapsed, then becomes a Markdown hard break.
    private static let lineBreak = "\u{E020}"

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ?\u{E020} ?", with: "  \n", options: .regularExpression)
    }

    private static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }
}

/// Find and replace with plain text or regular expressions, case and whole-word options.
public struct FindQuery: Sendable, Equatable {
    /// The search text, or the pattern when `regex` is on.
    public var text: String
    /// Treats `text` as a regular expression instead of literal text.
    public var regex = false
    /// Matches letter case exactly.
    public var caseSensitive = false
    /// Matches only where no letter, digit, or underscore touches either end.
    public var wholeWord = false
    /// Creates a query; options default to literal, case-insensitive, partial-word matching.
    public init(_ text: String, regex: Bool = false, caseSensitive: Bool = false, wholeWord: Bool = false) {
        self.text = text; self.regex = regex; self.caseSensitive = caseSensitive; self.wholeWord = wholeWord
    }

    /// The compiled expression, or an error message for an invalid regular expression.
    public func expression() -> Result<NSRegularExpression, FindError> {
        guard !text.isEmpty else { return .failure(.empty) }
        var pattern = regex ? text : NSRegularExpression.escapedPattern(for: text)
        if wholeWord { pattern = "(?<![\\p{L}\\p{N}_])(?:" + pattern + ")(?![\\p{L}\\p{N}_])" }
        do {
            return .success(try NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive]))
        } catch {
            return .failure(.invalidPattern(error.localizedDescription))
        }
    }
}

/// Why a find query cannot run.
public enum FindError: Error, Equatable, Sendable {
    /// The search text is empty.
    case empty
    /// The regular expression does not compile; the payload is the system's error message.
    case invalidPattern(String)
}

/// One match of a find query.
public struct FindMatch: Sendable, Equatable, Identifiable {
    /// Line and location, unique within one search.
    public var id: String { "\(line):\(range.location)" }
    /// UTF-16 range of the match in the whole text.
    public let range: NSRange
    /// 1-based line number of the match.
    public let line: Int
    /// The whole line, for showing context.
    public let lineText: String
}

/// Finds and replaces `FindQuery` matches in a note's text.
public enum FindReplace {
    /// Non-empty matches in document order, at most `limit`, with line numbers and line text; fails for an invalid query.
    public static func matches(in text: String, query: FindQuery, limit: Int = 10_000) -> Result<[FindMatch], FindError> {
        query.expression().map { expression in
            let ns = text as NSString
            var results: [FindMatch] = []
            var lineNumber = 1
            var scanned = 0
            for match in expression.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.range.length > 0 {
                // Count newlines incrementally to find the line.
                let gap = ns.substring(with: NSRange(location: scanned, length: match.range.location - scanned))
                lineNumber += gap.filter { $0 == "\n" || $0 == "\r\n" }.count
                scanned = match.range.location
                let lineRange = ns.lineRange(for: match.range)
                let lineText = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
                results.append(FindMatch(range: match.range, line: lineNumber, lineText: lineText))
                if results.count >= limit { break }
            }
            return results
        }
    }

    /// Replaces every match. With `regex`, the template may use $1, $2… for groups; otherwise it is literal.
    public static func replaceAll(in text: String, query: FindQuery,
                                  with template: String) -> Result<(text: String, count: Int), FindError> {
        query.expression().map { expression in
            let ns = text as NSString
            let range = NSRange(location: 0, length: ns.length)
            let count = expression.numberOfMatches(in: text, range: range)
            let safeTemplate = query.regex ? template : NSRegularExpression.escapedTemplate(for: template)
            return (expression.stringByReplacingMatches(in: text, range: range, withTemplate: safeTemplate), count)
        }
    }
}
