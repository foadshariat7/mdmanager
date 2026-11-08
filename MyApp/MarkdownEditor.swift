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

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let session: DocumentSession
        weak var textView: VaultTextView?
        var lastRequest: LineRequest?
        var typewriter = false
        var wasTypewriter = false
        var live = false
        var fontSize = 17.0
        var dimming: LibraryStore.FocusDimming = .off

        /// Dims text outside the current paragraph or sentence using temporary layout attributes,
        /// which never touch the note's text or its stored styling.
        func applyDimming() {
            guard let textView, let layout = textView.layoutManager else { return }
            let ns = textView.string as NSString
            let full = NSRange(location: 0, length: ns.length)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            guard dimming != .off, ns.length > 0, ns.length < 2_000_000 else { return }
            let caret = min(textView.selectedRange().location, ns.length)
            var active = ns.paragraphRange(for: NSRange(location: caret, length: 0))
            if dimming == .sentence {
                ns.enumerateSubstrings(in: active, options: .bySentences) { _, range, _, stop in
                    if caret >= range.location && caret <= NSMaxRange(range) { active = range; stop.pointee = true }
                }
            }
            let dim = NSColor.labelColor.withAlphaComponent(0.25)
            if active.location > 0 {
                layout.addTemporaryAttribute(.foregroundColor, value: dim, forCharacterRange: NSRange(location: 0, length: active.location))
            }
            if NSMaxRange(active) < ns.length {
                layout.addTemporaryAttribute(.foregroundColor, value: dim,
                                             forCharacterRange: NSRange(location: NSMaxRange(active), length: ns.length - NSMaxRange(active)))
            }
        }
        private var styledCaretLine: NSRange?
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
        /// Notes at least this long are restyled incrementally while typing, so keystrokes stay within a frame.
        static let incrementalThreshold = 60_000
        /// Range of text replaced by the latest edit (in post-edit coordinates), for incremental restyling.
        private var pendingEdit: NSRange?
        private var fullRestyle: DispatchWorkItem?
        init(session: DocumentSession) { self.session = session }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            let edit = NSRange(location: affectedCharRange.location, length: ((replacementString ?? "") as NSString).length)
            pendingEdit = pendingEdit.map { NSUnionRange($0, edit) } ?? edit
            return true
        }

        /// Runs a full restyle once typing pauses (large notes only).
        private func scheduleFullRestyle() {
            fullRestyle?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.highlight() }
            fullRestyle = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }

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
            let edit = pendingEdit
            pendingEdit = nil
            if (textView.string as NSString).length >= Self.incrementalThreshold {
                // Large note: style only the edited lines now (Live mode waits), and everything once typing pauses.
                if !live, let edit { highlight(in: edit) }
                scheduleFullRestyle()
            } else {
                highlight()
            }
            textView.enclosingScrollView?.verticalRulerView?.needsDisplay = true
            // Inside an unfinished "[[…", (re)open note suggestions on every keystroke so the list narrows
            // as you type. AppKit closes the list on each typed character, so it is reopened here.
            if textView.shouldSuggestLinks {
                DispatchQueue.main.async { if textView.shouldSuggestLinks { textView.complete(nil) } }
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            if dimming != .off { applyDimming() }
            // Live mode reveals markers on the caret's line, so restyle when the caret changes lines.
            if live, let textView, !highlighting {
                let ns = textView.string as NSString
                let line = ns.lineRange(for: NSRange(location: min(textView.selectedRange().location, ns.length), length: 0))
                if line != styledCaretLine {
                    if ns.length >= Self.incrementalThreshold { scheduleFullRestyle() } else { highlight() }
                }
            }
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
            if live, storage.length < LiveStyler.maxLength {
                let caret = textView.selectedRange().location
                LiveStyler.style(storage, caret: caret, fontSize: fontSize)
                storage.beginEditing()
                applyParagraphDirections(storage)
                storage.endEditing()
                styledCaretLine = (textView.string as NSString).lineRange(for: NSRange(location: min(caret, storage.length), length: 0))
                return
            }
            storage.beginEditing()
            styleSource(storage, range: full, colorize: storage.length < 500_000)
            applyParagraphDirections(storage)
            storage.endEditing()
        }

        /// Restyles only the lines touched by an edit (source mode in large notes); a full pass follows later.
        func highlight(in edit: NSRange) {
            guard let textView, let storage = textView.textStorage else { return }
            let ns = storage.string as NSString
            let start = min(edit.location, ns.length)
            let lines = ns.lineRange(for: NSRange(location: start, length: min(edit.length, ns.length - start)))
            highlighting = true
            defer { highlighting = false }
            storage.beginEditing()
            styleSource(storage, range: lines, colorize: storage.length < 500_000)
            storage.endEditing()
        }

        private static let sourcePatterns: [(NSRegularExpression, NSColor)] = [
            ("(?m)^#{1,6} .*$", NSColor.systemGreen),
            ("!?\\[\\[[^\\[\\]\\n]+\\]\\]", .systemTeal),
            ("(?<![\\p{L}\\p{N}_/&#\\]\\)])#[\\p{L}_][\\p{L}\\p{N}_\\-/\\u200C]*", .systemOrange),
            ("(?s)`{3}.*?`{3}|`[^`\n]+`", .systemBrown),
            ("\\*\\*[^*]+\\*\\*", .systemPurple),
            ("\\[[^\\]]+\\]\\([^)]+\\)", .systemBlue),
            ("(?m)^>.*$", .secondaryLabelColor)
        ].compactMap { pattern, color in
            do { return (try NSRegularExpression(pattern: pattern), color) } catch {
                Log.editor.error("Invalid highlight pattern \(pattern, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }

        /// Source-mode styling: monospaced text plus syntax colours (skipped for very large files).
        private func styleSource(_ storage: NSTextStorage, range: NSRange, colorize: Bool) {
            storage.addAttribute(.font, value: EditorFonts.mono(size: fontSize - 2), range: range)
            for key: NSAttributedString.Key in [.backgroundColor, .strikethroughStyle, .underlineStyle] { storage.removeAttribute(key, range: range) }
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            guard colorize else { return }
            for (expression, color) in Self.sourcePatterns {
                for match in expression.matches(in: storage.string, range: range) {
                    storage.addAttribute(.foregroundColor, value: color, range: match.range)
                }
            }
        }

        /// Paragraphs ending in `{dir=rtl|ltr|auto}` get that writing direction; others use the note's.
        func applyParagraphDirections(_ storage: NSTextStorage) {
            guard let textView else { return }
            let ns = storage.string as NSString
            guard ns.range(of: "{dir=").location != NSNotFound || ns.range(of: "{.rtl}").location != NSNotFound
                    || ns.range(of: "{.ltr}").location != NSNotFound || appliedOverrides else { return }
            let base = NSMutableParagraphStyle()
            base.baseWritingDirection = textView.baseWritingDirection
            base.alignment = .natural
            storage.addAttribute(.paragraphStyle, value: base, range: NSRange(location: 0, length: ns.length))
            appliedOverrides = false
            var location = 0
            var paragraphStart = 0
            while location < ns.length {
                let line = ns.lineRange(for: NSRange(location: location, length: 0))
                let content = ns.substring(with: line).trimmingCharacters(in: .newlines)
                if content.trimmingCharacters(in: .whitespaces).isEmpty {
                    paragraphStart = NSMaxRange(line)
                } else if let marker = Bidi.blockMarker(in: content) {
                    let style = NSMutableParagraphStyle()
                    style.baseWritingDirection = marker.direction == .rtl ? .rightToLeft : marker.direction == .ltr ? .leftToRight : .natural
                    style.alignment = .natural
                    storage.addAttribute(.paragraphStyle, value: style,
                                         range: NSRange(location: paragraphStart, length: NSMaxRange(line) - paragraphStart))
                    appliedOverrides = true
                }
                location = NSMaxRange(line)
            }
        }
        private var appliedOverrides = false
    }
}

/// Editor fonts with the bundled Arabic-script and Hebrew fonts in the fallback cascade.
@MainActor
enum EditorFonts {
    /// Registers the bundled fonts for this process (once).
    static let registered: Bool = {
        for name in ["Vazirmatn", "NotoNaskhArabic", "NotoSansHebrew"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return true
    }()

    static var arabicFamily = "Vazirmatn"

    private static func cascaded(_ font: NSFont) -> NSFont {
        _ = registered
        let cascade = [arabicFamily, "Noto Sans Hebrew"].map { NSFontDescriptor(fontAttributes: [.family: $0]) }
        let descriptor = font.fontDescriptor.addingAttributes([.cascadeList: cascade])
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    static func mono(size: CGFloat) -> NSFont { cascaded(.monospacedSystemFont(ofSize: size, weight: .regular)) }
    static func body(size: CGFloat) -> NSFont { cascaded(.systemFont(ofSize: size)) }
}

@MainActor
final class VaultTextView: NSTextView {
    /// Applies a computed edit as one undoable change.
    func apply(_ edit: TextEdit) {
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        applyingCommand = true
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        applyingCommand = false
        setSelectedRange(edit.selection)
        scrollRangeToVisible(edit.selection)
    }

    private var applyingCommand = false

    func wrap(_ prefix: String, _ suffix: String) {
        apply(EditorCommands.toggleWrap(string, selection: selectedRange(), prefix: prefix, suffix: suffix))
    }

    func perform(_ command: EditorCommand) {
        let selection = selectedRange()
        switch command {
        case .bold: wrap("**", "**")
        case .italic: wrap("*", "*")
        case .strikethrough: wrap("~~", "~~")
        case .inlineCode: wrap("`", "`")
        case .highlight: wrap("==", "==")
        case .link:
            let selected = (string as NSString).substring(with: selection)
            if let url = URL(string: selected), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                apply(EditorCommands.insertSnippet(string, selection: selection, snippet: "[{|}](\(selected))"))
            } else { wrap("[", "](https://)") }
        case .linkToNote:
            apply(EditorCommands.insertSnippet(string, selection: selection, snippet: "[[{|}]]"))
            DispatchQueue.main.async { [weak self] in self?.complete(nil) }
        case .prefix(let prefix): apply(EditorCommands.toggleLinePrefix(string, selection: selection, prefix: prefix))
        case .snippet(let snippet): apply(EditorCommands.insertSnippet(string, selection: selection, snippet: snippet.text))
        case .table(let change):
            if let edit = TableEditor.apply(change, to: string, at: selection.location) { apply(edit) } else { NSSound.beep() }
        case .paragraphDirection(let direction):
            apply(Bidi.settingBlockDirection(direction, in: string, at: selection.location))
        case .indent:
            if let edit = EditorCommands.shiftListItems(string, selection: selection, outdent: false) { apply(edit) }
        case .outdent:
            if let edit = EditorCommands.shiftListItems(string, selection: selection, outdent: true) { apply(edit) }
        }
    }

    // MARK: Typing helpers

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // Smart pairs only for plain typing (not input-method composition, pastes, or our own edits).
        if !applyingCommand, !hasMarkedText(), let typed = string as? String, (typed as NSString).length == 1,
           replacementRange.location == NSNotFound,
           let edit = EditorCommands.smartType(self.string, selection: selectedRange(), character: typed) {
            apply(edit)
            return
        }
        super.insertText(string, replacementRange: replacementRange)
        if !applyingCommand, (string as? String) == "/" { showSlashMenuIfAtLineStart() }
    }

    override func deleteBackward(_ sender: Any?) {
        if let edit = EditorCommands.smartDelete(string, selection: selectedRange()) { apply(edit); return }
        super.deleteBackward(sender)
    }

    override func insertTab(_ sender: Any?) {
        if let edit = EditorCommands.shiftListItems(string, selection: selectedRange(), outdent: false) { apply(edit); return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if let edit = EditorCommands.shiftListItems(string, selection: selectedRange(), outdent: true) { apply(edit); return }
        super.insertBacktab(sender)
    }

    private static let continuation = try? NSRegularExpression(pattern: "^(\\s*)(?:([-*+])( \\[[ xX]\\])?|(\\d{1,9})([.)])|(>))(\\s+)(.*)$")

    /// Continues lists, tasks, numbered items, and quotes; Return on an empty item ends the list.
    override func insertNewline(_ sender: Any?) {
        let range = selectedRange()
        let ns = string as NSString
        let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
        let line = ns.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))
        guard let match = Self.continuation?.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else {
            let indent = String(line.prefix { $0 == " " || $0 == "\t" })
            insertText("\n" + indent, replacementRange: range)
            return
        }
        let part = { (index: Int) -> String in
            let r = match.range(at: index)
            return r.location == NSNotFound ? "" : (line as NSString).substring(with: r)
        }
        if part(8).trimmingCharacters(in: .whitespaces).isEmpty {
            // Empty item: remove the marker instead of continuing.
            insertText("", replacementRange: NSRange(location: lineRange.location, length: range.location - lineRange.location))
            return
        }
        let marker: String
        if !part(2).isEmpty { marker = part(2) + (part(3).isEmpty ? "" : " [ ]") }
        else if let number = Int(part(4)) { marker = "\(number + 1)" + part(5) }
        else { marker = ">" }
        insertText("\n" + part(1) + marker + " ", replacementRange: range)
    }

    // MARK: Slash commands

    private func showSlashMenuIfAtLineStart() {
        let caret = selectedRange().location
        let ns = string as NSString
        let lineStart = ns.lineRange(for: NSRange(location: caret, length: 0)).location
        guard ns.substring(with: NSRange(location: lineStart, length: caret - lineStart)).trimmingCharacters(in: .whitespaces) == "/"
        else { return }
        let menu = NSMenu(title: String(localized: "Insert"))
        for command in SlashCommand.allCases {
            let item = NSMenuItem(title: command.title, action: #selector(runSlashCommand(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: command.icon, accessibilityDescription: nil)
            item.representedObject = command.rawValue
            item.target = self
            menu.addItem(item)
        }
        let caretRect = firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
        guard let window else { return }
        let point = convert(window.convertPoint(fromScreen: NSPoint(x: caretRect.minX, y: caretRect.minY)), from: nil)
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func runSlashCommand(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let command = SlashCommand(rawValue: raw) else { return }
        // Replace the "/" just typed.
        let caret = selectedRange().location
        guard caret > 0, (string as NSString).substring(with: NSRange(location: caret - 1, length: 1)) == "/" else { return }
        setSelectedRange(NSRange(location: caret - 1, length: 1))
        perform(command.editorCommand)
    }

    // MARK: Paste and drop

    /// Saves pasted or dropped image data beside the note; returns the relative Markdown path. Set by the editor.
    var saveAsset: ((Data, String, String) async throws -> String)?
    var reportError: ((Error) -> Void)?
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "svg"]

    /// A plain-text view only accepts text by default, which disables Paste and drops for images.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .fileURL, .html]
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        // A URL pasted over selected text becomes a link.
        if selectedRange().length > 0, let value = pasteboard.string(forType: .string),
           let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
           ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            let selection = (string as NSString).substring(with: selectedRange())
            insertText("[\(selection)](\(url.absoluteString))", replacementRange: selectedRange())
            return
        }
        // Image files copied in Finder, or image data (screenshots, browsers) → saved into assets/.
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !files.isEmpty, files.allSatisfy({ Self.imageExtensions.contains($0.pathExtension.lowercased()) }) {
            insertImages(files.compactMap { url in (try? Data(contentsOf: url)).map { ($0, url.deletingPathExtension().lastPathComponent, url.pathExtension) } },
                         at: selectedRange())
            return
        }
        if pasteboard.string(forType: .string) == nil, let image = Self.pngData(from: pasteboard) {
            insertImages([(image, "pasted-image", "png")], at: selectedRange())
            return
        }
        // Rich text from the web, Mail, or documents → Markdown.
        if let html = pasteboard.string(forType: .html), !html.isEmpty {
            let markdown = HTMLToMarkdown.convert(html)
            if !markdown.isEmpty { insertText(markdown, replacementRange: selectedRange()); return }
        }
        super.paste(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !files.isEmpty, files.allSatisfy({ Self.imageExtensions.contains($0.pathExtension.lowercased()) }) {
            let point = convert(sender.draggingLocation, from: nil)
            let index = characterIndexForInsertion(at: point)
            insertImages(files.compactMap { url in (try? Data(contentsOf: url)).map { ($0, url.deletingPathExtension().lastPathComponent, url.pathExtension) } },
                         at: NSRange(location: index, length: 0))
            return true
        }
        return super.performDragOperation(sender)
    }

    private func insertImages(_ images: [(data: Data, name: String, ext: String)], at range: NSRange) {
        guard let saveAsset else { NSSound.beep(); return }
        Task { @MainActor in
            var links: [String] = []
            for image in images {
                do {
                    let ext = image.ext.lowercased() == "tif" || image.ext.lowercased() == "tiff" ? "png" : image.ext
                    let data = ext == "png" && image.ext.lowercased() != "png" ? (Self.pngData(fromImageData: image.data) ?? image.data) : image.data
                    let path = try await saveAsset(data, image.name, ext)
                    links.append("![\(image.name)](\(path))")
                } catch { reportError?(error) }
            }
            guard !links.isEmpty else { return }
            let location = min(range.location, (string as NSString).length)
            apply(EditorCommands.insertSnippet(string, selection: NSRange(location: location, length: min(range.length, (string as NSString).length - location)),
                                               snippet: links.joined(separator: "\n") + "{|}"))
        }
    }

    private static func pngData(from pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png) { return png }
        if let tiff = pasteboard.data(forType: .tiff) { return pngData(fromImageData: tiff) }
        return nil
    }

    private static func pngData(fromImageData data: Data) -> Data? {
        NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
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

/// Editor actions shared by menus, the formatting toolbar, and slash commands.
enum EditorCommand {
    case bold, italic, strikethrough, inlineCode, highlight, link, linkToNote
    case prefix(EditorCommands.LinePrefix)
    case snippet(Snippet)
    case table(TableEditor.Change)
    case indent, outdent
    case paragraphDirection(TextDirection?)

    enum Snippet {
        case codeBlock, table, callout, math, diagram, image, divider, date, time, footnote
        var text: String {
            switch self {
            case .codeBlock: "```{|}\n\n```\n"
            case .table: "| {|Column|} | Column |\n| --- | --- |\n|  |  |\n"
            case .callout: "> [!NOTE] {|Title|}\n> \n"
            case .math: "$$\n{|}\n$$\n"
            case .diagram: "```mermaid\ngraph TD\n  A[{|Start|}] --> B[Next]\n```\n"
            case .image: "![{|Description|}](image.png)"
            case .divider: "\n---\n{|}"
            case .date: DailyNote.name(for: .now) + "{|}"
            case .time: Date.now.formatted(date: .omitted, time: .shortened) + "{|}"
            case .footnote: "[^1]{|}\n\n[^1]: "
            }
        }
    }
}

/// Items in the "/" menu, typed at the start of a line.
enum SlashCommand: String, CaseIterable {
    case heading1, heading2, heading3, bullet, numbered, task, quote, codeBlock, table, callout, math, diagram,
         image, divider, linkToNote, footnote, date, time
    var title: String {
        switch self {
        case .heading1: String(localized: "Heading 1")
        case .heading2: String(localized: "Heading 2")
        case .heading3: String(localized: "Heading 3")
        case .bullet: String(localized: "Bulleted List")
        case .numbered: String(localized: "Numbered List")
        case .task: String(localized: "Task")
        case .quote: String(localized: "Quote")
        case .codeBlock: String(localized: "Code Block")
        case .table: String(localized: "Table")
        case .callout: String(localized: "Callout")
        case .math: String(localized: "Math Block")
        case .diagram: String(localized: "Diagram")
        case .image: String(localized: "Image")
        case .divider: String(localized: "Divider")
        case .linkToNote: String(localized: "Link to Note")
        case .footnote: String(localized: "Footnote")
        case .date: String(localized: "Today’s Date")
        case .time: String(localized: "Current Time")
        }
    }
    var icon: String {
        switch self {
        case .heading1: "textformat.size.larger"
        case .heading2, .heading3: "textformat.size"
        case .bullet: "list.bullet"
        case .numbered: "list.number"
        case .task: "checkmark.square"
        case .quote: "text.quote"
        case .codeBlock: "chevron.left.forwardslash.chevron.right"
        case .table: "tablecells"
        case .callout: "exclamationmark.bubble"
        case .math: "function"
        case .diagram: "point.3.connected.trianglepath.dotted"
        case .image: "photo"
        case .divider: "minus"
        case .linkToNote: "link"
        case .footnote: "textformat.superscript"
        case .date: "calendar"
        case .time: "clock"
        }
    }
    var editorCommand: EditorCommand {
        switch self {
        case .heading1: .prefix(.heading1)
        case .heading2: .prefix(.heading2)
        case .heading3: .prefix(.heading3)
        case .bullet: .prefix(.bullet)
        case .numbered: .prefix(.numbered)
        case .task: .prefix(.task)
        case .quote: .prefix(.quote)
        case .codeBlock: .snippet(.codeBlock)
        case .table: .snippet(.table)
        case .callout: .snippet(.callout)
        case .math: .snippet(.math)
        case .diagram: .snippet(.diagram)
        case .image: .snippet(.image)
        case .divider: .snippet(.divider)
        case .linkToNote: .linkToNote
        case .footnote: .snippet(.footnote)
        case .date: .snippet(.date)
        case .time: .snippet(.time)
        }
    }
}
