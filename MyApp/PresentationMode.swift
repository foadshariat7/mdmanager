import SwiftUI
import AppKit
import WebKit
import Observation
import MarkVaultCore

/// Shared state between the slide window and the presenter window.
@MainActor @Observable
final class PresentationState {
    let title: String
    let deck: [Presentation.Slide]
    let direction: TextDirection
    let rightToLeft: Bool
    let assets: VaultAssetHandler
    var index = 0
    var theme: PreviewTheme { didSet { renderAll() } }
    let started = Date()
    private(set) var html: [String] = []

    init(title: String, source: String, direction: TextDirection, fallbackTheme: PreviewTheme, assets: VaultAssetHandler) {
        self.title = title
        deck = Presentation.deck(from: source)
        self.direction = direction
        rightToLeft = Bidi.isRightToLeft(FrontMatter(source).body, direction: direction)
        theme = Presentation.theme(in: source) ?? fallbackTheme
        self.assets = assets
        renderAll()
    }

    var count: Int { max(1, deck.count) }
    var notes: String { deck.indices.contains(index) ? deck[index].notes : "" }

    func move(_ step: Int) { index = min(max(0, index + step), count - 1) }

    /// The full-screen slide's web view, for scrolling slides taller than the screen.
    @ObservationIgnored weak var slideWeb: WKWebView?

    /// Scrolls the current slide by `lines` (negative is up).
    func scroll(lines: Int) {
        slideWeb?.evaluateJavaScript("window.scrollBy({top: \(lines * 60), behavior: 'smooth'}); void 0;", completionHandler: nil)
    }

    /// Space, Page Down, Return: scroll a screen if the slide continues below, otherwise go to the next slide.
    /// Page Up does the same upward. A slide that fits the screen just changes slide.
    func page(_ step: Int) {
        guard let web = slideWeb else { move(step); return }
        let script = step > 0
            ? "(function(){var s=document.scrollingElement;if(s.scrollTop+innerHeight>=s.scrollHeight-4)return 1;"
                + "s.scrollBy({top:innerHeight*0.85,behavior:'smooth'});return 0})()"
            : "(function(){var s=document.scrollingElement;if(s.scrollTop<=4)return 1;"
                + "s.scrollBy({top:-innerHeight*0.85,behavior:'smooth'});return 0})()"
        web.evaluateJavaScript(script) { [weak self] result, _ in
            if (result as? Int ?? 1) == 1 { self?.move(step) }
        }
    }

    private func renderAll() {
        var options = RenderOptions()
        options.theme = theme
        options.fontSize = 30
        options.contentWidth = 1200
        options.scripts = true
        html = deck.map { slide in
            Self.slideHTML(MarkdownRenderer.render(slide.content, direction: direction, options: options).html)
        }
        if html.isEmpty { html = [Self.slideHTML(MarkdownRenderer.render("", direction: direction, options: options).html)] }
    }

    /// Centers short slides, lets long ones scroll from the top, and scales headings for a projector.
    /// (`margin: auto` centers without clipping: content taller than the screen starts at the top and scrolls.)
    private static func slideHTML(_ html: String) -> String {
        html.replacingOccurrences(of: "</style>", with: """
        html{height:100%}body{min-height:100%;margin:0;display:flex;padding:7vh 9vw;box-sizing:border-box}
        article{max-width:1200px;width:100%;margin:auto}h1{font-size:2.4em;margin-bottom:.5em}h2{font-size:1.7em;border:0}
        pre{font-size:.75em}table{font-size:.85em}.copy-link{display:none}
        </style>
        """)
    }
}

/// Opens a note as full-screen slides, plus a presenter window with notes, the next slide, and a timer.
/// With a second display, slides go full screen there and the presenter window stays on the main screen.
@MainActor
enum PresentationController {
    private static var slideWindow: NSWindow?
    private static var presenterWindow: NSWindow?

    static func present(session: DocumentSession, theme: PreviewTheme) {
        close()
        let state = PresentationState(title: session.title, source: session.text, direction: session.direction,
                                      fallbackTheme: theme,
                                      assets: VaultAssetHandler(root: session.root, directory: session.id.deletingLastPathComponent()))
        let screens = NSScreen.screens
        let slideScreen = screens.count > 1 ? screens[1] : (NSScreen.main ?? screens.first)

        let slides = makeWindow(title: session.title, size: NSSize(width: 1280, height: 800),
                                content: SlideShowView(state: state, close: close))
        slides.collectionBehavior = [.fullScreenPrimary]
        if let frame = slideScreen?.frame { slides.setFrame(frame.insetBy(dx: frame.width * 0.1, dy: frame.height * 0.1), display: false) }
        slides.makeKeyAndOrderFront(nil)
        slides.toggleFullScreen(nil)
        slideWindow = slides

        // The presenter window only makes sense beside the slides on another screen, or when asked for.
        if screens.count > 1 { showPresenter(state) }
        presenterState = state
    }

    private static var presenterState: PresentationState?

    static func showPresenter() {
        if let presenterState { showPresenter(presenterState) }
    }

    private static func showPresenter(_ state: PresentationState) {
        presenterWindow?.close()
        let window = makeWindow(title: String(localized: "Presenter — \(state.title)"), size: NSSize(width: 900, height: 600),
                                content: PresenterView(state: state, close: close))
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        if let main = NSScreen.screens.first?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: main.midX - 450, y: main.midY - 300))
        }
        window.makeKeyAndOrderFront(nil)
        presenterWindow = window
    }

    static func close() {
        slideWindow?.close()
        presenterWindow?.close()
        slideWindow = nil
        presenterWindow = nil
        presenterState = nil
    }

    private static func makeWindow<Content: View>(title: String, size: NSSize, content: Content) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.center()
        return window
    }
}

/// Keys shared by both windows: arrows follow reading direction (in right-to-left notes ← goes forward).
private struct SlideKeys: ViewModifier {
    let state: PresentationState
    let close: () -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear { focused = true }
            .onKeyPress(keys: [.rightArrow, .leftArrow, .upArrow, .downArrow, .space, .pageDown, .pageUp, .home, .end,
                               .return, .escape]) { press in
                switch press.key {
                case .rightArrow: state.move(state.rightToLeft ? -1 : 1)
                case .leftArrow: state.move(state.rightToLeft ? 1 : -1)
                case .downArrow: state.scroll(lines: 2)
                case .upArrow: state.scroll(lines: -2)
                case .space, .pageDown, .return: state.page(1)
                case .pageUp: state.page(-1)
                case .home: state.index = 0
                case .end: state.index = state.count - 1
                case .escape: close()
                default: return .ignored
                }
                return .handled
            }
    }
}

private struct SlideShowView: View {
    @Bindable var state: PresentationState
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            // A click advances (recognized on the web view itself, so scrolling still reaches the slide).
            SlideWebView(html: state.html[min(state.index, state.html.count - 1)], assets: state.assets,
                         onCreate: { state.slideWeb = $0 }, onClick: { state.move(1) })
            HStack(spacing: 14) {
                Button { state.move(state.rightToLeft ? 1 : -1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel(state.rightToLeft ? Text("Next slide") : Text("Previous slide"))
                Text("\(state.index + 1) / \(state.count)").monospacedDigit()
                Button { state.move(state.rightToLeft ? -1 : 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel(state.rightToLeft ? Text("Previous slide") : Text("Next slide"))
                Divider().frame(height: 14)
                ThemeMenu(state: state)
                Button { PresentationController.showPresenter() } label: { Image(systemName: "person.wave.2") }
                    .help("Presenter view with notes").accessibilityLabel(Text("Presenter view"))
                Button("Exit", action: close)
            }
            .buttonStyle(.plain).font(.system(size: UIScale.shared.scaled(12), weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 22)
            .opacity(0.85)
            GeometryReader { proxy in
                Rectangle().fill(VaultStyle.accent)
                    .frame(width: proxy.size.width * CGFloat(state.index + 1) / CGFloat(state.count), height: 3)
                    .frame(maxWidth: .infinity, alignment: state.rightToLeft ? .trailing : .leading)
            }.frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom)
        }
        .modifier(SlideKeys(state: state, close: close))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(state.title), slide \(state.index + 1) of \(state.count)"))
    }
}

private struct ThemeMenu: View {
    @Bindable var state: PresentationState
    var body: some View {
        Menu {
            Picker("Theme", selection: $state.theme) {
                ForEach(PreviewTheme.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.inline)
        } label: { Image(systemName: "paintpalette") }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Slide theme (or set theme: dark in the note’s front matter)")
            .accessibilityLabel(Text("Slide theme"))
    }
}

/// Speaker notes, the next slide, and elapsed time.
private struct PresenterView: View {
    @Bindable var state: PresentationState
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Slide \(state.index + 1) of \(state.count)").font(.headline).monospacedDigit()
                    Spacer()
                    TimelineView(.periodic(from: state.started, by: 1)) { context in
                        Text(Duration.seconds(context.date.timeIntervalSince(state.started)).formatted(.time(pattern: .minuteSecond)))
                            .font(.system(.title2, design: .rounded).monospacedDigit())
                            .accessibilityLabel(Text("Elapsed time"))
                    }
                }
                Text("NOTES").font(.caption.bold()).foregroundStyle(.secondary)
                ScrollView {
                    Text(state.notes.isEmpty ? String(localized: "No notes for this slide. Add a line starting with “Note:” at the end of the slide.") : state.notes)
                        .font(.system(size: UIScale.shared.scaled(20)))
                        .foregroundStyle(state.notes.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Previous") { state.move(-1) }.disabled(state.index == 0)
                    Button("Next") { state.move(1) }.disabled(state.index >= state.count - 1).buttonStyle(.borderedProminent)
                    Spacer()
                    ThemeMenu(state: state)
                    Button("End Presentation", action: close)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("NEXT").font(.caption.bold()).foregroundStyle(.secondary)
                if state.index + 1 < state.html.count {
                    SlideWebView(html: state.html[state.index + 1], assets: state.assets)
                        .aspectRatio(16 / 10, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                        .allowsHitTesting(false)
                } else {
                    Text("End of presentation").foregroundStyle(.secondary)
                }
                Spacer()
            }.frame(width: 320)
        }
        .padding(20)
        .modifier(SlideKeys(state: state, close: close))
    }
}

/// A non-interactive web view that never takes keyboard focus away from the presenter.
private final class PassiveWebView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
}

private struct SlideWebView: NSViewRepresentable {
    let html: String
    let assets: VaultAssetHandler
    var onCreate: ((WKWebView) -> Void)?
    var onClick: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.setURLSchemeHandler(assets, forURLScheme: "vault-asset")
        configuration.setURLSchemeHandler(AppAssetHandler.shared, forURLScheme: "mv-asset")
        let web = PassiveWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        context.coordinator.onClick = onClick
        if onClick != nil {
            web.addGestureRecognizer(NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.clicked)))
        }
        onCreate?(web)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        web.loadHTMLString(html, baseURL: nil)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var html = ""
        var onClick: (() -> Void)?
        @objc func clicked() { onClick?() }
        /// Every slide starts at its top (WebKit may otherwise restore an earlier scroll position).
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("window.scrollTo(0, 0); void 0;", completionHandler: nil)
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
        }
    }
}
