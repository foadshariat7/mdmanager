import Foundation
import Markdown

/// The output of rendering a note.
public struct RenderedDocument: Sendable {
    /// A complete HTML page: styles, theme palette, and any bundled scripts the note needs.
    public let html: String
    /// Rendered note content only, without the page shell.
    public let bodyHTML: String
    /// The note's text without markup, one line per block.
    public let plainText: String
    /// Every heading, in document order.
    public let headings: [Heading]

    /// Body HTML without the preview's copy buttons, for copying and exporting.
    public var cleanBodyHTML: String {
        bodyHTML.replacingOccurrences(of: "<a class=\"copy-link[^\"]*\"[^>]*>[^<]*</a>", with: "", options: .regularExpression)
    }
}

/// Color palette for the preview.
public enum PreviewTheme: String, CaseIterable, Sendable {
    /// `system` follows light and dark mode; the others are fixed paper, sepia, dark, and high-contrast palettes.
    case system, paper, sepia, midnight, contrast
}

/// Typeface for the preview. Arabic-script and Hebrew text falls back to the bundled fonts in every option.
public enum PreviewFont: String, CaseIterable, Sendable {
    case system, serif, naskh, rounded
}

/// How a document is styled and which bundled scripts the page may load.
public struct RenderOptions: Sendable, Equatable {
    /// Color palette (default `.system`).
    public var theme: PreviewTheme = .system
    /// Base font size in CSS pixels (default 17).
    public var fontSize: Double = 17
    /// Line height as a multiple of the font size (default 1.85).
    public var lineHeight: Double = 1.85
    /// Maximum content width in CSS pixels (default 760).
    public var contentWidth: Int = 760
    /// Typeface (default `.system`).
    public var font: PreviewFont = .system
    /// Extra CSS appended after the built-in styles (remote resources stay blocked by the page's policy).
    public var customCSS = ""
    /// Load the bundled highlighter, KaTeX, and Mermaid from the `mv-asset:` scheme.
    public var scripts = false
    /// Digits shown in right-to-left text (the note's source is not changed).
    public var digits: Bidi.Digits = .western
    /// Show `https:` images from the web. Off by default: nothing is fetched unless the user opts in.
    public var remoteImages = false
    /// Default options: system theme and font, 17 px text, and no custom CSS, scripts, or remote images.
    public init() {}
}

/// Produces only allowlisted HTML; source HTML is displayed as escaped text.
public enum MarkdownRenderer {
    /// Returns the note a link points at, for `vault-note:` links and relative links to .md files.
    static func noteTarget(_ destination: String) -> String? {
        if destination.hasPrefix(WikiLinks.scheme + ":") {
            let raw = String(destination.dropFirst(WikiLinks.scheme.count + 1))
            return raw.removingPercentEncoding ?? raw
        }
        let path = WikiLinks.stripAnchor(destination)
        let lower = path.lowercased()
        guard !path.isEmpty, !path.contains(":"), lower.hasSuffix(".md") || lower.hasSuffix(".markdown") else { return nil }
        return path.removingPercentEncoding ?? path
    }

    /// Escapes text and turns `#tags` into `vault-tag:` links that filter the library.
    static func tagLinks(_ text: String) -> String {
        guard text.contains("#") else { return escape(text) }
        let ns = text as NSString
        var output = ""
        var cursor = 0
        for match in TagExtractor.pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var tag = ns.substring(with: match.range(at: 1))
            while let last = tag.last, "-/\u{200C}".contains(last) { tag.removeLast() }
            guard tag.contains(where: \.isLetter) else { continue }
            let length = (tag as NSString).length + 1
            output += escape(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            let encoded = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            output += "<a class=\"tag\" href=\"vault-tag:\(encoded)\"><bdi>#\(escape(tag))</bdi></a>"
            cursor = match.range.location + length
        }
        return output + escape(ns.substring(from: cursor))
    }

    /// Escapes `&`, `<`, `>`, `"`, and `'` for HTML text and attribute values.
    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Renders with default options except `theme` and `fontSize`; see `render(_:direction:options:noteKeys:)`.
    public static func render(_ source: String, direction: TextDirection = .auto,
                              theme: PreviewTheme = .system, fontSize: Double = 17,
                              noteKeys: Set<String>? = nil) -> RenderedDocument {
        var options = RenderOptions()
        options.theme = theme
        options.fontSize = fontSize
        return render(source, direction: direction, options: options, noteKeys: noteKeys)
    }

    /// - Parameter noteKeys: `WikiLinks.key` of every note in the vault; links to other keys are marked missing.
    ///   Pass nil to skip that check.
    public static func render(_ source: String, direction: TextDirection = .auto, options: RenderOptions,
                              noteKeys: Set<String>? = nil) -> RenderedDocument {
        LargeStack.run { renderOnCurrentThread(NestingGuard.limit(source), direction: direction, options: options, noteKeys: noteKeys) }
    }

    private static func renderOnCurrentThread(_ source: String, direction: TextDirection, options: RenderOptions,
                                              noteKeys: Set<String>?) -> RenderedDocument {
        let theme = options.theme
        let matter = FrontMatter(source)
        let extensions = MarkdownExtensions(matter.body)
        let document = Document(parsing: WikiLinks.rewriteForRendering(extensions.text))
        var usesCode = false, usesMath = !extensions.math.isEmpty, usesDiagrams = false
        var codeIndex = 0, tableIndex = 0
        var headings: [Heading] = []
        let dir = direction.rawValue
        let lineOffset = matter.bodyLineOffset
        let sourceLines = source.contains("[") ? ProseScanner.lines(of: source) : []
        /// 1-based line in the full source (front matter included), used for editor ↔ preview sync.
        func line(_ node: any Markup) -> String {
            guard let start = node.range?.lowerBound.line else { return "" }
            return " data-line=\"\(start + lineOffset)\""
        }
        func children(_ node: any Markup) -> String { node.children.map(renderNode).joined() }
        /// Whether text in the block being rendered displays right to left (for digit shaping).
        var blockIsRTL = direction == .rtl
        /// A block's `dir` attribute: its own `{dir=…}` marker, else the document direction. Strips the marker.
        func blockDirection(_ node: any Markup) -> String {
            guard let last = lastText(node), let found = Bidi.blockMarker(in: last.string) else {
                blockIsRTL = Bidi.isRightToLeft(plainText(node), direction: direction)
                return dir
            }
            strippedMarkers.insert(position(last))
            blockIsRTL = Bidi.isRightToLeft(plainText(node), direction: found.direction)
            return found.direction.rawValue
        }
        func lastText(_ node: any Markup) -> Markdown.Text? {
            var current: (any Markup)? = node
            while let markup = current {
                if let text = markup as? Markdown.Text { return text }
                current = markup.children.reversed().first { !($0 is SoftBreak) && !($0 is LineBreak) }
                if current is ListItem || current is UnorderedList || current is OrderedList { return nil }
            }
            return nil
        }
        func plainText(_ node: any Markup) -> String {
            if let text = node as? Markdown.Text { return text.string }
            return node.children.map(plainText).joined(separator: " ")
        }
        /// Text nodes whose trailing `{dir=…}` marker is removed, keyed by source position.
        var strippedMarkers = Set<String>()
        func position(_ node: any Markup) -> String {
            node.range.map { "\($0.lowerBound.line):\($0.lowerBound.column)" } ?? ""
        }
        func renderNode(_ node: any Markup) -> String {
            switch node {
            case let heading as Markdown.Heading:
                let id = "heading-\(headings.count)"
                headings.append(Heading(id: id, title: extensions.plain(heading.plainText), level: heading.level,
                                        line: (heading.range?.lowerBound.line ?? 1) + lineOffset))
                let copy = "<a class=\"copy-link heading-copy\" href=\"vault-copy:section-\(headings.count - 1)\" title=\"Copy this section\" aria-label=\"Copy this section\">⧉</a>"
                let headingDir = blockDirection(heading)
                return "<h\(heading.level) id=\"\(id)\" dir=\"\(headingDir)\"\(line(heading))>\(children(heading))\(copy)</h\(heading.level)>"
            case let text as Markdown.Text:
                var ancestor = text.parent
                while let current = ancestor, !(current is Markdown.Link) { ancestor = current.parent }
                var string = EmojiShortcodes.replace(in: text.string)
                if strippedMarkers.contains(position(text)) {
                    string = Bidi.blockMarker(in: string)?.stripped ?? string
                }
                if blockIsRTL { string = Bidi.localizeDigits(string, options.digits) }
                return ancestor == nil ? tagLinks(string) : escape(string)
            case is Paragraph:
                let paragraphDir = blockDirection(node)
                return "<p dir=\"\(paragraphDir)\"\(line(node))>\(children(node))</p>"
            case is Strong: return "<strong>\(children(node))</strong>"
            case is Emphasis: return "<em>\(children(node))</em>"
            case is Strikethrough: return "<del>\(children(node))</del>"
            case let code as InlineCode: return "<code dir=\"ltr\">\(escape(code.code))</code>"
            case let code as CodeBlock:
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
                return "<div class=\"code-label\" dir=\"ltr\"\(line(code))>\(escape(language.isEmpty ? "code" : language))<a class=\"copy-link\" href=\"vault-copy:code-\(index)\" title=\"Copy code\" aria-label=\"Copy code\">⧉ Copy</a></div><pre dir=\"ltr\"><code\(languageClass)>\(escape(content))</code></pre>"
            case is BlockQuote:
                let inner = children(node)
                if let (callout, rest) = extensions.callout(in: inner) {
                    let style = calloutStyle(callout.kind)
                    let title = callout.title.isEmpty ? callout.kind.prefix(1).uppercased() + callout.kind.dropFirst() : callout.title
                    return "<div class=\"callout callout-\(style.name)\" dir=\"\(dir)\"\(line(node))><div class=\"callout-title\"><span class=\"callout-icon\" aria-hidden=\"true\">\(style.icon)</span> \(tagLinks(EmojiShortcodes.replace(in: title)))</div>\(rest)</div>"
                }
                return "<blockquote dir=\"\(dir)\"\(line(node))>\(inner)</blockquote>"
            case is UnorderedList: return "<ul dir=\"\(dir)\">\(children(node))</ul>"
            case let list as OrderedList: return "<ol dir=\"\(dir)\" start=\"\(list.startIndex)\">\(children(node))</ol>"
            case let item as ListItem:
                let sourceLine = (item.range?.lowerBound.line ?? 0) + lineOffset
                let check = item.checkbox.map { box in
                    let checked = box == .checked
                    // The line fingerprint lets the app refuse a click if the note changed since this render.
                    let hash = sourceLines.indices.contains(sourceLine - 1) ? TaskParser.lineHash(sourceLines[sourceLine - 1]) : ""
                    return "<a class=\"task-box\(checked ? " checked" : "")\" href=\"vault-task:\(sourceLine)-\(hash)\" role=\"checkbox\" aria-checked=\"\(checked)\" title=\"\(checked ? "Mark as not done" : "Mark as done")\"></a>"
                } ?? ""
                let itemDir = Array(item.children).first.map(blockDirection) ?? dir
                return "<li\(item.checkbox == nil ? "" : " class=\"task\(item.checkbox == .checked ? " done" : "")\"") dir=\"\(itemDir)\"\(line(item))>\(check)\(children(node))</li>"
            case is Table:
                let index = tableIndex
                tableIndex += 1
                return "<div class=\"table-scroll\"\(line(node))><a class=\"copy-link table-copy\" href=\"vault-copy:table-\(index)\" title=\"Copy table\" aria-label=\"Copy table\">⧉</a><table>\(children(node))</table></div>"
            case is Table.Head: return "<thead><tr>\(children(node))</tr></thead>"
            case is Table.Body: return "<tbody>\(children(node))</tbody>"
            case is Table.Row: return "<tr>\(children(node))</tr>"
            case is Table.Cell:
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
            case let link as Markdown.Link:
                if let target = link.destination, let note = noteTarget(target) {
                    let missing = noteKeys.map { keys in
                        !keys.contains(WikiLinks.key(note)) && !keys.contains(WikiLinks.key((note as NSString).lastPathComponent))
                    } ?? false
                    let encoded = note.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                    return "<a class=\"note-link\(missing ? " missing" : "")\" href=\"\(WikiLinks.scheme):\(encoded)\" title=\"\(escape(note))\"><bdi>\(children(node))</bdi></a>"
                }
                guard let target = link.destination, let url = URL(string: target),
                      ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") || target.hasPrefix("#") else {
                    return children(node)
                }
                return "<a href=\"\(escape(target))\"><bdi>\(children(node))</bdi></a>"
            case let image as Markdown.Image:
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
            case let html as HTMLBlock: return "<pre\(line(html))>\(escape(html.rawHTML))</pre>"
            case let html as InlineHTML: return escape(html.rawHTML)
            case is ThematicBreak: return "<hr\(line(node))>"
            case is SoftBreak: return "\n"
            case is LineBreak: return "<br>"
            default: return children(node)
            }
        }
        let body = extensions.restore(renderNode(document)) { footnote in
            renderOnCurrentThread(footnote, direction: direction, options: RenderOptions(), noteKeys: noteKeys).bodyHTML
        }
        let palette: String
        switch theme {
        case .system: palette = ":root{color-scheme:light dark;--bg:light-dark(#fffefa,#202223);--fg:light-dark(#323b3b,#e0e6e3);--muted:light-dark(#73827b,#9baaa3);--line:light-dark(#e8ece7,#3a4540);--accent:light-dark(#37745a,#8bcab0);--code:light-dark(#f1f4ef,#2b342f)}"
        case .paper: palette = ":root{--bg:#fffefa;--fg:#323b3b;--muted:#73827b;--line:#e8ece7;--accent:#37745a;--code:#f1f4ef}"
        case .sepia: palette = ":root{--bg:#f5eddb;--fg:#534635;--muted:#8a785e;--line:#dfd1b9;--accent:#856037;--code:#ece0c7}"
        case .midnight: palette = ":root{--bg:#202523;--fg:#e0e6e3;--muted:#9baaa3;--line:#3a4540;--accent:#8bcab0;--code:#2b342f}"
        case .contrast: palette = ":root{--bg:#fff;--fg:#000;--muted:#333;--line:#000;--accent:#0645ad;--code:#eee}"
        }
        let html = shell(body: body, direction: dir, palette: palette, options: options,
                         code: usesCode, math: usesMath, diagrams: usesDiagrams)
        func plain(_ node: any Markup) -> String {
            if let text = node as? Markdown.Text { return text.string }
            if let code = node as? InlineCode { return code.code }
            if let code = node as? CodeBlock { return code.code }
            let content = node.children.map(plain).joined()
            return node is BlockMarkup ? content + "\n" : content
        }
        return RenderedDocument(html: html, bodyHTML: body, plainText: extensions.plain(plain(document)), headings: headings)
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

    /// The page around rendered content. Scripts, when enabled, load only from the app bundle (`mv-asset:`);
    /// the content itself never contains script, so nothing in a note can run code.
    private static func shell(body: String, direction: String, palette: String, options: RenderOptions,
                              code: Bool, math: Bool, diagrams: Bool) -> String {
        let asset = "mv-asset://local/"
        let scriptPolicy = options.scripts ? " script-src \(asset);" : ""
        let fonts = """
        @font-face{font-family:"Vazirmatn";src:url("\(asset)Vazirmatn.ttf") format("truetype");font-weight:100 900;unicode-range:U+0600-06FF,U+0750-077F,U+08A0-08FF,U+FB50-FDFF,U+FE70-FEFF,U+200C-200F}
        @font-face{font-family:"Noto Naskh Arabic";src:url("\(asset)NotoNaskhArabic.ttf") format("truetype");font-weight:400 700;unicode-range:U+0600-06FF,U+0750-077F,U+08A0-08FF,U+FB50-FDFF,U+FE70-FEFF,U+200C-200F}
        @font-face{font-family:"Noto Sans Hebrew";src:url("\(asset)NotoSansHebrew.ttf") format("truetype");font-weight:100 900;unicode-range:U+0590-05FF,U+FB1D-FB4F}
        """
        let family: String
        switch options.font {
        case .system: family = "-apple-system,BlinkMacSystemFont,\"Vazirmatn\",\"Noto Sans Hebrew\",sans-serif"
        case .serif: family = "\"New York\",ui-serif,Georgia,\"Noto Naskh Arabic\",\"Noto Sans Hebrew\",serif"
        case .naskh: family = "-apple-system,BlinkMacSystemFont,\"Noto Naskh Arabic\",\"Noto Sans Hebrew\",sans-serif"
        case .rounded: family = "ui-rounded,-apple-system,\"Vazirmatn\",\"Noto Sans Hebrew\",sans-serif"
        }
        var head = ""
        if options.scripts {
            if code {
                switch options.theme {
                case .system:
                    head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-light.css\" media=\"(prefers-color-scheme: light)\">"
                    head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-dark.css\" media=\"(prefers-color-scheme: dark)\">"
                case .midnight: head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-dark.css\">"
                default: head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-light.css\">"
                }
                head += "<script src=\"\(asset)mv-highlight.min.js\" defer></script>"
            }
            if math { head += "<link rel=\"stylesheet\" href=\"\(asset)katex.min.css\"><script src=\"\(asset)katex.min.js\" defer></script>" }
            if diagrams { head += "<script src=\"\(asset)mermaid.min.js\" defer></script>" }
            head += "<script src=\"\(asset)mv-preview.js\" defer></script>"
        }
        return """
        <!doctype html><html dir="\(direction)" data-theme="\(options.theme.rawValue)"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none';\(scriptPolicy) style-src 'unsafe-inline' \(asset); font-src \(asset) data:; img-src vault-asset: \(asset) data:\(options.remoteImages ? " https:" : ""); base-uri 'none'; form-action 'none'">
        \(head)<style>\(palette)\(fonts)
        *{box-sizing:border-box}html{background:var(--bg);color:var(--fg)}
        body{font-family:\(family);font-size:\(options.fontSize)px;line-height:\(options.lineHeight);margin:0;padding:48px 52px 100px;overflow-wrap:anywhere}
        article{max-width:\(options.contentWidth)px;margin:auto}h1,h2,h3,h4{line-height:1.35;letter-spacing:-.025em;font-weight:650;margin:1.5em 0 .65em}h1{font-size:2.1em;margin-top:0}h2{font-size:1.45em;border-bottom:1px solid var(--line);padding-bottom:.4em}h3{font-size:1.12em}
        :is(h1,h2,h3,h4,p,li,td,th):dir(rtl){letter-spacing:0;line-height:calc(\(options.lineHeight)em + .15em)}:is(h1,h2,h3,h4):dir(rtl){line-height:1.6}
        p{margin:.8em 0 1.2em}a{color:var(--accent);text-underline-offset:3px}a.note-link{text-decoration:none;border-bottom:1px solid color-mix(in srgb,var(--accent) 40%,transparent)}a.tag{text-decoration:none;font-size:.88em;padding:.05em .4em;border-radius:5px;background:color-mix(in srgb,var(--accent) 12%,transparent)}a.note-link.missing{color:var(--muted);border-bottom-style:dashed}
        code{font-family:ui-monospace,Menlo,monospace;font-size:.84em;background:var(--code);padding:.16em .35em;border-radius:4px;unicode-bidi:isolate;display:inline-block}
        pre{background:var(--code);padding:18px 22px;overflow:auto;border-radius:0 0 8px 8px;margin-top:0;text-align:left;white-space:pre}pre code{background:none;padding:0;display:block;line-height:1.65}pre code.hljs{background:none;padding:0}
        .code-label{font:11px ui-monospace,monospace;color:var(--muted);background:var(--code);border-bottom:1px solid var(--line);padding:9px 22px;border-radius:8px 8px 0 0;margin-top:24px}
        blockquote{border-inline-start:3px solid var(--accent);background:var(--code);margin:24px 0;padding:2px 24px;color:var(--fg);border-radius:0 6px 6px 0}li{padding-inline-start:5px}li p{display:inline}li.task{list-style:none;margin-inline-start:-22px}li.task.done>p,li.task.done{color:var(--muted)}a.task-box{display:inline-block;width:15px;height:15px;border:1.5px solid var(--muted);border-radius:4px;margin-inline-end:9px;vertical-align:-2px;text-decoration:none}a.task-box:hover{border-color:var(--accent)}a.task-box.checked{background:var(--accent);border-color:var(--accent);background-image:linear-gradient(45deg,transparent 45%,var(--bg) 45%,var(--bg) 55%,transparent 55%)}@media print{a.task-box{border-color:#666}}ul,ol{padding-inline-start:26px}
        table{width:100%;border-collapse:collapse;font-size:.9em}th,td{padding:11px 15px;border:1px solid var(--line);text-align:start}th{background:var(--code);font-weight:600}.table-scroll{overflow:auto;margin:24px 0}.align-start{text-align:start}.align-center{text-align:center}.align-end{text-align:end}
        hr{border:0;border-top:1px solid var(--line);margin:32px 0}img{max-width:100%;border-radius:8px}.asset-note{color:var(--muted);font-style:italic}
        .callout{--c:#3b82f6;border-inline-start:4px solid var(--c);background:color-mix(in srgb,var(--c) 9%,var(--bg));border-radius:8px;padding:12px 20px;margin:24px 0}.callout-title{font-weight:650;color:var(--c);margin-bottom:4px}.callout>p:last-child{margin-bottom:.4em}
        .callout-tip{--c:#16a34a}.callout-important{--c:#9333ea}.callout-warning{--c:#d97706}.callout-danger{--c:#dc2626}.callout-example{--c:#7c3aed}.callout-quote{--c:var(--muted)}
        .math-display{display:block;text-align:center;margin:1.2em 0;overflow-x:auto;unicode-bidi:isolate}.math-inline{unicode-bidi:isolate}.math:not(.rendered){font-family:ui-monospace,Menlo,monospace;font-size:.9em;color:var(--muted)}
        .mermaid{display:block;text-align:center;margin:24px 0;unicode-bidi:isolate}.mermaid:not([data-processed]){white-space:pre;text-align:left;font:12px ui-monospace,monospace;background:var(--code);padding:16px;border-radius:8px}
        .copy-link{text-decoration:none;color:var(--muted);font:11px -apple-system,sans-serif;opacity:0;transition:opacity .15s}.code-label .copy-link{float:right;opacity:.75}.code-label .copy-link:hover,.copy-link:focus{opacity:1;color:var(--accent)}
        h1:hover .heading-copy,h2:hover .heading-copy,h3:hover .heading-copy,h4:hover .heading-copy{opacity:.7}.heading-copy{margin-inline-start:.4em;font-size:.5em;vertical-align:middle}
        .table-scroll{position:relative}.table-copy{position:absolute;inset-inline-end:6px;top:4px}.table-scroll:hover .table-copy{opacity:.8}@media print{.copy-link{display:none}}
        .footnotes{font-size:.88em;color:var(--muted);margin-top:48px}.footnotes ol{padding-inline-start:22px}.footnote-ref a{text-decoration:none;font-size:.8em}.footnote-back{text-decoration:none}
        @media(max-width:500px){body{padding:28px 24px}}@media print{body{padding:0;background:white;color:black}pre,blockquote,tr,.callout,.mermaid{break-inside:avoid}}
        @media(prefers-contrast:more){:root{--muted:var(--fg);--line:var(--fg)}}@media(prefers-reduced-motion:reduce){*{scroll-behavior:auto!important;animation:none!important;transition:none!important}}
        \(options.customCSS.replacingOccurrences(of: "</", with: "<\\/"))
        </style></head><body><article>\(body)</article></body></html>
        """
    }
}
