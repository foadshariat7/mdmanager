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
        let pass = Pass(storage: storage, fontSize: fontSize,
                        caretLine: text.lineRange(for: NSRange(location: min(caret, text.length), length: 0)))
        storage.beginEditing()
        storage.addAttribute(.font, value: pass.body, range: full)
        storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
        for key: NSAttributedString.Key in [.backgroundColor, .strikethroughStyle, .underlineStyle, .link] {
            storage.removeAttribute(key, range: full)
        }
        var fences = FenceTracker()
        var location = 0
        while location < text.length {
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(lineRange)
            let lineText = text.substring(with: lineRange).trimmingCharacters(in: .newlines)
            let line = Line(text: lineText, range: NSRange(location: lineRange.location, length: (lineText as NSString).length))
            if fences.consume(lineText) {
                pass.styleFenced(line, lineRange: lineRange)
                continue
            }
            pass.styleBlock(line)
            pass.styleInline(line)
        }
        storage.endEditing()
    }

    /// One source line: its text and where it sits in the document.
    private struct Line {
        let text: String
        let range: NSRange
        var full: NSRange { NSRange(location: 0, length: range.length) }
        /// Converts a range within the line to a document range.
        func absolute(_ local: NSRange) -> NSRange { NSRange(location: local.location + range.location, length: local.length) }
    }

    /// Fonts, colours, and the caret line for one styling pass.
    @MainActor private struct Pass {
        let storage: NSTextStorage
        let fontSize: CGFloat
        let caretLine: NSRange
        var body: NSFont { EditorFonts.body(size: fontSize) }
        var mono: NSFont { EditorFonts.mono(size: fontSize - 1) }
        let hidden = NSFont.systemFont(ofSize: 0.01)
        let codeBackground = NSColor.secondaryLabelColor.withAlphaComponent(0.09)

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

        func styleFenced(_ line: Line, lineRange: NSRange) {
            storage.addAttribute(.font, value: mono, range: lineRange)
            storage.addAttribute(.backgroundColor, value: codeBackground, range: lineRange)
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: line.range)
            }
        }

        /// Headings, quotes, tasks, and list markers.
        func styleBlock(_ line: Line) {
            if let match = heading?.firstMatch(in: line.text, range: line.full) {
                let level = match.range(at: 1).length
                let scale: CGFloat = [1.75, 1.45, 1.22, 1.1, 1.0, 0.95][min(level, 6) - 1]
                let font = NSFont.systemFont(ofSize: fontSize * scale, weight: level <= 2 ? .bold : .semibold)
                storage.addAttribute(.font, value: font, range: line.range)
                marker(line.absolute(match.range))
            } else if let match = quote?.firstMatch(in: line.text, range: line.full) {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: line.range)
                addTrait(.italicFontMask, to: line.range)
                marker(line.absolute(match.range))
            } else if let match = task?.firstMatch(in: line.text, range: line.full) {
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: line.absolute(match.range))
                if (line.text as NSString).substring(with: match.range(at: 2)).lowercased() == "x" {
                    let rest = line.absolute(NSRange(location: NSMaxRange(match.range), length: line.range.length - match.range.length))
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest)
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: rest)
                }
            } else if let match = listMarker?.firstMatch(in: line.text, range: line.full) {
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: line.absolute(match.range))
            }
        }

        /// Inline code first (its ranges are excluded from other styling), then emphasis, links, and tags.
        func styleInline(_ line: Line) {
            var codeRanges: [NSRange] = []
            for match in inlineCode?.matches(in: line.text, range: line.full) ?? [] {
                codeRanges.append(match.range)
                storage.addAttribute(.font, value: mono, range: line.absolute(match.range(at: 2)))
                storage.addAttribute(.backgroundColor, value: codeBackground, range: line.absolute(match.range(at: 2)))
                let fence = match.range(at: 1).length
                marker(line.absolute(NSRange(location: match.range.location, length: fence)))
                marker(line.absolute(NSRange(location: NSMaxRange(match.range) - fence, length: fence)))
            }
            func outsideCode(_ range: NSRange) -> Bool { !codeRanges.contains { NSIntersectionRange($0, range).length > 0 } }
            func matches(_ expression: NSRegularExpression?) -> [NSTextCheckingResult] {
                (expression?.matches(in: line.text, range: line.full) ?? []).filter { outsideCode($0.range) }
            }
            func styleDelimited(_ expression: NSRegularExpression?, _ apply: (NSRange) -> Void) {
                for match in matches(expression) {
                    let delimiter = match.range(at: 1).length
                    apply(line.absolute(match.range(at: 2)))
                    marker(line.absolute(NSRange(location: match.range.location, length: delimiter)))
                    marker(line.absolute(NSRange(location: NSMaxRange(match.range) - delimiter, length: delimiter)))
                }
            }
            styleDelimited(bold) { addTrait(.boldFontMask, to: $0) }
            styleDelimited(italic) { addTrait(.italicFontMask, to: $0) }
            styleDelimited(strike) { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: $0) }
            styleDelimited(highlight) {
                storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), range: $0)
            }
            for match in matches(wiki) {
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: line.absolute(match.range(at: 2)))
                marker(line.absolute(match.range(at: 1)))
                marker(line.absolute(match.range(at: 3)))
            }
            for match in matches(link) {
                let label = line.absolute(match.range(at: 2))
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: label)
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: label)
                marker(line.absolute(match.range(at: 1)))
                marker(line.absolute(match.range(at: 3)))
            }
            for match in matches(tag) {
                storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: line.absolute(match.range))
            }
        }
    }
}
