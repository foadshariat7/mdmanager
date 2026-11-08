import Foundation
import Markdown

/// Renders one parsed note to allowlisted HTML, collecting headings and which bundled scripts the page needs.
/// Used once per render by `MarkdownRenderer`; it keeps the per-render state (counters, block direction).
final class MarkdownHTMLRenderer {
    private let extensions: MarkdownExtensions
    private let direction: TextDirection
    private let options: RenderOptions
    private let noteKeys: Set<String>?
    private let dir: String
    private let lineOffset: Int
    private let sourceLines: [Substring]

    private(set) var usesCode = false
    private(set) var usesMath: Bool
    private(set) var usesDiagrams = false
    private(set) var headings: [Heading] = []
    private var codeIndex = 0
    private var tableIndex = 0
    /// Whether text in the block being rendered displays right to left (for digit shaping).
    private var blockIsRTL: Bool
    /// Text nodes whose trailing `{dir=…}` marker is removed, keyed by source position.
    private var strippedMarkers = Set<String>()

    init(source: String, lineOffset: Int, extensions: MarkdownExtensions, direction: TextDirection,
         options: RenderOptions, noteKeys: Set<String>?) {
        self.extensions = extensions
        self.direction = direction
        self.options = options
        self.noteKeys = noteKeys
        self.dir = direction.rawValue
        self.lineOffset = lineOffset
        self.sourceLines = source.contains("[") ? ProseScanner.lines(of: source) : []
        self.usesMath = !extensions.math.isEmpty
        self.blockIsRTL = direction == .rtl
    }

    // MARK: Helpers

    /// 1-based line in the full source (front matter included), used for editor ↔ preview sync.
    private func line(_ node: any Markup) -> String {
        guard let start = node.range?.lowerBound.line else { return "" }
        return " data-line=\"\(start + lineOffset)\""
    }

    private func children(_ node: any Markup) -> String { node.children.map { render($0) }.joined() }

    /// A block's `dir` attribute: its own `{dir=…}` marker, else the document direction. Strips the marker.
    private func blockDirection(_ node: any Markup) -> String {
        guard let last = lastText(node), let found = Bidi.blockMarker(in: last.string) else {
            blockIsRTL = Bidi.isRightToLeft(plainText(node), direction: direction)
            return dir
        }
        strippedMarkers.insert(position(last))
        blockIsRTL = Bidi.isRightToLeft(plainText(node), direction: found.direction)
        return found.direction.rawValue
    }

    private func lastText(_ node: any Markup) -> Markdown.Text? {
        var current: (any Markup)? = node
        while let markup = current {
            if let text = markup as? Markdown.Text { return text }
            current = markup.children.reversed().first { !($0 is SoftBreak) && !($0 is LineBreak) }
            if current is ListItem || current is UnorderedList || current is OrderedList { return nil }
        }
        return nil
    }

    private func plainText(_ node: any Markup) -> String {
        if let text = node as? Markdown.Text { return text.string }
        return node.children.map(plainText).joined(separator: " ")
    }

    private func position(_ node: any Markup) -> String {
        node.range.map { "\($0.lowerBound.line):\($0.lowerBound.column)" } ?? ""
    }

    private func escape(_ text: String) -> String { MarkdownRenderer.escape(text) }

    // MARK: Nodes

    func render(_ node: any Markup) -> String {
        switch node {
        case let heading as Markdown.Heading: return render(heading: heading)
        case let text as Markdown.Text: return render(text: text)
        case is Paragraph:
            let paragraphDir = blockDirection(node)
            return "<p dir=\"\(paragraphDir)\"\(line(node))>\(children(node))</p>"
        case is Strong: return "<strong>\(children(node))</strong>"
        case is Emphasis: return "<em>\(children(node))</em>"
        case is Strikethrough: return "<del>\(children(node))</del>"
        case let code as InlineCode: return "<code dir=\"ltr\">\(escape(code.code))</code>"
        case let code as CodeBlock: return render(codeBlock: code)
        case is BlockQuote: return render(blockQuote: node)
        case is UnorderedList: return "<ul dir=\"\(dir)\">\(children(node))</ul>"
        case let list as OrderedList: return "<ol dir=\"\(dir)\" start=\"\(list.startIndex)\">\(children(node))</ol>"
        case let item as ListItem: return render(listItem: item)
        case is Table: return render(table: node)
        case is Table.Head: return "<thead><tr>\(children(node))</tr></thead>"
        case is Table.Body: return "<tbody>\(children(node))</tbody>"
        case is Table.Row: return "<tr>\(children(node))</tr>"
        case is Table.Cell: return render(cell: node)
        case let link as Markdown.Link: return render(link: link)
        case let image as Markdown.Image: return render(image: image)
        case let html as HTMLBlock: return "<pre\(line(html))>\(escape(html.rawHTML))</pre>"
        case let html as InlineHTML: return escape(html.rawHTML)
        case is ThematicBreak: return "<hr\(line(node))>"
        case is SoftBreak: return "\n"
        case is LineBreak: return "<br>"
        default: return children(node)
        }
    }

    private func render(heading: Markdown.Heading) -> String {
        let id = "heading-\(headings.count)"
        headings.append(Heading(id: id, title: extensions.plain(heading.plainText), level: heading.level,
                                line: (heading.range?.lowerBound.line ?? 1) + lineOffset))
        let copy = "<a class=\"copy-link heading-copy\" href=\"vault-copy:section-\(headings.count - 1)\" "
            + "title=\"Copy this section\" aria-label=\"Copy this section\">⧉</a>"
        let headingDir = blockDirection(heading)
        let level = heading.level
        return "<h\(level) id=\"\(id)\" dir=\"\(headingDir)\"\(line(heading))>\(children(heading))\(copy)</h\(level)>"
    }

    private func render(text: Markdown.Text) -> String {
        var ancestor = text.parent
        while let current = ancestor, !(current is Markdown.Link) { ancestor = current.parent }
        var string = EmojiShortcodes.replace(in: text.string)
        if strippedMarkers.contains(position(text)) {
            string = Bidi.blockMarker(in: string)?.stripped ?? string
        }
        if blockIsRTL { string = Bidi.localizeDigits(string, options.digits) }
        return ancestor == nil ? MarkdownRenderer.tagLinks(string) : escape(string)
    }

    private func render(codeBlock code: CodeBlock) -> String {
        let content = code.code.hasSuffix("\n") ? String(code.code.dropLast()) : code.code
        let index = codeIndex
        codeIndex += 1
        let language = (code.language ?? "").split(separator: " ").first.map(String.init)?
            .filter { $0.isLetter || $0.isNumber || "_+-#".contains($0) }.lowercased() ?? ""
        if language == "mermaid" {
            usesDiagrams = true
            return "<div class=\"mermaid\" dir=\"ltr\"\(line(code))>\(escape(content))</div>"
        }
        if language == "math" || language == "latex" || language == "tex" {
            usesMath = true
            return "<div class=\"math math-display\" dir=\"ltr\"\(line(code))>\(escape(content))</div>"
        }
        usesCode = true
        let languageClass = language.isEmpty ? "" : " class=\"language-\(language)\""
        // The wrapper keeps the label and its code on the same printed page.
        return "<div class=\"code-block\">"
            + "<div class=\"code-label\" dir=\"ltr\"\(line(code))>\(escape(language.isEmpty ? "code" : language))"
            + "<a class=\"copy-link\" href=\"vault-copy:code-\(index)\" title=\"Copy code\" aria-label=\"Copy code\">⧉ Copy</a></div>"
            + "<pre dir=\"ltr\"><code\(languageClass)>\(escape(content))</code></pre></div>"
    }

    private func render(blockQuote node: any Markup) -> String {
        let inner = children(node)
        if let (callout, rest) = extensions.callout(in: inner) {
            let style = Self.calloutStyle(callout.kind)
            let title = callout.title.isEmpty ? callout.kind.prefix(1).uppercased() + callout.kind.dropFirst() : callout.title
            return "<div class=\"callout callout-\(style.name)\" dir=\"\(dir)\"\(line(node))><div class=\"callout-title\">"
                + "<span class=\"callout-icon\" aria-hidden=\"true\">\(style.icon)</span> "
                + "\(MarkdownRenderer.tagLinks(EmojiShortcodes.replace(in: title)))</div>\(rest)</div>"
        }
        return "<blockquote dir=\"\(dir)\"\(line(node))>\(inner)</blockquote>"
    }

    private func render(listItem item: ListItem) -> String {
        let sourceLine = (item.range?.lowerBound.line ?? 0) + lineOffset
        let check = item.checkbox.map { box in
            let checked = box == .checked
            // The line fingerprint lets the app refuse a click if the note changed since this render.
            let hash = sourceLines.indices.contains(sourceLine - 1) ? TaskParser.lineHash(sourceLines[sourceLine - 1]) : ""
            return "<a class=\"task-box\(checked ? " checked" : "")\" href=\"vault-task:\(sourceLine)-\(hash)\" role=\"checkbox\" "
                + "aria-checked=\"\(checked)\" title=\"\(checked ? "Mark as not done" : "Mark as done")\"></a>"
        } ?? ""
        let itemDir = Array(item.children).first.map(blockDirection) ?? dir
        let taskClass = item.checkbox == nil ? "" : " class=\"task\(item.checkbox == .checked ? " done" : "")\""
        return "<li\(taskClass) dir=\"\(itemDir)\"\(line(item))>\(check)\(children(item))</li>"
    }

    private func render(table node: any Markup) -> String {
        let index = tableIndex
        tableIndex += 1
        return "<div class=\"table-scroll\"\(line(node))>"
            + "<a class=\"copy-link table-copy\" href=\"vault-copy:table-\(index)\" title=\"Copy table\" aria-label=\"Copy table\">⧉</a>"
            + "<table>\(children(node))</table></div>"
    }

    private func render(cell node: any Markup) -> String {
        let tag = node.parent is Table.Head ? "th" : "td"
        var table: Markup? = node.parent
        while let current = table, !(current is Table) { table = current.parent }
        let alignments = (table as? Table)?.columnAlignments ?? []
        let column = node.indexInParent
        let alignment: String
        switch alignments.indices.contains(column) ? alignments[column] : nil {
        case .left: alignment = " class=\"align-start\""
        case .center: alignment = " class=\"align-center\""
        case .right: alignment = " class=\"align-end\""
        default: alignment = ""
        }
        let cellDir = blockDirection(node)
        return "<\(tag) dir=\"\(cellDir)\"\(alignment)>\(children(node))</\(tag)>"
    }

    private func render(link: Markdown.Link) -> String {
        if let target = link.destination, let note = MarkdownRenderer.noteTarget(target) {
            let missing = noteKeys.map { keys in
                !keys.contains(WikiLinks.key(note)) && !keys.contains(WikiLinks.key((note as NSString).lastPathComponent))
            } ?? false
            let encoded = note.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            return "<a class=\"note-link\(missing ? " missing" : "")\" href=\"\(WikiLinks.scheme):\(encoded)\" "
                + "title=\"\(escape(note))\"><bdi>\(children(link))</bdi></a>"
        }
        guard let target = link.destination, let url = URL(string: target),
              ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") || target.hasPrefix("#") else {
            return children(link)
        }
        return "<a href=\"\(escape(target))\"><bdi>\(children(link))</bdi></a>"
    }

    private func render(image: Markdown.Image) -> String {
        if options.remoteImages, let source = image.source, let url = URL(string: source),
           url.scheme?.lowercased() == "https", url.host != nil {
            return "<img src=\"\(escape(source))\" alt=\"\(escape(image.plainText))\" referrerpolicy=\"no-referrer\">"
        }
        guard let source = image.source, let url = URL(string: source), url.scheme == nil,
              !source.hasPrefix("/"), !source.contains("..") else {
            return "<span class=\"asset-note\">Image: \(escape(image.plainText)) (remote loading disabled)</span>"
        }
        let encoded = source.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return "<img src=\"vault-asset://local/\(escape(encoded))\" alt=\"\(escape(image.plainText))\">"
    }

    private static func calloutStyle(_ kind: String) -> (name: String, icon: String) {
        switch kind {
        case "tip", "hint", "success", "check", "done": ("tip", "💡")
        case "important", "question", "help", "faq": ("important", "❗")
        case "warning", "caution", "attention": ("warning", "⚠️")
        case "danger", "error", "bug", "failure", "fail", "missing": ("danger", "⛔")
        case "example": ("example", "🧪")
        case "quote", "cite": ("quote", "❝")
        default: ("note", "ℹ️")
        }
    }
}
