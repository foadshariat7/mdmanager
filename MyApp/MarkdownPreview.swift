import SwiftUI
import WebKit
import UniformTypeIdentifiers
import MarkVaultCore

@MainActor
struct MarkdownPreview: NSViewRepresentable {
    let session: DocumentSession
    /// Called for `vault-note:` and `vault-tag:` links.
    var onVaultLink: (URL) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(context.coordinator.assets, forURLScheme: "vault-asset")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        web.setAccessibilityLabel("Markdown preview")
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onVaultLink = onVaultLink
        coordinator.followsEditor = session.mode == .split
        if let rendered = session.rendered, coordinator.html != rendered.html {
            let article = "<article>\(rendered.bodyHTML)</article>"
            let shell = rendered.html.replacingOccurrences(of: article, with: "<article></article>")
            if coordinator.isLoaded, coordinator.shell == shell {
                // Same theme and direction: swap the body only, so scroll position survives typing.
                coordinator.replaceBody(rendered.bodyHTML, in: web)
            } else {
                coordinator.isLoaded = false
                web.loadHTMLString(rendered.html, baseURL: nil)
            }
            coordinator.html = rendered.html
            coordinator.shell = shell
        }
        if coordinator.heading != session.selectedHeading {
            coordinator.heading = session.selectedHeading
            coordinator.scroll(web)
        }
        if let request = session.lineRequest, coordinator.lastRequest != request {
            coordinator.lastRequest = request
            coordinator.line = Double(request.line)
            coordinator.syncToEditor(web)
        } else if coordinator.followsEditor, coordinator.line != session.editorTopLine {
            coordinator.line = session.editorTopLine
            coordinator.syncToEditor(web)
        }
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let session: DocumentSession
        let assets: VaultAssetHandler
        var html = ""
        var shell = ""
        var isLoaded = false
        var followsEditor = false
        var line: Double = 1
        var heading: String?
        var lastRequest: LineRequest?
        var onVaultLink: (URL) -> Void = { _ in }
        init(session: DocumentSession) {
            self.session = session
            assets = VaultAssetHandler(root: session.root, directory: session.id.deletingLastPathComponent())
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            isLoaded = true
            if followsEditor { syncToEditor(webView) } else { scroll(webView) }
        }
        func scroll(_ web: WKWebView) {
            guard isLoaded, let heading, heading.hasPrefix("heading-"),
                  Int(heading.dropFirst(8)) != nil else { return }
            run("document.getElementById('\(heading)')?.scrollIntoView()", in: web)
        }
        func replaceBody(_ body: String, in web: WKWebView) {
            // The body comes from the allowlisting renderer; JSON-encoding makes it a safe JS string literal.
            guard let data = try? JSONEncoder().encode(body), let literal = String(data: data, encoding: .utf8) else { return }
            var script = "document.querySelector('article').innerHTML = \(literal);"
            if followsEditor { script += Self.syncScript(line) }
            run(script, in: web)
        }
        func syncToEditor(_ web: WKWebView) {
            guard isLoaded else { return }
            run(Self.syncScript(line), in: web)
        }
        /// Scrolls to the interpolated position between the blocks that surround `line`.
        private static func syncScript(_ line: Double) -> String {
            """
            (function(l){var se=document.scrollingElement;
            if(l<0){se.scrollTop=se.scrollHeight;return}
            var els=document.querySelectorAll('[data-line]'),a=null,b=null;
            for(var i=0;i<els.length;i++){var n=+els[i].dataset.line;if(n<=l)a=els[i];else{b=els[i];break}}
            if(!a||l<=1){se.scrollTop=0;return}
            var top=function(e){return e.getBoundingClientRect().top+se.scrollTop};
            var y=top(a),al=+a.dataset.line;
            if(b){var bl=+b.dataset.line;y+=(top(b)-y)*Math.min(1,(l-al)/(bl-al))}
            else{y+=a.offsetHeight*Math.min(1,l-al)}
            se.scrollTop=Math.max(0,y-28)})(\(line));
            """
        }
        private func run(_ script: String, in web: WKWebView) {
            web.evaluateJavaScript(script) { [weak self] _, error in
                if let error { self?.session.errorMessage = error.localizedDescription }
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if navigationAction.navigationType == .linkActivated {
                if ["https", "http", "mailto"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) }
                else if ["vault-note", "vault-tag", "vault-task"].contains(url.scheme ?? "") { onVaultLink(url) }
                decisionHandler(.cancel)
            } else {
                decisionHandler(url.scheme == "about" ? .allow : .cancel)
            }
        }
    }
}

@MainActor
final class VaultAssetHandler: NSObject, WKURLSchemeHandler {
    private let root: URL
    private let directory: URL
    init(root: URL, directory: URL) { self.root = root; self.directory = directory }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let request = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL)); return
        }
        let path = request.path
        let url = directory.appendingPathComponent(String(path.dropFirst())).resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(root.resolvingSymlinksInPath().standardizedFileURL.path + "/"),
              ["png", "jpg", "jpeg", "gif", "webp", "heic"].contains(url.pathExtension.lowercased()) else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile)); return
        }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard (values.fileSize ?? 0) <= 20_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            let data = try Data(contentsOf: url)
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            urlSchemeTask.didReceive(URLResponse(url: request, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch { urlSchemeTask.didFailWithError(error) }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
