import Foundation
import Markdown

/// Converts Markdown into the text formats other apps expect when pasting.
public enum FormatConverter {
    /// Slack mrkdwn, Jira wiki markup, or plain text for LinkedIn with Unicode bold.
    public enum Target: Sendable { case slack, jira, linkedIn }

    /// Converts Markdown `source` (front matter dropped) to `target` markup, collapsing runs of blank lines.
    public static func convert(_ source: String, to target: Target) -> String {
        LargeStack.run { convertOnCurrentThread(NestingGuard.limit(source), to: target) }
    }

    private static func convertOnCurrentThread(_ source: String, to target: Target) -> String {
        let document = Document(parsing: FrontMatter(source).body)
        var output = ""
        for block in document.children {
            let rendered = renderBlock(block, target: target, listDepth: 0)
            if !rendered.isEmpty { output += rendered + "\n\n" }
        }
        return output.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Blocks

    private static func renderBlock(_ node: any Markup, target: Target, listDepth: Int) -> String {
        switch node {
        case let heading as Markdown.Heading:
            let text = inlines(heading, target: target)
            switch target {
            case .slack: return "*" + text + "*"
            case .jira: return "h\(heading.level). " + text
            case .linkedIn: return UnicodeStyle.bold(heading.plainText)
            }
        case is Paragraph:
            return inlines(node, target: target)
        case let code as CodeBlock:
            let body = code.code.hasSuffix("\n") ? String(code.code.dropLast()) : code.code
            switch target {
            case .slack: return "```\n" + body + "\n```"
            case .jira: return "{code" + (code.language.map { ":" + $0 } ?? "") + "}\n" + body + "\n{code}"
            case .linkedIn: return body
            }
        case is BlockQuote:
            let inner = node.children.map { renderBlock($0, target: target, listDepth: listDepth) }.joined(separator: "\n")
            switch target {
            case .slack, .linkedIn: return inner.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
            case .jira: return "{quote}\n" + inner + "\n{quote}"
            }
        case let list as UnorderedList:
            return listItems(Array(list.listItems), ordered: false, start: 1, target: target, depth: listDepth)
        case let list as OrderedList:
            return listItems(Array(list.listItems), ordered: true, start: Int(list.startIndex), target: target, depth: listDepth)
        case let table as Markdown.Table:
            return renderTable(table, target: target)
        case is ThematicBreak:
            switch target {
            case .slack, .linkedIn: return "———"
            case .jira: return "----"
            }
        case let html as HTMLBlock:
            return html.rawHTML.trimmingCharacters(in: .newlines)
        default:
            return node.children.map { renderBlock($0, target: target, listDepth: listDepth) }.joined(separator: "\n")
        }
    }

    private static func listItems(_ items: [ListItem], ordered: Bool, start: Int, target: Target, depth: Int) -> String {
        items.enumerated().map { offset, item -> String in
            var marker: String
            switch target {
            case .jira: marker = String(repeating: ordered ? "#" : "*", count: depth + 1)
            case .slack, .linkedIn: marker = String(repeating: "    ", count: depth) + (ordered ? "\(start + offset)." : "•")
            }
            if let box = item.checkbox { marker += box == .checked ? " ☑" : " ☐" }
            var lines: [String] = []
            for child in item.children {
                if child is UnorderedList || child is OrderedList {
                    lines.append(renderBlock(child, target: target, listDepth: depth + 1))
                } else {
                    lines.append(renderBlock(child, target: target, listDepth: depth))
                }
            }
            let first = lines.first ?? ""
            return ([marker + " " + first] + lines.dropFirst()).joined(separator: "\n")
        }.joined(separator: "\n")
    }

    private static func renderTable(_ table: Markdown.Table, target: Target) -> String {
        let header = Array(table.head.cells).map { inlines($0, target: target) }
        let rows = Array(table.body.rows).map { row in Array(row.cells).map { inlines($0, target: target) } }
        switch target {
        case .jira:
            return (["||" + header.joined(separator: "||") + "||"] + rows.map { "|" + $0.joined(separator: "|") + "|" })
                .joined(separator: "\n")
        case .slack, .linkedIn:
            return ([header.joined(separator: " | ")] + rows.map { $0.joined(separator: " | ") }).joined(separator: "\n")
        }
    }

    // MARK: Inlines

    private static func inlines(_ node: any Markup, target: Target) -> String {
        node.children.map { inline($0, target: target) }.joined()
    }

    private static func inline(_ node: any Markup, target: Target) -> String {
        switch node {
        case let text as Markdown.Text: return EmojiShortcodes.replace(in: text.string)
        case is SoftBreak: return target == .linkedIn ? " " : "\n"
        case is LineBreak: return "\n"
        case is Strong:
            switch target {
            case .slack, .jira: return "*" + inlines(node, target: target) + "*"
            case .linkedIn: return UnicodeStyle.bold(plain(node))
            }
        case is Emphasis:
            switch target {
            case .slack, .jira: return "_" + inlines(node, target: target) + "_"
            case .linkedIn: return UnicodeStyle.italic(plain(node))
            }
        case is Strikethrough:
            switch target {
            case .slack: return "~" + inlines(node, target: target) + "~"
            case .jira: return "-" + inlines(node, target: target) + "-"
            case .linkedIn: return plain(node).map { String($0) + "\u{0336}" }.joined()
            }
        case let code as InlineCode:
            switch target {
            case .slack: return "`" + code.code + "`"
            case .jira: return "{{" + code.code + "}}"
            case .linkedIn: return code.code
            }
        case let link as Markdown.Link:
            let label = inlines(link, target: target)
            guard let destination = link.destination, !destination.isEmpty else { return label }
            switch target {
            case .slack: return "<\(destination)|\(label)>"
            case .jira: return "[\(label)|\(destination)]"
            case .linkedIn: return label == destination ? destination : "\(label) (\(destination))"
            }
        case let image as Markdown.Image:
            let alt = plain(image)
            switch target {
            case .jira: return image.source.map { "!\($0)!" } ?? alt
            case .slack, .linkedIn: return alt
            }
        case let html as InlineHTML: return html.rawHTML
        default: return inlines(node, target: target)
        }
    }

    private static func plain(_ node: any Markup) -> String {
        if let text = node as? Markdown.Text { return text.string }
        if let code = node as? InlineCode { return code.code }
        return node.children.map(plain).joined()
    }
}

/// LinkedIn and similar sites strip formatting; Unicode "mathematical" letters keep bold and italic visible.
/// Only Latin letters and digits have such forms; other scripts (Persian, Arabic, Hebrew…) are left as they are.
public enum UnicodeStyle {
    /// Latin letters and digits as Unicode sans-serif bold; other characters are unchanged.
    public static func bold(_ text: String) -> String { map(text, upper: 0x1D5D4, lower: 0x1D5EE, digit: 0x1D7EC) }
    /// Latin letters as Unicode sans-serif italic; digits and other characters are unchanged.
    public static func italic(_ text: String) -> String { map(text, upper: 0x1D608, lower: 0x1D622, digit: nil) }

    private static func map(_ text: String, upper: UInt32, lower: UInt32, digit: UInt32?) -> String {
        var output = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let mapped: UInt32?
            switch value {
            case 0x41...0x5A: mapped = upper + value - 0x41
            case 0x61...0x7A: mapped = lower + value - 0x61
            case 0x30...0x39: mapped = digit.map { $0 + value - 0x30 }
            default: mapped = nil
            }
            output.append(mapped.flatMap(Unicode.Scalar.init) ?? scalar)
        }
        return String(output)
    }
}

/// Finds the Markdown source of a single block, for one-click copy from the preview.
public enum BlockExtractor {
    /// Blocks the preview can copy: code blocks, tables, and heading sections.
    public enum Kind: String, Sendable { case code, table, section }

    /// The `index`-th code block or table (0-based, in document order), or the section under the `index`-th heading.
    /// Code blocks return their contents; tables and sections return their Markdown source.
    public static func source(of kind: Kind, index: Int, in text: String) -> String? {
        LargeStack.run { sourceOnCurrentThread(of: kind, index: index, in: text) }
    }

    private static func sourceOnCurrentThread(of kind: Kind, index: Int, in text: String) -> String? {
        let matter = FrontMatter(text)
        let body = matter.body
        let document = Document(parsing: body)
        let lines = ProseScanner.lines(of: body).map(String.init)
        func slice(_ range: SourceRange?) -> String? {
            guard let range else { return nil }
            let first = range.lowerBound.line - 1, last = min(range.upperBound.line - 1, lines.count - 1)
            guard first >= 0, first <= last else { return nil }
            return lines[first...last].joined(separator: "\n")
        }
        switch kind {
        case .code:
            let blocks = document.children.flatMap(allCodeBlocks)
            guard blocks.indices.contains(index) else { return nil }
            let code = blocks[index].code
            return code.hasSuffix("\n") ? String(code.dropLast()) : code
        case .table:
            let tables = document.children.flatMap(allTables)
            guard tables.indices.contains(index) else { return nil }
            return slice(tables[index].range)
        case .section:
            // Same numbering as the preview's heading ids: every heading, in document order.
            let headings = document.children.flatMap(allHeadings)
            guard headings.indices.contains(index), let start = headings[index].range?.lowerBound.line else { return nil }
            let level = headings[index].level
            let next = headings.dropFirst(index + 1).first { $0.level <= level }?.range?.lowerBound.line
            let end = (next.map { $0 - 1 } ?? lines.count)
            return lines[(start - 1)..<max(start, end)].joined(separator: "\n").trimmingCharacters(in: .newlines)
        }
    }

    private static func allCodeBlocks(_ node: any Markup) -> [CodeBlock] {
        if let code = node as? CodeBlock { return [code] }
        return node.children.flatMap(allCodeBlocks)
    }

    private static func allHeadings(_ node: any Markup) -> [Markdown.Heading] {
        if let heading = node as? Markdown.Heading { return [heading] }
        return node.children.flatMap(allHeadings)
    }

    private static func allTables(_ node: any Markup) -> [Markdown.Table] {
        if let table = node as? Markdown.Table { return [table] }
        return node.children.flatMap(allTables)
    }
}
