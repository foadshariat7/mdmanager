import os
import SwiftUI
import AppKit
import MarkVaultCore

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

/// Image data dropped or pasted into the editor, saved to the vault's assets folder.
struct PastedImage {
    let data: Data
    let name: String
    let ext: String
}
