import os
import SwiftUI
import AppKit
import MarkVaultCore

extension MarkdownEditor {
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
                                             forCharacterRange: NSRange(location: NSMaxRange(active),
                                                     length: ns.length - NSMaxRange(active)))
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
            for key: NSAttributedString.Key in [.backgroundColor, .strikethroughStyle, .underlineStyle] {
                storage.removeAttribute(key, range: range)
            }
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
                    switch marker.direction {
                    case .rtl: style.baseWritingDirection = .rightToLeft
                    case .ltr: style.baseWritingDirection = .leftToRight
                    case .auto: style.baseWritingDirection = .natural
                    }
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
