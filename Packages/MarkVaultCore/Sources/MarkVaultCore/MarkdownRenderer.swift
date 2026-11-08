import Foundation
import Markdown

public struct RenderedDocument: Sendable {
    public let html: String
    public let bodyHTML: String
    public let plainText: String
    public let headings: [Heading]
}

public enum PreviewTheme: String, CaseIterable, Sendable {
    case system, paper, sepia, midnight, contrast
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

    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// - Parameter noteKeys: `WikiLinks.key` of every note in the vault; links to other keys are marked missing.
    ///   Pass nil to skip that check.
    public static func render(_ source: String, direction: TextDirection = .auto,
                              theme: PreviewTheme = .system, fontSize: Double = 17,
                              noteKeys: Set<String>? = nil) -> RenderedDocument {
        let matter = FrontMatter(source)
        let document = Document(parsing: WikiLinks.rewriteForRendering(matter.body))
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
        func renderNode(_ node: any Markup) -> String {
            switch node {
            case let heading as Markdown.Heading:
                let id = "heading-\(headings.count)"
                headings.append(Heading(id: id, title: heading.plainText, level: heading.level,
                                        line: heading.range?.lowerBound.line ?? 1))
                return "<h\(heading.level) id=\"\(id)\" dir=\"\(dir)\"\(line(heading))>\(children(heading))</h\(heading.level)>"
            case let text as Markdown.Text:
                var ancestor = text.parent
                while let current = ancestor, !(current is Markdown.Link) { ancestor = current.parent }
                return ancestor == nil ? tagLinks(text.string) : escape(text.string)
            case is Paragraph: return "<p dir=\"\(dir)\"\(line(node))>\(children(node))</p>"
            case is Strong: return "<strong>\(children(node))</strong>"
            case is Emphasis: return "<em>\(children(node))</em>"
            case is Strikethrough: return "<del>\(children(node))</del>"
            case let code as InlineCode: return "<code dir=\"ltr\">\(escape(code.code))</code>"
            case let code as CodeBlock:
                return "<div class=\"code-label\" dir=\"ltr\"\(line(code))>\(escape(code.language ?? "code"))</div><pre dir=\"ltr\"><code>\(escape(code.code))</code></pre>"
            case is BlockQuote: return "<blockquote dir=\"\(dir)\"\(line(node))>\(children(node))</blockquote>"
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
                return "<li\(item.checkbox == nil ? "" : " class=\"task\(item.checkbox == .checked ? " done" : "")\"") dir=\"\(dir)\"\(line(item))>\(check)\(children(node))</li>"
            case is Table: return "<div class=\"table-scroll\"\(line(node))><table>\(children(node))</table></div>"
            case is Table.Head: return "<thead><tr>\(children(node))</tr></thead>"
            case is Table.Body: return "<tbody>\(children(node))</tbody>"
            case is Table.Row: return "<tr>\(children(node))</tr>"
            case is Table.Cell:
                let tag = node.parent is Table.Head ? "th" : "td"
                return "<\(tag) dir=\"\(dir)\">\(children(node))</\(tag)>"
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
        let body = renderNode(document)
        let palette: String
        switch theme {
        case .system: palette = ":root{color-scheme:light dark;--bg:light-dark(#fffefa,#202223);--fg:light-dark(#323b3b,#e0e6e3);--muted:light-dark(#73827b,#9baaa3);--line:light-dark(#e8ece7,#3a4540);--accent:light-dark(#37745a,#8bcab0);--code:light-dark(#f1f4ef,#2b342f)}"
        case .paper: palette = ":root{--bg:#fffefa;--fg:#323b3b;--muted:#73827b;--line:#e8ece7;--accent:#37745a;--code:#f1f4ef}"
        case .sepia: palette = ":root{--bg:#f5eddb;--fg:#534635;--muted:#8a785e;--line:#dfd1b9;--accent:#856037;--code:#ece0c7}"
        case .midnight: palette = ":root{--bg:#202523;--fg:#e0e6e3;--muted:#9baaa3;--line:#3a4540;--accent:#8bcab0;--code:#2b342f}"
        case .contrast: palette = ":root{--bg:#fff;--fg:#000;--muted:#333;--line:#000;--accent:#0645ad;--code:#eee}"
        }
        let html = """
        <!doctype html><html dir="\(dir)"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src vault-asset:; base-uri 'none'; form-action 'none'">
        <style>\(palette)
        *{box-sizing:border-box}html{background:var(--bg);color:var(--fg)}
        body{font-family:-apple-system,BlinkMacSystemFont,'Geeza Pro',sans-serif;font-size:\(fontSize)px;line-height:1.85;margin:0;padding:48px 52px 100px;overflow-wrap:anywhere}
        article{max-width:760px;margin:auto}h1,h2,h3,h4{line-height:1.35;letter-spacing:-.025em;font-weight:650;margin:1.5em 0 .65em}h1{font-size:2.1em;margin-top:0}h2{font-size:1.45em;border-bottom:1px solid var(--line);padding-bottom:.4em}h3{font-size:1.12em}
        [dir=rtl]{letter-spacing:normal}p{margin:.8em 0 1.2em}a{color:var(--accent);text-underline-offset:3px}a.note-link{text-decoration:none;border-bottom:1px solid color-mix(in srgb,var(--accent) 40%,transparent)}a.tag{text-decoration:none;font-size:.88em;padding:.05em .4em;border-radius:5px;background:color-mix(in srgb,var(--accent) 12%,transparent)}a.note-link.missing{color:var(--muted);border-bottom-style:dashed}
        code{font-family:ui-monospace,Menlo,monospace;font-size:.84em;background:var(--code);padding:.16em .35em;border-radius:4px;unicode-bidi:isolate;display:inline-block}
        pre{background:var(--code);padding:18px 22px;overflow:auto;border-radius:0 0 8px 8px;margin-top:0;text-align:left;white-space:pre}pre code{background:none;padding:0;display:block;line-height:1.65}
        .code-label{font:11px ui-monospace,monospace;color:var(--muted);background:var(--code);border-bottom:1px solid var(--line);padding:9px 22px;border-radius:8px 8px 0 0;margin-top:24px}
        blockquote{border-inline-start:3px solid var(--accent);background:var(--code);margin:24px 0;padding:2px 24px;color:var(--fg);border-radius:0 6px 6px 0}li{padding-inline-start:5px}li p{display:inline}li.task{list-style:none;margin-inline-start:-22px}li.task.done>p,li.task.done{color:var(--muted)}a.task-box{display:inline-block;width:15px;height:15px;border:1.5px solid var(--muted);border-radius:4px;margin-inline-end:9px;vertical-align:-2px;text-decoration:none}a.task-box:hover{border-color:var(--accent)}a.task-box.checked{background:var(--accent);border-color:var(--accent);background-image:linear-gradient(45deg,transparent 45%,var(--bg) 45%,var(--bg) 55%,transparent 55%)}@media print{a.task-box{border-color:#666}}ul,ol{padding-inline-start:26px}
        table{width:100%;border-collapse:collapse;font-size:.9em}th,td{padding:11px 15px;border:1px solid var(--line);text-align:start}th{background:var(--code);font-weight:600}.table-scroll{overflow:auto;margin:24px 0}
        hr{border:0;border-top:1px solid var(--line);margin:32px 0}img{max-width:100%;border-radius:8px}.asset-note{color:var(--muted);font-style:italic}
        @media(max-width:500px){body{padding:28px 24px}}@media print{body{padding:0;background:white;color:black}pre,blockquote,tr{break-inside:avoid}}
        </style></head><body><article>\(body)</article></body></html>
        """
        func plain(_ node: any Markup) -> String {
            if let text = node as? Markdown.Text { return text.string }
            if let code = node as? InlineCode { return code.code }
            if let code = node as? CodeBlock { return code.code }
            let content = node.children.map(plain).joined()
            return node is BlockMarkup ? content + "\n" : content
        }
        return RenderedDocument(html: html, bodyHTML: body, plainText: plain(document), headings: headings)
    }
}
