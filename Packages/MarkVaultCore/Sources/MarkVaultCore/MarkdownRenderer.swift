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
        let matter = FrontMatter(source)
        let extensions = MarkdownExtensions(matter.body)
        let document = Document(parsing: WikiLinks.rewriteForRendering(extensions.text))
        let renderer = MarkdownHTMLRenderer(source: source, lineOffset: matter.bodyLineOffset, extensions: extensions,
                                            direction: direction, options: options, noteKeys: noteKeys)
        let body = extensions.restore(renderer.render(document)) { footnote in
            renderOnCurrentThread(footnote, direction: direction, options: RenderOptions(), noteKeys: noteKeys).bodyHTML
        }
        let features = PageFeatures(code: renderer.usesCode, math: renderer.usesMath, diagrams: renderer.usesDiagrams)
        let html = shell(body: body, direction: direction.rawValue, palette: palette(for: options.theme), options: options,
                         features: features)
        return RenderedDocument(html: html, bodyHTML: body, plainText: extensions.plain(plain(document)), headings: renderer.headings)
    }

    private static func plain(_ node: any Markup) -> String {
        if let text = node as? Markdown.Text { return text.string }
        if let code = node as? InlineCode { return code.code }
        if let code = node as? CodeBlock { return code.code }
        let content = node.children.map(plain).joined()
        return node is BlockMarkup ? content + "\n" : content
    }
}
