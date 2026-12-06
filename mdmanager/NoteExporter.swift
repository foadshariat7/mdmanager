import AppKit
import WebKit
import UniformTypeIdentifiers
import MarkVaultCore

/// Turns rendered note HTML into files that work outside the app: PDF, self-contained HTML, RTF, a long PNG,
/// and printed pages. Every format first renders in an offscreen web view so code, math, and diagrams are drawn.
@MainActor
enum NoteExporter {
    enum ExportError: LocalizedError {
        case renderingFailed, writeFailed, tooTall
        var errorDescription: String? {
            switch self {
            case .renderingFailed: String(localized: "The note could not be laid out for export.")
            case .writeFailed: String(localized: "The exported file could not be written.")
            case .tooTall: String(localized: "This note is too long for a single image. Export it as PDF instead.")
            }
        }
    }

    private static let vaultImage = try? NSRegularExpression(pattern: "src=\"vault-asset://local/([^\"]+)\"")
    private static let stylesheet = try? NSRegularExpression(
        pattern: "<link rel=\"stylesheet\" href=\"mv-asset://local/([^\"]+)\"(?: media=\"([^\"]*)\")?>")
    private static let fontURL = try? NSRegularExpression(
        pattern: "url\\((?:\"|')?(?:mv-asset://local/|fonts/)?([A-Za-z0-9_\\-]+\\.(?:woff2|ttf))(?:\"|')?\\)")

    /// Inlines `vault-asset://` images as data URIs so the exported HTML file is self-contained.
    static func standaloneHTML(_ html: String, noteDirectory: URL, root: URL) -> String {
        var output = html
        guard let vaultImage else { return output }
        let ns = output as NSString
        for match in vaultImage.matches(in: output, range: NSRange(location: 0, length: ns.length)).reversed() {
            let encoded = ns.substring(with: match.range(at: 1))
            let relative = (encoded.removingPercentEncoding ?? encoded)
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
            let file = noteDirectory.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(root.resolvingSymlinksInPath().standardizedFileURL.path + "/"),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 20_000_000,
                  let data = try? Data(contentsOf: file),
                  let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType, mime.hasPrefix("image/")
            else { continue }
            output = (output as NSString).replacingCharacters(in: match.range,
                with: "src=\"data:\(mime);base64,\(data.base64EncodedString())\"")
        }
        return output
    }

    // MARK: Formats

    static func exportPDF(html: String, to destination: URL, assets: WKURLSchemeHandler?) async throws {
        let page = OffscreenPage(width: printableWidth, assets: assets)
        defer { page.close() }
        try await page.load(html)
        let info = printInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = destination
        let operation = page.web.printOperation(with: info)
        operation.view?.frame = page.web.bounds
        try await PrintRunner.run(operation, in: page.window, showPanel: false)
        guard FileManager.default.fileExists(atPath: destination.path) else { throw ExportError.writeFailed }
    }

    /// Opens the system print dialog for the rendered note.
    static func print(html: String, assets: WKURLSchemeHandler?, over window: NSWindow?) async throws {
        let page = OffscreenPage(width: printableWidth, assets: assets)
        defer { page.close() }
        try await page.load(html)
        let operation = page.web.printOperation(with: printInfo())
        operation.view?.frame = page.web.bounds
        try await PrintRunner.run(operation, in: window ?? page.window, showPanel: true)
    }

    /// The fully rendered page (highlighted code, typeset math, drawn diagrams) as one HTML file with no scripts,
    /// no external files, and images embedded.
    /// - Parameter mathAsText: for formats that cannot hold typeset math or SVG (RTF): math becomes its TeX
    ///   source and diagrams their Mermaid source.
    static func bakedHTML(html: String, assets: WKURLSchemeHandler?, noteDirectory: URL, root: URL,
                          mathAsText: Bool = false) async throws -> String {
        let page = OffscreenPage(width: 900, assets: assets)
        defer { page.close() }
        try await page.load(html)
        var script = "document.querySelectorAll('script,.copy-link').forEach(function(e){e.remove()});"
        if mathAsText {
            script += "document.querySelectorAll('.math[data-tex]').forEach(function(e){var c=document.createElement('code');"
                + "c.textContent=e.getAttribute('data-tex');e.replaceWith(c)});"
                + "document.querySelectorAll('.mermaid[data-source]').forEach(function(e){var p=document.createElement('pre');"
                + "p.textContent=e.getAttribute('data-source');e.replaceWith(p)});"
        }
        script += "return '<!doctype html>' + document.documentElement.outerHTML;"
        guard let rendered = try await page.web.callAsyncJavaScript(script, contentWorld: .page) as? String else {
            throw ExportError.renderingFailed
        }
        var output = inlineStylesheets(rendered)
        output = inlineFonts(output)
        output = output.replacingOccurrences(
            of: "<meta http-equiv=\"Content-Security-Policy\" content=\"[^\"]*\">",
            with: "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; font-src data:; img-src data:\">",
            options: .regularExpression)
        return standaloneHTML(output, noteDirectory: noteDirectory, root: root)
    }

    /// Rich text for Word, Pages, and TextEdit. Diagrams are not included (RTF cannot hold them).
    static func rtfData(fromBakedHTML html: String) throws -> Data {
        // KaTeX also emits hidden MathML for screen readers; RTF would show both copies.
        let cleaned = html.replacingOccurrences(of: "<span class=\"katex-mathml\">.*?</math></span>", with: "",
                                                options: .regularExpression)
        guard let imported = NSAttributedString(html: Data(cleaned.utf8), documentAttributes: nil) else {
            throw ExportError.writeFailed
        }
        // The page uses the system UI font, whose private name other apps cannot resolve; use Helvetica Neue
        // (Arabic script and Hebrew still fall back to system fonts that every Mac has).
        let attributed = NSMutableAttributedString(attributedString: imported)
        attributed.enumerateAttribute(.font, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            guard let font = value as? NSFont, font.fontName.hasPrefix(".") else { return }
            attributed.addAttribute(.font, value: NSFontManager.shared.convert(font, toFamily: "Helvetica Neue"), range: range)
        }
        guard let data = attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:]) else {
            throw ExportError.writeFailed
        }
        return data
    }

    /// One tall PNG of the whole note.
    static func exportImage(html: String, to destination: URL, assets: WKURLSchemeHandler?) async throws {
        let page = OffscreenPage(width: 900, assets: assets)
        defer { page.close() }
        try await page.load(html)
        _ = try? await page.web.callAsyncJavaScript("document.querySelectorAll('.copy-link').forEach(function(e){e.remove()})",
                                                    contentWorld: .page)
        let height = (try? await page.web.callAsyncJavaScript("return document.documentElement.scrollHeight",
                                                              contentWorld: .page) as? Double) ?? 0
        guard height > 0 else { throw ExportError.renderingFailed }
        guard height <= 30_000 else { throw ExportError.tooTall }
        page.resize(height: height)
        try await Task.sleep(for: .milliseconds(150))
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: page.web.bounds.width, height: height)
        let image = try await page.web.takeSnapshot(configuration: configuration)
        guard let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw ExportError.writeFailed
        }
        try png.write(to: destination, options: .atomic)
    }

    // MARK: Helpers

    private static var printableWidth: CGFloat { NSPrintInfo.shared.paperSize.width - 72 }

    private static func printInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.topMargin = 36; info.bottomMargin = 36; info.leftMargin = 36; info.rightMargin = 36
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        return info
    }

    private static func bundled(_ name: String) -> Data? {
        let ext = (name as NSString).pathExtension
        return Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: ext)
            .flatMap { try? Data(contentsOf: $0) }
    }

    private static func inlineStylesheets(_ html: String) -> String {
        guard let stylesheet else { return html }
        var output = html
        let ns = html as NSString
        for match in stylesheet.matches(in: html, range: NSRange(location: 0, length: ns.length)).reversed() {
            let name = ns.substring(with: match.range(at: 1))
            let media = match.range(at: 2).location == NSNotFound ? "" : " media=\"\(ns.substring(with: match.range(at: 2)))\""
            let css = bundled(name).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            output = (output as NSString).replacingCharacters(in: match.range, with: "<style\(media)>\(css)</style>")
        }
        return output
    }

    /// Embeds referenced fonts as data URIs: KaTeX fonts (present only with math), RTL fonts only when used.
    private static func inlineFonts(_ html: String) -> String {
        guard let fontURL else { return html }
        let usesArabic = html.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        let usesHebrew = html.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) }
        var output = html
        let ns = html as NSString
        for match in fontURL.matches(in: html, range: NSRange(location: 0, length: ns.length)).reversed() {
            let name = ns.substring(with: match.range(at: 1))
            let needed = name.hasPrefix("KaTeX_") || (name.hasPrefix("NotoSansHebrew") ? usesHebrew : usesArabic)
            let mime = name.hasSuffix(".woff2") ? "font/woff2" : "font/ttf"
            let replacement = needed
                ? bundled(name).map { "url(data:\(mime);base64,\($0.base64EncodedString()))" } ?? "url()"
                : "url()"
            output = (output as NSString).replacingCharacters(in: match.range, with: replacement)
        }
        return output
    }
}

/// A web view in an invisible window that loads a page and waits until the bundled renderers have finished.
@MainActor
final class OffscreenPage: NSObject, WKNavigationDelegate {
    let web: WKWebView
    let window: NSWindow
    private var continuation: CheckedContinuation<Void, Error>?

    init(width: CGFloat, height: CGFloat = 800, assets: WKURLSchemeHandler?) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // Checked task boxes, code shading, and callouts are backgrounds; WebKit drops them when printing otherwise.
        configuration.preferences.shouldPrintBackgrounds = true
        if let assets { configuration.setURLSchemeHandler(assets, forURLScheme: "vault-asset") }
        configuration.setURLSchemeHandler(AppAssetHandler.shared, forURLScheme: "mv-asset")
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
        web.appearance = NSAppearance(named: .aqua)  // exported pages are always light
        window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.contentView = web
        web.navigationDelegate = self
    }

    func load(_ html: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            web.loadHTMLString(html, baseURL: nil)
        }
        // Let highlighting, math, and diagrams finish, then give images a moment to decode.
        _ = try? await web.callAsyncJavaScript("return window.mvRender ? await window.mvRender() : true", contentWorld: .page)
        try await Task.sleep(for: .milliseconds(250))
    }

    func resize(height: CGFloat) {
        window.setContentSize(NSSize(width: web.frame.width, height: height))
        web.frame = NSRect(x: 0, y: 0, width: web.frame.width, height: height)
    }

    func close() {
        web.navigationDelegate = nil
        window.close()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) { finish(nil) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) { finish(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        finish(error)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
    }

    private func finish(_ error: Error?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }
}

/// Runs an NSPrintOperation asynchronously.
@MainActor
private final class PrintRunner: NSObject {
    private var continuation: CheckedContinuation<Void, Error>?
    private var keepAlive: PrintRunner?

    static func run(_ operation: NSPrintOperation, in window: NSWindow, showPanel: Bool) async throws {
        operation.showsPrintPanel = showPanel
        operation.showsProgressPanel = showPanel
        let runner = PrintRunner()
        runner.keepAlive = runner
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            runner.continuation = continuation
            operation.runModal(for: window, delegate: runner,
                               didRun: #selector(PrintRunner.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
    }

    @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        keepAlive = nil
        guard let continuation else { return }
        self.continuation = nil
        // A cancelled print dialog is not an error.
        continuation.resume()
    }
}
