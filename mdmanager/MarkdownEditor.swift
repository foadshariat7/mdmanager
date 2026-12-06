import os
import SwiftUI
import AppKit
import MarkVaultCore

@MainActor
struct MarkdownEditor: NSViewRepresentable {
    let session: DocumentSession
    var fontSize: Double
    var showLineNumbers: Bool
    var softWrap: Bool
    /// Titles offered after typing `[[`.
    var noteTitles: [String] = []
    /// Focus mode: narrow measure and the caret line kept in the middle of the view.
    var typewriter = false
    /// Live mode: Markdown styled in place, markers hidden away from the caret.
    var live = false
    /// Focus mode: dim everything except the current paragraph or sentence.
    var dimming: LibraryStore.FocusDimming = .off

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let text = session.nativeEditor ?? VaultTextView()
        session.nativeEditor = text
        text.isRichText = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = true
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 28, height: 28)
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        text.delegate = context.coordinator
        text.string = session.text
        text.setAccessibilityLabel("Markdown editor")
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let ruler = LineNumberRuler(textView: text)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = showLineNumbers
        context.coordinator.textView = text
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.viewportChanged),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        configure(text, scroll: scroll, coordinator: context.coordinator)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? VaultTextView else { return }
        text.noteTitles = noteTitles
        context.coordinator.fontSize = fontSize
        if context.coordinator.dimming != dimming {
            context.coordinator.dimming = dimming
            context.coordinator.applyDimming()
        }
        if context.coordinator.live != live {
            context.coordinator.live = live
            context.coordinator.highlight()
        }
        if text.saveAsset == nil {
            let session = session
            text.saveAsset = { data, name, ext in
                try await FileService().saveAsset(data, name: session.title + " " + name, fileExtension: ext,
                                                  beside: session.id, root: session.root)
            }
            text.reportError = { session.errorMessage = $0.localizedDescription }
        }
        if text.isEditable == session.isReadOnly { text.isEditable = !session.isReadOnly }
        context.coordinator.typewriter = typewriter
        if text.string != session.text {
            let selection = text.selectedRange()
            text.string = session.text
            text.setSelectedRange(NSRange(location: min(selection.location, (text.string as NSString).length), length: 0))
            context.coordinator.lineStarts = nil
            context.coordinator.highlight()
            configure(text, scroll: scroll, coordinator: context.coordinator, forceDirection: true)
        } else {
            configure(text, scroll: scroll, coordinator: context.coordinator)
        }
        if let scroll = session.previewScroll, context.coordinator.lastPreviewScroll != scroll {
            context.coordinator.lastPreviewScroll = scroll
            context.coordinator.scroll(toLine: scroll.line)
        }
        if let request = session.lineRequest, context.coordinator.lastRequest != request {
            context.coordinator.lastRequest = request
            let line = request.line
            let lines = text.string.components(separatedBy: "\n")
            let prefix = lines.prefix(max(0, line - 1)).joined(separator: "\n")
            let location = min((prefix as NSString).length + (line > 1 ? 1 : 0), (text.string as NSString).length)
            text.scrollRangeToVisible(NSRange(location: location, length: 0))
            text.setSelectedRange(NSRange(location: location, length: 0))
        }
    }

    private func configure(_ text: VaultTextView, scroll: NSScrollView, coordinator: Coordinator, forceDirection: Bool = false) {
        let font = live ? EditorFonts.body(size: fontSize) : EditorFonts.mono(size: fontSize - 2)
        if text.typingAttributes[.font] as? NSFont != font {
            text.typingAttributes[.font] = font
            coordinator.highlight()
        }
        text.textColor = .labelColor
        text.backgroundColor = .textBackgroundColor
        text.insertionPointColor = .controlAccentColor
        let direction: NSWritingDirection = session.direction == .rtl ? .rightToLeft : session.direction == .ltr ? .leftToRight : .natural
        // .natural resolves each paragraph from its first strong character, which is what Automatic means.
        if forceDirection || coordinator.appliedDirection != direction {
            coordinator.appliedDirection = direction
            text.baseWritingDirection = direction
            text.alignment = .natural
            coordinator.highlight()  // re-applies per-paragraph {dir=…} overrides
        }
        scroll.rulersVisible = showLineNumbers && !typewriter
        // Focus mode keeps a ~72-character measure and room to center the first and last lines.
        let measure = (fontSize - 2) * 0.6 * 72
        let inset = NSSize(width: typewriter ? max(28, (scroll.contentSize.width - measure) / 2) : 28,
                           height: typewriter ? max(28, scroll.contentSize.height / 2 - fontSize) : 28)
        if text.textContainerInset != inset { text.textContainerInset = inset }
        if typewriter != coordinator.wasTypewriter {
            coordinator.wasTypewriter = typewriter
            if typewriter { DispatchQueue.main.async { coordinator.centerCaret() } }
        }
        scroll.hasHorizontalScroller = !softWrap
        text.isHorizontallyResizable = !softWrap
        text.textContainer?.widthTracksTextView = softWrap
        text.textContainer?.containerSize = NSSize(width: softWrap ? scroll.contentSize.width : CGFloat.greatestFiniteMagnitude,
                                                  height: CGFloat.greatestFiniteMagnitude)
    }
}
