import os
import AppKit
import Foundation
import Observation
import SwiftData
import UniformTypeIdentifiers
import OSLog
import CryptoKit
import MarkVaultCore

extension LibraryStore {
    // MARK: Export

    enum ExportFormat: String, CaseIterable, Identifiable {
        case pdf, html, word, rtf, image, markdown
        var id: Self { self }
        var title: String {
            switch self {
            case .pdf: String(localized: "PDF")
            case .html: String(localized: "Web Page (HTML)")
            case .word: String(localized: "Word Document")
            case .rtf: String(localized: "Rich Text (RTF)")
            case .image: String(localized: "Image (PNG)")
            case .markdown: String(localized: "Markdown")
            }
        }
        var type: UTType {
            switch self {
            case .pdf: .pdf
            case .html: .html
            case .word: UTType(filenameExtension: "docx") ?? .data
            case .rtf: .rtf
            case .image: .png
            case .markdown: UTType(filenameExtension: "md") ?? .plainText
            }
        }
        var fileExtension: String { type.preferredFilenameExtension ?? rawValue }
    }

    /// Renders for export: the light paper theme, wider text, bundled scripts on.
    func exportRendering(text: String, direction: TextDirection) -> RenderedDocument {
        var options = renderOptions
        options.theme = .paper
        options.fontSize = 16
        options.contentWidth = 900
        options.scripts = true
        return MarkdownRenderer.render(text, direction: direction, options: options, noteKeys: noteKeys)
    }

    func askForExportURL(title: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = title + "." + (type.preferredFilenameExtension ?? "")
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Writes one note in `format`. The source's text is the note's current (possibly unsaved) text.
    func write(_ format: ExportFormat, _ source: ExportSource, to url: URL) async throws {
        let (text, direction, note, root) = (source.text, source.direction, source.note, source.root)
        let assets = VaultAssetHandler(root: root, directory: note.deletingLastPathComponent())
        switch format {
        case .markdown:
            try Data(text.utf8).write(to: url, options: .atomic)
        case .pdf:
            try await NoteExporter.exportPDF(html: exportRendering(text: text, direction: direction).html, to: url, assets: assets)
        case .image:
            try await NoteExporter.exportImage(html: exportRendering(text: text, direction: direction).html, to: url, assets: assets)
        case .html, .rtf:
            let baked = try await NoteExporter.bakedHTML(html: exportRendering(text: text, direction: direction).html, assets: assets,
                                                         noteDirectory: note.deletingLastPathComponent(), root: root,
                                                         mathAsText: format == .rtf)
            let data = format == .html ? Data(baked.utf8) : try NoteExporter.rtfData(fromBakedHTML: baked)
            try data.write(to: url, options: .atomic)
        case .word:
            let directory = note.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            let data = DocxWriter.document(from: text, direction: direction) { path in
                // Only images inside the vault, within 20 MB.
                let decoded = path.removingPercentEncoding ?? path
                guard URL(string: path)?.scheme == nil else { return nil }
                let file = directory.appendingPathComponent(decoded).resolvingSymlinksInPath().standardizedFileURL
                guard file.path.hasPrefix(rootPath),
                      (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 <= 20_000_000 }) == true else { return nil }
                return try? Data(contentsOf: file)
            }
            try data.write(to: url, options: .atomic)
        }
    }

    func export(_ format: ExportFormat) {
        guard let session, let url = askForExportURL(title: session.title, type: format.type) else { return }
        let text = session.text, direction = session.direction, note = session.id, root = session.root
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                try await write(format, ExportSource(text: text, direction: direction, note: note, root: root), to: url)
                toast = String(localized: "Exported \(format.title)")
            } catch { report(error, context: String(localized: "The export did not finish.")) }
        }
    }

    func exportPDF() { export(.pdf) }
    func exportHTML() { export(.html) }

    func printNote() {
        guard let session else { return }
        let html = exportRendering(text: session.text, direction: session.direction).html
        let assets = VaultAssetHandler(root: session.root, directory: session.id.deletingLastPathComponent())
        Task {
            do {
                try await NoteExporter.print(html: html, assets: assets, over: NSApp.keyWindow)
            } catch {
                report(error)
            }
        }
    }

    /// Exports every note in a folder (and its subfolders) to a chosen folder, keeping the folder structure.
    func exportFolder(_ path: String?, as format: ExportFormat) {
        guard let root = activeVault?.url else { return }
        let prefix = path.map { $0 + "/" } ?? ""
        let notes = files.filter { $0.relativePath.hasPrefix(prefix) }
        guard !notes.isEmpty else { toast = String(localized: "This folder has no notes"); return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose where to export \(notes.count) notes")
        panel.prompt = String(localized: "Export")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        isExporting = true
        Task {
            defer { isExporting = false }
            var done = 0
            var failed: [String] = []
            for note in notes {
                toast = String(localized: "Exporting \(done + 1) of \(notes.count)…")
                let relative = String(note.relativePath.dropFirst(prefix.count))
                let target = destination.appendingPathComponent((relative as NSString).deletingPathExtension + "." + format.fileExtension)
                do {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let text: String
                    if let open = sessions.first(where: { $0.id == note.url }) {
                        text = open.text
                    } else {
                        text = try await fileService.read(note.url, root: root).text
                    }
                    let source = ExportSource(text: text, direction: DocumentSession.resolveDirection(text, default: defaultDirection),
                                              note: note.url, root: root)
                    try await write(format, source, to: target)
                    done += 1
                } catch {
                    failed.append(note.title)
                    logger.error("Batch export skipped a note: \(error.localizedDescription, privacy: .public)")
                }
            }
            toast = String(localized: "Exported \(done) of \(notes.count) notes")
            if !failed.isEmpty { errorMessage = String(localized: "These notes were not exported: \(failed.joined(separator: ", "))") }
        }
    }

    func flushAll() async -> [DocumentSession] {
        var blocked: [DocumentSession] = []
        for session in sessions where !(await session.flush()) {
            blocked.append(session)
            logger.error("Quit blocked by \(session.id.lastPathComponent, privacy: .private): dirty=\(session.isDirty) conflict=\(session.conflict != nil) error=\(session.errorMessage ?? "none", privacy: .public)")
        }
        return blocked
    }
}

/// One note to export: its current text, writing direction, file, and vault.
struct ExportSource {
    let text: String
    let direction: TextDirection
    let note: URL
    let root: URL
}
