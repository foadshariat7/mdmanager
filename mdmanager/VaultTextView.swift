import os
import SwiftUI
import AppKit
import MarkVaultCore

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
        if !part(2).isEmpty {
            marker = part(2) + (part(3).isEmpty ? "" : " [ ]")
        } else if let number = Int(part(4)) {
            marker = "\(number + 1)" + part(5)
        } else {
            marker = ">"
        }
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
            insertImages(files.compactMap { url in (try? Data(contentsOf: url))
                    .map { PastedImage(data: $0, name: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension) } },
                         at: selectedRange())
            return
        }
        if pasteboard.string(forType: .string) == nil, let image = Self.pngData(from: pasteboard) {
            insertImages([PastedImage(data: image, name: "pasted-image", ext: "png")], at: selectedRange())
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
            insertImages(files.compactMap { url in (try? Data(contentsOf: url))
                    .map { PastedImage(data: $0, name: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension) } },
                         at: NSRange(location: index, length: 0))
            return true
        }
        return super.performDragOperation(sender)
    }

    private func insertImages(_ images: [PastedImage], at range: NSRange) {
        guard let saveAsset else { NSSound.beep(); return }
        Task { @MainActor in
            var links: [String] = []
            for image in images {
                do {
                    let ext = image.ext.lowercased() == "tif" || image.ext.lowercased() == "tiff" ? "png" : image.ext
                    let needsPNG = ext == "png" && image.ext.lowercased() != "png"
                    let data = needsPNG ? (Self.pngData(fromImageData: image.data) ?? image.data) : image.data
                    let path = try await saveAsset(data, image.name, ext)
                    links.append("![\(image.name)](\(path))")
                } catch { reportError?(error) }
            }
            guard !links.isEmpty else { return }
            let location = min(range.location, (string as NSString).length)
            apply(EditorCommands.insertSnippet(string,
                    selection: NSRange(location: location, length: min(range.length, (string as NSString).length - location)),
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
        if following == "]]" {
            setSelectedRange(NSRange(location: caret + 2, length: 0))
        } else {
            insertText("]]", replacementRange: selectedRange())
        }
    }

}
