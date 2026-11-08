import AppKit
import MarkVaultCore

/// Styles Markdown in place for Live mode: headings sized, emphasis applied, links and code styled, and
/// syntax markers hidden except on the line being edited (shown dimmed there).
/// Only display attributes change; the text, and therefore the saved file, are never modified.
/// Paragraph styles are left alone so each paragraph keeps its writing direction.
@MainActor
enum LiveStyler {
    /// Above this size Live mode falls back to plain highlighting to keep typing instant.
    static let maxLength = 300_000

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    private static let heading = regex("^(#{1,6})([ \\t]+)")
    private static let quote = regex("^(\\s*>[ \\t]?)")
    private static let task = regex("^(\\s*[-*+] \\[([ xX])\\] )")
    private static let listMarker = regex("^(\\s*(?:[-*+]|\\d{1,9}[.)]) )")
    private static let inlineCode = regex("(`+)(.+?)\\1")
    private static let bold = regex("(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1")
    private static let italic = regex("(?<![*_\\w])([*_])(?=\\S)(.+?)(?<=\\S)\\1(?![*_\\w])")
    private static let strike = regex("(~~)(?=\\S)(.+?)(?<=\\S)~~")
    private static let highlight = regex("(==)(?=\\S)(.+?)(?<=\\S)==")
    private static let link = regex("(!?\\[)([^\\]\\n]+)(\\]\\([^)\\n]*\\))")
    private static let wiki = regex("(\\[\\[)([^\\]\\n]+)(\\]\\])")
    private static let tag = regex("(?<![\\p{L}\\p{N}_/&#\\]\\)])#[\\p{L}_][\\p{L}\\p{N}_\\-/\\u200C]*")

    static func style(_ storage: NSTextStorage, caret: Int, fontSize: CGFloat) {
        let text = storage.string as NSString
        let full = NSRange(location: 0, length: text.length)
        let body = NSFont.systemFont(ofSize: fontSize)
        let mono = NSFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
        let hidden = NSFont.systemFont(ofSize: 0.01)
        let codeBackground = NSColor.secondaryLabelColor.withAlphaComponent(0.09)
        let caretLine = text.lineRange(for: NSRange(location: min(caret, text.length), length: 0))

        storage.beginEditing()
        storage.addAttribute(.font, value: body, range: full)
        storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
        for key: NSAttributedString.Key in [.backgroundColor, .strikethroughStyle, .underlineStyle, .link] {
            storage.removeAttribute(key, range: full)
        }

        /// Hides a syntax marker, or dims it on the line being edited.
        func marker(_ range: NSRange) {
            guard range.location != NSNotFound, range.length > 0 else { return }
            if NSIntersectionRange(range, caretLine).length > 0 || range.location == NSMaxRange(caretLine) && caretLine.length == 0 {
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: range)
            } else {
                storage.addAttribute(.font, value: hidden, range: range)
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
            }
        }

        func addTrait(_ trait: NSFontTraitMask, to range: NSRange) {
            storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
                guard let font = value as? NSFont, font.pointSize > 1 else { return }
                storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: subrange)
            }
        }

        var fences = FenceTracker()
        var location = 0
        while location < text.length {
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            defer { location = NSMaxRange(lineRange) }
            let lineText = text.substring(with: lineRange).trimmingCharacters(in: .newlines)
            let line = NSRange(location: lineRange.location, length: (lineText as NSString).length)
            func absolute(_ range: NSRange) -> NSRange { NSRange(location: range.location + line.location, length: range.length) }
            let lineFull = NSRange(location: 0, length: line.length)

            if fences.consume(lineText) {
                storage.addAttribute(.font, value: mono, range: lineRange)
                storage.addAttribute(.backgroundColor, value: codeBackground, range: lineRange)
                if lineText.trimmingCharacters(in: .whitespaces).hasPrefix("```") || lineText.trimmingCharacters(in: .whitespaces).hasPrefix("~~~") {
                    storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: line)
                }
                continue
            }

            // Block-level markers.
            if let match = heading?.firstMatch(in: lineText, range: lineFull) {
                let level = match.range(at: 1).length
                let scale: CGFloat = [1.75, 1.45, 1.22, 1.1, 1.0, 0.95][min(level, 6) - 1]
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize * scale, weight: level <= 2 ? .bold : .semibold), range: line)
                marker(absolute(match.range))
            } else if let match = quote?.firstMatch(in: lineText, range: lineFull) {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: line)
                addTrait(.italicFontMask, to: line)
                marker(absolute(match.range))
            } else if let match = task?.firstMatch(in: lineText, range: lineFull) {
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: absolute(match.range))
                if (lineText as NSString).substring(with: match.range(at: 2)).lowercased() == "x" {
                    let rest = NSRange(location: NSMaxRange(match.range), length: line.length - match.range.length)
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: absolute(rest))
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: absolute(rest))
                }
            } else if let match = listMarker?.firstMatch(in: lineText, range: lineFull) {
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: absolute(match.range))
            }

            // Inline code first; its ranges are excluded from other inline styling.
            var codeRanges: [NSRange] = []
            for match in inlineCode?.matches(in: lineText, range: lineFull) ?? [] {
                codeRanges.append(match.range)
                storage.addAttribute(.font, value: mono, range: absolute(match.range(at: 2)))
                storage.addAttribute(.backgroundColor, value: codeBackground, range: absolute(match.range(at: 2)))
                let fence = match.range(at: 1).length
                marker(absolute(NSRange(location: match.range.location, length: fence)))
                marker(absolute(NSRange(location: NSMaxRange(match.range) - fence, length: fence)))
            }
            func outsideCode(_ range: NSRange) -> Bool { !codeRanges.contains { NSIntersectionRange($0, range).length > 0 } }

            func styleDelimited(_ expression: NSRegularExpression?, _ apply: (NSRange) -> Void) {
                for match in expression?.matches(in: lineText, range: lineFull) ?? [] where outsideCode(match.range) {
                    let delimiter = match.range(at: 1).length
                    apply(absolute(match.range(at: 2)))
                    marker(absolute(NSRange(location: match.range.location, length: delimiter)))
                    marker(absolute(NSRange(location: NSMaxRange(match.range) - delimiter, length: delimiter)))
                }
            }
            styleDelimited(bold) { addTrait(.boldFontMask, to: $0) }
            styleDelimited(italic) { addTrait(.italicFontMask, to: $0) }
            styleDelimited(strike) { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: $0) }
            styleDelimited(highlight) { storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), range: $0) }

            for match in wiki?.matches(in: lineText, range: lineFull) ?? [] where outsideCode(match.range) {
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: absolute(match.range(at: 2)))
                marker(absolute(match.range(at: 1)))
                marker(absolute(match.range(at: 3)))
            }
            for match in link?.matches(in: lineText, range: lineFull) ?? [] where outsideCode(match.range) {
                let label = absolute(match.range(at: 2))
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: label)
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: label)
                marker(absolute(match.range(at: 1)))
                marker(absolute(match.range(at: 3)))
            }
            for match in tag?.matches(in: lineText, range: lineFull) ?? [] where outsideCode(match.range) {
                storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: absolute(match.range))
            }
        }
        storage.endEditing()
    }
}
