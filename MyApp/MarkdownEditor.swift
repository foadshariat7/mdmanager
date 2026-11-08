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
        let font = NSFont.monospacedSystemFont(ofSize: fontSize - 2, weight: .regular)
        if text.font != font { text.font = font; coordinator.highlight() }
        text.textColor = .labelColor
        text.backgroundColor = .textBackgroundColor
        text.insertionPointColor = .controlAccentColor
        let direction: NSWritingDirection = session.direction == .rtl ? .rightToLeft : session.direction == .ltr ? .leftToRight : .natural
        // .natural resolves each paragraph from its first strong character, which is what Automatic means.
        if forceDirection || coordinator.appliedDirection != direction {
            coordinator.appliedDirection = direction
            text.baseWritingDirection = direction
            text.alignment = .natural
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

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let session: DocumentSession
        weak var textView: VaultTextView?
        var lastRequest: LineRequest?
        var typewriter = false
        var wasTypewriter = false
        var lastPreviewScroll: ScrollRequest?
        /// While following the preview, don't publish the editor position back to it.
        private var followingPreviewUntil = Date.distantPast

        /// Shows a fractional source line at the top of the editor without moving the caret.
        func scroll(toLine line: Double) {
            guard let textView, let layout = textView.layoutManager, let scroll = textView.enclosingScrollView else { return }
            followingPreviewUntil = Date().addingTimeInterval(0.5)
            let clip = scroll.contentView
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            var y: CGFloat
            if line < 0 {
                y = maxY
            } else {
                let ns = textView.string as NSString
                let starts = lineStarts ?? Self.computeLineStarts(ns)
                lineStarts = starts
                let index = min(max(0, Int(line) - 1), starts.count - 1)
                let end = index + 1 < starts.count ? starts[index + 1] : ns.length
                let character = min(ns.length, starts[index] + Int(Double(end - starts[index]) * (line - floor(line))))
                guard layout.numberOfGlyphs > 0 else { return }
                let glyph = layout.glyphIndexForCharacter(at: min(character, max(0, ns.length - 1)))
                y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textView.textContainerOrigin.y
            }
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: min(max(0, y), maxY)))
            scroll.reflectScrolledClipView(clip)
        }
        var appliedDirection: NSWritingDirection?
        /// UTF-16 offsets where each source line starts; rebuilt lazily after edits.
        var lineStarts: [Int]?
        private var highlighting = false
        init(session: DocumentSession) { self.session = session }

        /// Publishes the fractional source line at the top of the viewport so the preview can follow.
        @objc func viewportChanged(_ notification: Notification) {
            guard Date() >= followingPreviewUntil else { return }
            guard let textView, let layout = textView.layoutManager, let container = textView.textContainer,
                  layout.numberOfGlyphs > 0 else { return }
            let visible = textView.visibleRect
            if visible.maxY >= textView.bounds.maxY - 2, visible.minY > 0 {
                if session.editorTopLine != -1 { session.editorTopLine = -1 }
                return
            }
            let point = NSPoint(x: visible.minX, y: max(0, visible.minY - textView.textContainerOrigin.y))
            let character = layout.characterIndexForGlyph(at: layout.glyphIndex(for: point, in: container))
            let starts = lineStarts ?? Self.computeLineStarts(textView.string as NSString)
            lineStarts = starts
            var low = 0, high = starts.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if starts[mid] <= character { low = mid } else { high = mid - 1 }
            }
            let lineEnd = low + 1 < starts.count ? starts[low + 1] : (textView.string as NSString).length
            let fraction = lineEnd > starts[low] ? Double(character - starts[low]) / Double(lineEnd - starts[low]) : 0
            let value = Double(low + 1) + fraction
            if abs(session.editorTopLine - value) > 0.01 { session.editorTopLine = value }
        }

        static func computeLineStarts(_ text: NSString) -> [Int] {
            var starts = [0]
            var index = 0
            while index < text.length {
                let range = text.range(of: "\n", range: NSRange(location: index, length: text.length - index))
                guard range.location != NSNotFound else { break }
                index = range.location + 1
                starts.append(index)
            }
            return starts
        }

        func textDidChange(_ notification: Notification) {
            // While the suggestion list previews a candidate, the text is provisional: don't save it.
            guard !highlighting, let textView, !textView.isPreviewingCompletion else { return }
            lineStarts = nil
            session.edit(textView.string)
            highlight()
            textView.enclosingScrollView?.verticalRulerView?.needsDisplay = true
            // Inside an unfinished "[[…", (re)open note suggestions on every keystroke so the list narrows
            // as you type. AppKit closes the list on each typed character, so it is reopened here.
            if textView.shouldSuggestLinks {
                DispatchQueue.main.async { if textView.shouldSuggestLinks { textView.complete(nil) } }
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard typewriter else { return }
            DispatchQueue.main.async { [weak self] in self?.centerCaret() }
        }

        /// Scrolls so the caret's line sits in the vertical middle of the editor.
        func centerCaret() {
            guard let textView, let layout = textView.layoutManager, let scroll = textView.enclosingScrollView else { return }
            let location = textView.selectedRange().location
            let lineRect: NSRect
            if location >= (textView.string as NSString).length, !layout.extraLineFragmentRect.isEmpty {
                lineRect = layout.extraLineFragmentRect
            } else if layout.numberOfGlyphs > 0 {
                let glyph = layout.glyphIndexForCharacter(at: min(location, max(0, (textView.string as NSString).length - 1)))
                lineRect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            } else { return }
            let clip = scroll.contentView
            let target = lineRect.midY + textView.textContainerOrigin.y - clip.bounds.height / 2
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: min(max(0, target), maxY)))
            scroll.reflectScrolledClipView(clip)
        }
        func highlight() {
            guard let textView, let storage = textView.textStorage else { return }
            highlighting = true
            defer { highlighting = false }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
            // Bound highlighting work for very large files; editing remains native.
            if storage.length < 500_000 {
                let patterns: [(String, NSColor)] = [
                    ("(?m)^#{1,6} .*$", .systemGreen),
                    ("!?\\[\\[[^\\[\\]\\n]+\\]\\]", .systemTeal),
                    ("(?<![\\p{L}\\p{N}_/&#\\]\\)])#[\\p{L}_][\\p{L}\\p{N}_\\-/\\u200C]*", .systemOrange),
                    ("(?s)`{3}.*?`{3}|`[^`\n]+`", .systemBrown),
                    ("\\*\\*[^*]+\\*\\*", .systemPurple),
                    ("\\[[^\\]]+\\]\\([^)]+\\)", .systemBlue),
                    ("(?m)^>.*$", .secondaryLabelColor)
                ]
                for (pattern, color) in patterns {
                    do {
                        let expression = try NSRegularExpression(pattern: pattern)
                        for match in expression.matches(in: textView.string, range: full) {
                            storage.addAttribute(.foregroundColor, value: color, range: match.range)
                        }
                    } catch { session.errorMessage = error.localizedDescription }
                }
            }
            storage.endEditing()
        }
    }
}

@MainActor
final class VaultTextView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        if command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "b": wrap("**", "**"); return true
            case "i": wrap("*", "*"); return true
            case "k": wrap("[", "](https://)"); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func wrap(_ prefix: String, _ suffix: String) {
        let range = selectedRange()
        let selected = (string as NSString).substring(with: range)
        insertText(prefix + selected + suffix, replacementRange: range)
        setSelectedRange(NSRange(location: range.location + (prefix as NSString).length,
                                 length: (selected as NSString).length))
    }

    override func insertNewline(_ sender: Any?) {
        let range = selectedRange()
        let ns = string as NSString
        let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
        let line = ns.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var continuation = indent
        if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") { continuation += "- [ ] " }
        else if trimmed.hasPrefix("- ") { continuation += "- " }
        else if trimmed.hasPrefix("* ") { continuation += "* " }
        if ["-", "*", "- [ ]", "- [x]"].contains(trimmed) {
            insertText("\n", replacementRange: NSRange(location: lineRange.location, length: range.location - lineRange.location))
        } else { insertText("\n" + continuation, replacementRange: range) }
    }

    // MARK: [[ link completion

    var noteTitles: [String] = []

    /// The text typed after an unclosed `[[` on the caret's line, if the caret is inside one.
    private var linkCompletionRange: NSRange? {
        let selection = selectedRange()
        guard selection.length == 0 else { return nil }
        let ns = string as NSString
        let line = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: selection.location - line.location)) as NSString
        let open = before.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let typed = before.substring(from: open.location + 2)
        guard !typed.contains("]"), !typed.contains("["), !typed.contains("|"), !typed.contains("#") else { return nil }
        let start = line.location + open.location + 2
        return NSRange(location: start, length: selection.location - start)
    }

    override var rangeForUserCompletion: NSRange { linkCompletionRange ?? super.rangeForUserCompletion }

    /// True while AppKit shows a candidate in the text before the user accepts it.
    private(set) var isPreviewingCompletion = false

    private var dismissedSuggestionsAt: (location: Int, length: Int)?

    /// The caret is in an unfinished `[[…` and some note matches what was typed.
    var shouldSuggestLinks: Bool {
        guard !isPreviewingCompletion, !noteTitles.isEmpty, let range = linkCompletionRange else { return false }
        if let dismissed = dismissedSuggestionsAt {
            if dismissed == (selectedRange().location, (string as NSString).length) { return false }
            dismissedSuggestionsAt = nil
        }
        return !NoteCompletion.matches((string as NSString).substring(with: range), titles: noteTitles, limit: 1).isEmpty
    }

    override func completions(forPartialWordRange charRange: NSRange,
                              indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        guard let range = linkCompletionRange else {
            return super.completions(forPartialWordRange: charRange, indexOfSelectedItem: index)
        }
        index.pointee = 0
        let matches = NoteCompletion.matches((string as NSString).substring(with: range), titles: noteTitles)
        return matches.isEmpty ? nil : matches
    }

    override func insertCompletion(_ word: String, forPartialWordRange charRange: NSRange, movement: Int, isFinal flag: Bool) {
        let inLink = charRange.location >= 2 &&
            (string as NSString).substring(with: NSRange(location: charRange.location - 2, length: 2)) == "[["
        isPreviewingCompletion = !flag
        super.insertCompletion(word, forPartialWordRange: charRange, movement: movement, isFinal: flag)
        // Esc closes the list; keep it closed until the text changes again.
        if flag, movement == NSTextMovement.cancel.rawValue {
            dismissedSuggestionsAt = (selectedRange().location, (string as NSString).length)
        }
        // Accepting with Return or Tab closes the link; Esc and typing on leave the text as is.
        guard inLink, flag, movement == NSTextMovement.return.rawValue || movement == NSTextMovement.tab.rawValue else { return }
        let caret = selectedRange().location
        let ns = string as NSString
        let following = caret + 2 <= ns.length ? ns.substring(with: NSRange(location: caret, length: 2)) : ""
        if following == "]]" { setSelectedRange(NSRange(location: caret + 2, length: 0)) }
        else { insertText("]]", replacementRange: selectedRange()) }
    }

    override func paste(_ sender: Any?) {
        if selectedRange().length > 0, let value = NSPasteboard.general.string(forType: .string),
           let url = URL(string: value), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            let selection = (string as NSString).substring(with: selectedRange())
            insertText("[\(selection)](\(value))", replacementRange: selectedRange())
        } else { super.paste(sender) }
    }
}

@MainActor
final class LineNumberRuler: NSRulerView {
    weak var textView: NSTextView?
    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 42
    }
    required init(coder: NSCoder) { super.init(coder: coder) }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer,
              layout.numberOfGlyphs > 0 else { return }
        let visible = textView.visibleRect
        let glyphRange = layout.glyphRange(forBoundingRect: visible, in: container)
        let text = textView.string as NSString
        let startCharacter = layout.characterIndexForGlyph(at: min(glyphRange.location, max(0, layout.numberOfGlyphs - 1)))
        var number = text.substring(to: min(startCharacter, text.length)).filter { $0 == "\n" }.count + 1
        layout.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, range, _ in
            let character = layout.characterIndexForGlyph(at: range.location)
            if character == 0 || (character > 0 && text.character(at: character - 1) == 10) {
                let label = "\(number)" as NSString
                label.draw(at: NSPoint(x: 8, y: lineRect.minY + textView.textContainerInset.height - visible.minY),
                           withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                            .foregroundColor: NSColor.tertiaryLabelColor])
                number += 1
            }
        }
    }
}
