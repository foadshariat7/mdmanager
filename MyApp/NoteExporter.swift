import AppKit
import WebKit
import UniformTypeIdentifiers

/// Turns rendered note HTML into files that work outside the app.
@MainActor
enum NoteExporter {
    /// Inlines `vault-asset://` images as data URIs so the exported HTML file is self-contained.
    static func standaloneHTML(_ html: String, noteDirectory: URL, root: URL) -> String {
        var output = html.replacingOccurrences(of: "img-src vault-asset:", with: "img-src vault-asset: data:")
        let pattern = try! NSRegularExpression(pattern: "src=\"vault-asset://local/([^\"]+)\"")
        let ns = output as NSString
        for match in pattern.matches(in: output, range: NSRange(location: 0, length: ns.length)).reversed() {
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

    /// Lays the HTML out in an offscreen web view and prints it to a paginated PDF.
    static func exportPDF(html: String, to destination: URL, assets: WKURLSchemeHandler?) async throws {
        let job = PDFJob(destination: destination)
        try await job.run(html: html, assets: assets)
    }
}

@MainActor
private final class PDFJob: NSObject, WKNavigationDelegate {
    private let destination: URL
    private var window: NSWindow?
    private var continuation: CheckedContinuation<Void, Error>?
    private var keepAlive: PDFJob?

    init(destination: URL) { self.destination = destination }

    func run(html: String, assets: WKURLSchemeHandler?) async throws {
        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        let width = printInfo.paperSize.width - 72
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        if let assets { configuration.setURLSchemeHandler(assets, forURLScheme: "vault-asset") }
        configuration.setURLSchemeHandler(AppAssetHandler.shared, forURLScheme: "mv-asset")
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: printInfo.paperSize.height), configuration: configuration)
        web.appearance = NSAppearance(named: .aqua)  // printed pages are always light
        web.navigationDelegate = self
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: printInfo.paperSize.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        self.window = window
        keepAlive = self
        defer { keepAlive = nil; window.close(); self.window = nil }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            web.loadHTMLString(html, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        Task { @MainActor in
            // Let highlighting, math, and diagrams finish before laying out pages.
            _ = try? await webView.callAsyncJavaScript("return window.mvRender ? await window.mvRender() : true",
                                                       contentWorld: .page)
            try? await Task.sleep(for: .milliseconds(250))  // let local images decode
            let info = NSPrintInfo.shared.copy() as! NSPrintInfo
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = destination
            info.horizontalPagination = .fit
            info.verticalPagination = .automatic
            info.topMargin = 36; info.bottomMargin = 36; info.leftMargin = 36; info.rightMargin = 36
            info.isHorizontallyCentered = false
            info.isVerticallyCentered = false
            let operation = webView.printOperation(with: info)
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            operation.view?.frame = webView.bounds
            guard let window else { finish(CocoaError(.fileWriteUnknown)); return }
            operation.runModal(for: window, delegate: self,
                               didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) { finish(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) { finish(error) }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
    }

    @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let written = FileManager.default.fileExists(atPath: destination.path)
        finish(success && written ? nil : CocoaError(.fileWriteUnknown))
    }

    private func finish(_ error: Error?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }
}
