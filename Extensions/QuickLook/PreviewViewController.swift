import Cocoa
import Quartz
import WebKit
import MarkVaultCore

/// Quick Look preview for Markdown files in Finder: renders the note with MarkVault's renderer,
/// right-to-left and mixed text included. Scripts are off and nothing loads from the network.
final class PreviewViewController: NSViewController, QLPreviewingController {
    private var webView: WKWebView?

    override func loadView() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        webView = web
        view = web
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let data = try Data(contentsOf: url)
        let bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        guard let text = String(data: bom ? Data(data.dropFirst(3)) : data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        var options = RenderOptions()
        options.fontSize = 15
        let rendered = MarkdownRenderer.render(text, direction: FrontMatter(text).direction, options: options)
        webView?.loadHTMLString(rendered.html, baseURL: nil)
    }
}
