import SwiftUI
import AppKit
import WebKit
import MarkVaultCore

/// Opens a note as full-screen slides in its own window.
@MainActor
enum PresentationController {
    private static var window: NSWindow?

    static func present(session: DocumentSession, theme: PreviewTheme) {
        window?.close()
        let slides = Presentation.slides(from: session.text).map { slide in
            slideHTML(MarkdownRenderer.render(slide, direction: session.direction, options: slideOptions(theme)).html)
        }
        let view = PresentationView(title: session.title, slides: slides, rightToLeft: isRightToLeft(session),
                                    assets: VaultAssetHandler(root: session.root, directory: session.id.deletingLastPathComponent()),
                                    close: { window?.close() })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = session.title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
        self.window = window
    }

    private static func slideOptions(_ theme: PreviewTheme) -> RenderOptions {
        var options = RenderOptions()
        options.theme = theme
        options.fontSize = 30
        options.contentWidth = 1200
        options.scripts = true
        return options
    }

    /// Arrow keys follow reading direction: in a right-to-left note, ← goes forward.
    private static func isRightToLeft(_ session: DocumentSession) -> Bool {
        switch session.direction {
        case .rtl: return true
        case .ltr: return false
        case .auto:
            let body = FrontMatter(session.text).body
            guard let first = body.unicodeScalars.first(where: { $0.properties.isAlphabetic }) else { return false }
            return (0x0590...0x08FF).contains(first.value) || (0xFB1D...0xFEFC).contains(first.value)
        }
    }

    /// Centers slide content and scales headings for a projector.
    private static func slideHTML(_ html: String) -> String {
        html.replacingOccurrences(of: "</style>", with: """
        html,body{height:100%;overflow:hidden}body{display:flex;align-items:center;justify-content:center;padding:7vh 9vw;box-sizing:border-box}
        article{max-width:1200px;width:100%}h1{font-size:2.4em;margin-bottom:.5em}h2{font-size:1.7em;border:0}
        pre{font-size:.75em}table{font-size:.85em}
        </style>
        """)
    }
}

private struct PresentationView: View {
    let title: String
    let slides: [String]
    let rightToLeft: Bool
    let assets: VaultAssetHandler
    let close: () -> Void
    @State private var index = 0
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            SlideWebView(html: slides[index], assets: assets)
                .overlay(Color.clear.contentShape(Rectangle()).onTapGesture { move(1) })
            HStack(spacing: 14) {
                Button { move(rightToLeft ? 1 : -1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel(rightToLeft ? Text("Next slide") : Text("Previous slide"))
                    .disabled(rightToLeft ? index == slides.count - 1 : index == 0)
                Text("\(index + 1) / \(slides.count)").monospacedDigit()
                Button { move(rightToLeft ? -1 : 1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel(rightToLeft ? Text("Previous slide") : Text("Next slide"))
                    .disabled(rightToLeft ? index == 0 : index == slides.count - 1)
                Divider().frame(height: 14)
                Button("Exit", action: close).keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 22)
            .opacity(0.85)
            GeometryReader { proxy in
                Rectangle().fill(VaultStyle.accent)
                    .frame(width: proxy.size.width * CGFloat(index + 1) / CGFloat(max(1, slides.count)), height: 3)
                    .frame(maxWidth: .infinity, alignment: rightToLeft ? .trailing : .leading)
            }.frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(keys: [.rightArrow, .leftArrow, .space, .pageDown, .pageUp, .home, .end, .return]) { press in
            switch press.key {
            case .rightArrow: move(rightToLeft ? -1 : 1)
            case .leftArrow: move(rightToLeft ? 1 : -1)
            case .space, .pageDown, .return: move(1)
            case .pageUp: move(-1)
            case .home: index = 0
            case .end: index = slides.count - 1
            default: return .ignored
            }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), slide \(index + 1) of \(slides.count)")
    }

    private func move(_ step: Int) {
        index = min(max(0, index + step), slides.count - 1)
    }
}

/// A non-interactive web view that never takes keyboard focus away from the presenter.
private final class PassiveWebView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
}

private struct SlideWebView: NSViewRepresentable {
    let html: String
    let assets: VaultAssetHandler

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.setURLSchemeHandler(assets, forURLScheme: "vault-asset")
        configuration.setURLSchemeHandler(AppAssetHandler.shared, forURLScheme: "mv-asset")
        let web = PassiveWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        web.loadHTMLString(html, baseURL: nil)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var html = ""
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
        }
    }
}
