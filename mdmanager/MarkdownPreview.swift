import os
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
        // Only bundled scripts can run: the page's policy allows scripts from mv-asset: alone,
        // and rendered note content never contains script.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.setURLSchemeHandler(context.coordinator.assets, forURLScheme: "vault-asset")
        configuration.setURLSchemeHandler(AppAssetHandler.shared, forURLScheme: "mv-asset")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        web.setAccessibilityLabel("Markdown preview")
        let coordinator = context.coordinator
        // Scripts are disabled in the page, so watch scroll gestures natively and ask the page where it is.
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak coordinator, weak web] event in
            MainActor.assumeIsolated {
                if let coordinator, let web, event.window === web.window,
                   web.bounds.contains(web.convert(event.locationInWindow, from: nil)) {
                    coordinator.previewScrolled(web)
                }
            }
            return event
        }
        return web
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil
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
            // While the user scrolls the preview, the editor follows it; don't echo that back.
            if Date() >= coordinator.drivingUntil { coordinator.syncToEditor(web) }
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
        var monitor: Any?
        var drivingUntil = Date.distantPast
        private var scrollQuery: Task<Void, Never>?

        /// Reports the source line at the top of the preview so the editor can follow (Split mode only).
        func previewScrolled(_ web: WKWebView) {
            guard followsEditor, isLoaded else { return }
            drivingUntil = Date().addingTimeInterval(0.5)
            scrollQuery?.cancel()
            scrollQuery = Task { [weak self, weak web] in
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                guard let self, let web,
                      let value = try? await web.evaluateJavaScript(Self.topLineScript),
                      let line = (value as? NSNumber)?.doubleValue, !Task.isCancelled else { return }
                self.drivingUntil = Date().addingTimeInterval(0.5)
                self.session.previewScroll = ScrollRequest(line: line)
            }
        }

        /// Interpolated source line at the top of the viewport; -1 at the end of the document.
        private static let topLineScript = """
        (function(){var se=document.scrollingElement,y=se.scrollTop+28;
        if(se.scrollTop+innerHeight>=se.scrollHeight-2&&se.scrollTop>0)return -1;
        var els=document.querySelectorAll('[data-line]'),prev=null;
        var top=function(e){return e.getBoundingClientRect().top+se.scrollTop};
        for(var i=0;i<els.length;i++){var t=top(els[i]);
        if(t>y){if(!prev)return 1;var pt=top(prev),pl=+prev.dataset.line,nl=+els[i].dataset.line;
        return pl+(nl-pl)*Math.min(1,Math.max(0,(y-pt)/Math.max(1,t-pt)))}prev=els[i]}
        return prev?+prev.dataset.line:1})()
        """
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
            var script = "document.querySelector('article').innerHTML = \(literal); window.mvRender && window.mvRender();"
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
        /// Runs a preview script. Its result is discarded (`void 0` keeps async calls such as `mvRender()` from
        /// returning a Promise, which WebKit cannot bridge). Failures only affect the preview, never saving, so they
        /// are logged instead of being shown as save errors.
        private func run(_ script: String, in web: WKWebView) {
            web.evaluateJavaScript(script + "\n;void 0;") { _, error in
                if let error { Log.preview.error("Preview script failed: \(error.localizedDescription, privacy: .public)") }
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if navigationAction.navigationType == .linkActivated {
                // In-page anchors (footnotes, headings) scroll within the preview.
                if url.scheme == "about", url.fragment != nil { decisionHandler(.allow); return }
                if ["https", "http", "mailto"].contains(url.scheme ?? "") {
                    NSWorkspace.shared.open(url)
                } else if ["vault-note", "vault-tag", "vault-task", "vault-copy"].contains(url.scheme ?? "") {
                    onVaultLink(url)
                }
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
              ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg"].contains(url.pathExtension.lowercased()) else {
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

/// Serves MarkVault's own bundled preview files (highlighter, KaTeX, Mermaid, fonts) to web views.
/// Only flat file names that exist in the app bundle with an allowed extension are served.
final class AppAssetHandler: NSObject, WKURLSchemeHandler {
    @MainActor static let shared = AppAssetHandler()
    private static let types = ["js": "text/javascript", "css": "text/css", "woff2": "font/woff2", "ttf": "font/ttf"]

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else { urlSchemeTask.didFailWithError(URLError(.badURL)); return }
        let name = url.lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard let mime = Self.types[ext], !name.hasPrefix("."), !name.contains("/"),
              let file = Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: ext),
              let data = try? Data(contentsOf: file) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        urlSchemeTask.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
