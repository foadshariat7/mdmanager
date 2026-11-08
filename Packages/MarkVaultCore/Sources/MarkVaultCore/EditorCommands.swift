import Foundation

/// A text change for the editor to apply: replace `range` (UTF-16) with `replacement`, then select `selection`.
public struct TextEdit: Equatable, Sendable {
    /// UTF-16 range in the current text to replace.
    public let range: NSRange
    /// Text that replaces `range`.
    public let replacement: String
    /// Selection to set afterward, as a UTF-16 range in the updated text.
    public let selection: NSRange
}

/// Editing commands as pure functions over text and selection (UTF-16 ranges, as NSTextView uses).
public enum EditorCommands {
    /// One level of list nesting: 4 spaces is valid under "- ", "1. ", and "10. " in CommonMark.
    public static let indentUnit = "    "
    private static let listMarker = try? NSRegularExpression(pattern: "^(\\s*)([-*+]|\\d{1,9}[.)])( \\[[ xX]\\])?\\s")

    // MARK: Wrapping

    /// Wraps the selection in `prefix`/`suffix`, or removes them if it is already wrapped.
    public static func toggleWrap(_ text: String, selection: NSRange, prefix: String, suffix: String) -> TextEdit {
        let ns = text as NSString
        let p = (prefix as NSString).length, s = (suffix as NSString).length
        let selected = ns.substring(with: selection)
        // Already wrapped inside the selection: **bold** selected → bold.
        if selected.hasPrefix(prefix), selected.hasSuffix(suffix), (selected as NSString).length >= p + s {
            let inner = (selected as NSString).substring(with: NSRange(location: p, length: (selected as NSString).length - p - s))
            return TextEdit(range: selection, replacement: inner,
                            selection: NSRange(location: selection.location, length: (inner as NSString).length))
        }
        // Wrapped just outside the selection: **[bold]** → bold.
        if selection.location >= p, NSMaxRange(selection) + s <= ns.length,
           ns.substring(with: NSRange(location: selection.location - p, length: p)) == prefix,
           ns.substring(with: NSRange(location: NSMaxRange(selection), length: s)) == suffix {
            let range = NSRange(location: selection.location - p, length: selection.length + p + s)
            return TextEdit(range: range, replacement: selected, selection: NSRange(location: range.location, length: selection.length))
        }
        return TextEdit(range: selection, replacement: prefix + selected + suffix,
                        selection: NSRange(location: selection.location + p, length: selection.length))
    }

    // MARK: Smart pairs

    private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "`": "`", "'": "'", "«": "»"]
    /// Characters that only wrap a selection; typed alone they are inserted as is.
    private static let wrapOnly: Set<String> = ["*", "_", "~", "="]

    /// What typing `character` should do, or nil to insert it normally.
    public static func smartType(_ text: String, selection: NSRange, character: String) -> TextEdit? {
        let ns = text as NSString
        if selection.length > 0, let close = pairs[character] ?? (wrapOnly.contains(character) ? character : nil) {
            return toggleWrap(text, selection: selection, prefix: character, suffix: close)
        }
        guard selection.length == 0 else { return nil }
        let next = selection.location < ns.length ? ns.substring(with: NSRange(location: selection.location, length: 1)) : ""
        let previous = selection.location > 0 ? ns.substring(with: NSRange(location: selection.location - 1, length: 1)) : ""
        // Typing a closing character that is already there steps over it.
        if pairs.values.contains(character), next == character, !(character == "'" && previous.first?.isLetter == true) {
            return TextEdit(range: NSRange(location: selection.location, length: 0), replacement: "",
                            selection: NSRange(location: selection.location + 1, length: 0))
        }
        guard let close = pairs[character] else { return nil }
        // Pair only before whitespace, a closing bracket, punctuation, or the end — never in the middle of a word.
        let nextAllows = next.isEmpty || next.first?.isWhitespace == true || ")]}.,;:!?".contains(next)
        let quoteLike = character == "\"" || character == "'" || character == "`"
        let previousBlocks = quoteLike && (previous.first?.isLetter == true || previous.first?.isNumber == true)
        guard nextAllows, !previousBlocks else { return nil }
        return TextEdit(range: selection, replacement: character + close,
                        selection: NSRange(location: selection.location + (character as NSString).length, length: 0))
    }

    /// Backspace between an empty pair deletes both characters.
    public static func smartDelete(_ text: String, selection: NSRange) -> TextEdit? {
        let ns = text as NSString
        guard selection.length == 0, selection.location > 0, selection.location < ns.length else { return nil }
        let previous = ns.substring(with: NSRange(location: selection.location - 1, length: 1))
        let next = ns.substring(with: NSRange(location: selection.location, length: 1))
        guard pairs[previous] == next else { return nil }
        let range = NSRange(location: selection.location - 1, length: 2)
        return TextEdit(range: range, replacement: "", selection: NSRange(location: range.location, length: 0))
    }

    // MARK: List nesting

    /// Indents (or outdents) every list item touched by the selection. Returns nil when no line is a list item,
    /// so Tab keeps its normal meaning elsewhere.
    public static func shiftListItems(_ text: String, selection: NSRange, outdent: Bool) -> TextEdit? {
        let ns = text as NSString
        // A selection ending right after a newline does not include the next line.
        var span = selection
        if span.length > 0, ns.substring(with: NSRange(location: NSMaxRange(span) - 1, length: 1)) == "\n" { span.length -= 1 }
        let lineRange = ns.lineRange(for: span)
        let block = ns.substring(with: lineRange)
        var lines = block.components(separatedBy: "\n")
        let trailingNewline = block.hasSuffix("\n")
        if trailingNewline { lines.removeLast() }
        guard lines.contains(where: { isListItem($0) }) else { return nil }
        var firstDelta = 0
        for index in lines.indices where isListItem(lines[index]) {
            let before = (lines[index] as NSString).length
            if outdent {
                let leading = lines[index].prefix { $0 == " " || $0 == "\t" }
                if leading.hasPrefix("\t") {
                    lines[index].removeFirst()
                } else {
                    lines[index].removeFirst(min(leading.count, indentUnit.count))
                }
            } else {
                lines[index] = indentUnit + lines[index]
            }
            if index == 0 { firstDelta = (lines[index] as NSString).length - before }
        }
        let body = lines.joined(separator: "\n")
        let replacement = body + (trailingNewline ? "\n" : "")
        let newSelection = selection.length == 0
            ? NSRange(location: max(lineRange.location, selection.location + firstDelta), length: 0)
            : NSRange(location: lineRange.location, length: (body as NSString).length)
        return TextEdit(range: lineRange, replacement: replacement, selection: newSelection)
    }

    /// Whether `line` starts with a bullet, ordered, or task list marker followed by whitespace.
    public static func isListItem(_ line: String) -> Bool {
        listMarker?.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    // MARK: Line prefixes (headings, lists, quotes)

    /// Block prefixes `toggleLinePrefix` can add or remove; raw values are the Markdown text.
    public enum LinePrefix: String, CaseIterable, Sendable {
        /// Headings 1–3, bullet, numbered, and task list items, and block quotes.
        case heading1 = "# ", heading2 = "## ", heading3 = "### ", bullet = "- ", numbered = "1. ", task = "- [ ] ", quote = "> "
    }

    /// Toggles a block prefix on every line in the selection (adding it, or replacing another heading/list prefix).
    public static func toggleLinePrefix(_ text: String, selection: NSRange, prefix: LinePrefix) -> TextEdit {
        let ns = text as NSString
        let lineRange = ns.lineRange(for: selection)
        let block = ns.substring(with: lineRange)
        var lines = block.components(separatedBy: "\n")
        let trailingNewline = block.hasSuffix("\n")
        if trailingNewline { lines.removeLast() }
        let existing = try? NSRegularExpression(pattern: "^(#{1,6} |[-*+] \\[[ xX]\\] |[-*+] |\\d{1,9}[.)] |> )")
        let allHave = lines.allSatisfy { $0.hasPrefix(prefix.rawValue) || $0.isEmpty }
        for index in lines.indices where !lines[index].isEmpty || lines.count == 1 {
            var line = lines[index]
            if let match = existing?.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                line = (line as NSString).substring(from: match.range.length)
            }
            lines[index] = allHave ? line : prefix.rawValue + line
        }
        let replacement = lines.joined(separator: "\n") + (trailingNewline ? "\n" : "")
        let caret = lineRange.location + (replacement as NSString).length - (trailingNewline ? 1 : 0)
        return TextEdit(range: lineRange, replacement: replacement,
                        selection: selection.length == 0 ? NSRange(location: caret, length: 0)
                            : NSRange(location: lineRange.location, length: (replacement as NSString).length - (trailingNewline ? 1 : 0)))
    }

    // MARK: Snippets

    /// Inserts `snippet`. `{|}` marks where the caret goes; `{|text|}` inserts `text` selected, so typing replaces it.
    public static func insertSnippet(_ text: String, selection: NSRange, snippet: String) -> TextEdit {
        let ns = text as NSString
        // Block snippets start on their own line.
        var content = snippet
        if snippet.contains("\n"), selection.location > 0,
           ns.substring(with: NSRange(location: selection.location - 1, length: 1)) != "\n" {
            content = "\n" + content
        }
        let ns2 = content as NSString
        // Caret marker.
        let caret = ns2.range(of: "{|}")
        if caret.location != NSNotFound {
            let clean = ns2.replacingCharacters(in: caret, with: "")
            return TextEdit(range: selection, replacement: clean,
                            selection: NSRange(location: selection.location + caret.location, length: 0))
        }
        // Selected placeholder.
        let open = ns2.range(of: "{|")
        let close = open.location == NSNotFound ? open
            : ns2.range(of: "|}", range: NSRange(location: NSMaxRange(open), length: ns2.length - NSMaxRange(open)))
        guard open.location != NSNotFound, close.location != NSNotFound else {
            return TextEdit(range: selection, replacement: content,
                            selection: NSRange(location: selection.location + ns2.length, length: 0))
        }
        let placeholder = ns2.substring(with: NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)))
        let clean = ns2.replacingCharacters(in: NSRange(location: open.location, length: NSMaxRange(close) - open.location),
                                            with: placeholder)
        return TextEdit(range: selection, replacement: clean,
                        selection: NSRange(location: selection.location + open.location, length: (placeholder as NSString).length))
    }
}

/// Formats and edits GitHub-style pipe tables.
public enum TableEditor {
    /// A parsed pipe table; every row has as many cells as the header.
    public struct Table: Equatable, Sendable {
        /// Header cells, trimmed.
        public var header: [String]
        /// Delimiter cells, one per column, which carry the column alignment.
        public var alignments: [String]   // raw delimiter cells like ":--", ":-:", "--:", "---"
        /// Body rows, padded or truncated to the header's width.
        public var rows: [[String]]
    }

    /// Table edits: reformat, add a row below or a column after the caret, or delete the caret's row or column.
    public enum Change: Sendable { case format, addRowBelow, addColumnAfter, deleteRow, deleteColumn }

    /// Where the caret is in a table: the table's line range plus the caret's row and column.
    public struct Location: Equatable, Sendable {
        /// UTF-16 range of the table's lines, without the last line's terminator.
        public let range: NSRange
        /// Caret row: 0 = header, 1 = delimiter, 2 and up = body rows.
        public let row: Int
        /// Caret column, counting from 0.
        public let column: Int
    }

    /// The table around `location`, as a line range plus the caret's row (0 = header, 1 = delimiter) and column.
    public static func locate(in text: String, at location: Int) -> Location? {
        let ns = text as NSString
        let lines = ProseScanner.splitLines(text)
        var offsets: [Int] = []
        var offset = 0
        for line in lines {
            offsets.append(offset)
            offset += (line.content as NSString).length + (line.terminator as NSString).length
        }
        guard let current = offsets.lastIndex(where: { $0 <= location }), isTableLine(lines[current].content) else { return nil }
        var first = current, last = current
        while first > 0, isTableLine(lines[first - 1].content) { first -= 1 }
        while last + 1 < lines.count, isTableLine(lines[last + 1].content) { last += 1 }
        guard last - first >= 1, isDelimiter(lines[first + 1].content) else { return nil }
        let end = last + 1 < offsets.count ? offsets[last + 1] - (lines[last].terminator as NSString).length : ns.length
        let caretInLine = location - offsets[current]
        let prefix = (lines[current].content as NSString).substring(to: min(caretInLine, (lines[current].content as NSString).length))
        let leadingPipe = lines[current].content.trimmingCharacters(in: .whitespaces).hasPrefix("|") ? 1 : 0
        let column = max(0, prefix.filter { $0 == "|" }.count - leadingPipe)
        return Location(range: NSRange(location: offsets[first], length: end - offsets[first]), row: current - first, column: column)
    }

    /// Parses a pipe-table block, or returns nil if its second line is not a delimiter row. Rows are fit to the header's width.
    public static func parse(_ block: String) -> Table? {
        let lines = ProseScanner.lines(of: block).map(String.init)
        guard lines.count >= 2, isDelimiter(lines[1]) else { return nil }
        let header = cells(lines[0])
        let width = header.count
        func fit(_ row: [String]) -> [String] { Array((row + Array(repeating: "", count: max(0, width - row.count))).prefix(width)) }
        return Table(header: header, alignments: fit(cells(lines[1])).map { $0.isEmpty ? "---" : $0 },
                     rows: lines.dropFirst(2).map { fit(cells($0)) })
    }

    /// Pads every cell so the pipes line up (width counts characters, so RTL and emoji line up visually in monospace).
    public static func render(_ table: Table) -> String {
        let columns = table.header.count
        var widths = (0..<columns).map { max(3, table.header[$0].count) }
        for row in table.rows { for column in 0..<columns { widths[column] = max(widths[column], row[column].count) } }
        func line(_ cells: [String]) -> String {
            let padded = (0..<columns).map { cells[$0] + String(repeating: " ", count: widths[$0] - cells[$0].count) }
            return "| " + padded.joined(separator: " | ") + " |"
        }
        let delimiter = "| " + (0..<columns).map { column -> String in
            let raw = table.alignments[column]
            let left = raw.hasPrefix(":"), right = raw.hasSuffix(":")
            let dashes = String(repeating: "-", count: max(1, widths[column] - (left ? 1 : 0) - (right ? 1 : 0)))
            return (left ? ":" : "") + dashes + (right ? ":" : "")
        }.joined(separator: " | ") + " |"
        return ([line(table.header), delimiter] + table.rows.map(line)).joined(separator: "\n")
    }

    /// Applies `change` to the table at `location`. Returns nil if the caret is not in a table.
    public static func apply(_ change: Change, to text: String, at location: Int) -> TextEdit? {
        guard let found = locate(in: text, at: location),
              var table = parse((text as NSString).substring(with: found.range)) else { return nil }
        let columns = table.header.count
        let column = min(found.column, columns - 1)
        let dataRow = found.row - 2   // -2: header and delimiter
        switch change {
        case .format: break
        case .addRowBelow:
            table.rows.insert(Array(repeating: "", count: columns), at: min(max(0, dataRow + 1), table.rows.count))
        case .addColumnAfter:
            table.header.insert("", at: column + 1)
            table.alignments.insert("---", at: column + 1)
            for index in table.rows.indices { table.rows[index].insert("", at: column + 1) }
        case .deleteRow:
            guard table.rows.indices.contains(dataRow) else { return nil }
            table.rows.remove(at: dataRow)
        case .deleteColumn:
            guard columns > 1 else { return nil }
            table.header.remove(at: column)
            table.alignments.remove(at: column)
            for index in table.rows.indices { table.rows[index].remove(at: column) }
        }
        let rendered = render(table)
        // Caret: start of the first cell of the affected row.
        let renderedLines = rendered.components(separatedBy: "\n")
        let targetRow = change == .addRowBelow
            ? min(max(2, found.row + 1), renderedLines.count - 1)
            : min(found.row, renderedLines.count - 1)
        let caret = found.range.location + renderedLines.prefix(targetRow).reduce(0) { $0 + ($1 as NSString).length + 1 } + 2
        let selection = NSRange(location: min(caret, found.range.location + (rendered as NSString).length), length: 0)
        return TextEdit(range: found.range, replacement: rendered, selection: selection)
    }

    static func cells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|"), !trimmed.hasSuffix("\\|") { trimmed.removeLast() }
        // Split on unescaped pipes.
        var cells: [String] = [], current = "", escaped = false
        for character in trimmed {
            if character == "|", !escaped {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    static func isTableLine(_ line: String) -> Bool { line.contains("|") && !line.trimmingCharacters(in: .whitespaces).isEmpty }

    static func isDelimiter(_ line: String) -> Bool {
        let parts = cells(line)
        return !parts.isEmpty && parts.allSatisfy { cell in
            let core = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }
}
