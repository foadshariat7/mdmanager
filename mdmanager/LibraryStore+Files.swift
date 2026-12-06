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
    // MARK: Folders

    func newFolder(in parentPath: String? = nil) {
        guard let root = activeVault?.url else { return }
        let parent = parentPath.map { root.appendingPathComponent($0, isDirectory: true) } ?? root
        guard let name = askForName(title: String(localized: "New folder"), initial: String(localized: "New Folder"),
                                    confirm: String(localized: "Create Folder")) else { return }
        Task {
            do {
                let url = try await fileService.createFolder(name, in: parent, root: root)
                await refresh()
                folderFilter = FileService.relativePath(of: url, in: root)
                tagFilter = nil
                section = .all
            } catch { report(error) }
        }
    }

    /// Saves and locks an open note before its file is renamed, moved, or trashed.
    /// Returns false (and unlocks) if it could not be saved.
    func prepareForFileChange(_ url: URL) async -> Bool {
        guard let session = sessions.first(where: { $0.id == url }) else { return true }
        session.isLocked = true
        if await session.flush() { return true }
        session.isLocked = false
        return false
    }

    /// Drops a note's recovery copy after it was saved and moved; failure only leaves a stale copy behind.
    func clearRecovery(_ url: URL) async {
        do { try await recovery.clear(url) } catch {
            Log.files.error("Recovery copy not cleared: \(error.localizedDescription, privacy: .public)")
        }
    }

    func unlock(_ url: URL) { sessions.first { $0.id == url }?.isLocked = false }

    /// Saves and closes every open note inside `folder`. Returns nil if one could not be saved.
    func closeSessions(inside folder: URL) async -> [URL]? {
        let prefix = folder.standardizedFileURL.path + "/"
        let inside = sessions.filter { $0.id.standardizedFileURL.path.hasPrefix(prefix) }
        inside.forEach { $0.isLocked = true }
        for session in inside where !(await session.flush()) {
            inside.forEach { $0.isLocked = false }
            errorMessage = String(localized: "Resolve “\(session.title)” before changing its folder.")
            return nil
        }
        sessions.removeAll { inside.map(\.id).contains($0.id) }
        if let selectedURL, inside.contains(where: { $0.id == selectedURL }) { self.selectedURL = sessions.last?.id }
        persistWorkspace()
        return inside.map(\.id)
    }

    /// After a folder rename: moves version history, labels, favorites, and recents of every note under `oldPrefix`.
    func moveNoteState(from oldPrefix: String, to newPrefix: String) async throws {
        for file in files where file.url.standardizedFileURL.path.hasPrefix(oldPrefix) {
            let moved = URL(fileURLWithPath: newPrefix + file.url.standardizedFileURL.path.dropFirst(oldPrefix.count))
            await clearRecovery(file.url)
            do {
                try await history.move(from: file.url, to: moved)
            } catch {
                logger.error("History not moved: \(error.localizedDescription, privacy: .public)")
            }
        }
        for (oldPath, item) in metadata where oldPath.hasPrefix(oldPrefix) {
            let newPath = newPrefix + oldPath.dropFirst(oldPrefix.count)
            metadata.removeValue(forKey: oldPath)
            item.path = newPath
            metadata[newPath] = item
            if favorites.remove(oldPath) != nil { favorites.insert(newPath) }
            movePathState(from: oldPath, to: String(newPath))
            if recent.remove(oldPath) != nil { recent.insert(newPath) }
        }
        try container?.mainContext.save()
    }

    func renameFolder(_ path: String) {
        guard let root = activeVault?.url else { return }
        let folder = root.appendingPathComponent(path, isDirectory: true)
        guard let name = askForName(title: String(localized: "Rename folder"), initial: folder.lastPathComponent,
                                    confirm: String(localized: "Rename")) else { return }
        Task {
            guard let reopened = await closeSessions(inside: folder) else { return }
            do {
                let destination = try await fileService.renameFolder(folder, to: name, root: root)
                let oldPrefix = folder.standardizedFileURL.path + "/"
                let newPrefix = destination.standardizedFileURL.path + "/"
                try await moveNoteState(from: oldPrefix, to: newPrefix)
                let newRelative = FileService.relativePath(of: destination, in: root)
                if let filter = folderFilter, filter == path || filter.hasPrefix(path + "/") {
                    folderFilter = newRelative + filter.dropFirst(path.count)
                }
                var moves: [URL: URL] = [:]
                for file in files where file.url.standardizedFileURL.path.hasPrefix(oldPrefix) {
                    moves[file.url] = URL(fileURLWithPath: newPrefix + file.url.standardizedFileURL.path.dropFirst(oldPrefix.count))
                }
                let updated = await updateLinks(moves: moves)
                await refresh()
                for url in reopened {
                    await open(URL(fileURLWithPath: newPrefix + url.standardizedFileURL.path.dropFirst(oldPrefix.count)))
                }
                linkToast(String(localized: "Folder renamed"), updated: updated)
            } catch { report(error) }
        }
    }

    func trashFolder(_ path: String) {
        guard let root = activeVault?.url else { return }
        let folder = root.appendingPathComponent(path, isDirectory: true)
        let count = files.filter { $0.relativePath.hasPrefix(path + "/") }.count
        let alert = NSAlert()
        alert.messageText = String(localized: "Move “\(folder.lastPathComponent)” to the Trash?")
        alert.informativeText = count == 0 ? String(localized: "The folder is empty.")
            : String(localized: "It contains \(count) notes. You can restore them from the Trash.")
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            guard await closeSessions(inside: folder) != nil else { return }
            do {
                let location = try await fileService.trash(folder, root: root)
                undoTrash = TrashedItem(trashed: location, original: folder, root: root)
                if let filter = folderFilter, filter == path || filter.hasPrefix(path + "/") { folderFilter = nil }
                toast = String(localized: "Folder moved to Trash")
                await refresh()
            } catch { report(error) }
        }
    }

    func rename(_ url: URL) {
        guard let root = activeVault?.url else { return }
        guard let name = askForName(title: String(localized: "Rename note"),
                                    initial: url.deletingPathExtension().lastPathComponent,
                                    confirm: String(localized: "Rename")) else { return }
        Task {
            guard await prepareForFileChange(url) else { return }
            do {
                let destination = try await fileService.rename(url, to: name, root: root)
                try await history.move(from: url, to: destination)
                await clearRecovery(url)
                sessions.removeAll { $0.id == url }
                let item = record(url)
                metadata.removeValue(forKey: url.path)
                item.path = destination.path
                metadata[destination.path] = item
                if favorites.remove(url.path) != nil { favorites.insert(destination.path) }
                movePathState(from: url.path, to: destination.path)
                try container?.mainContext.save()
                let updated = await updateLinks(moves: [url: destination])
                await refresh()
                await open(destination)
                linkToast(String(localized: "Note renamed"), updated: updated)
            } catch { unlock(url); report(error) }
        }
    }

    func duplicate(_ url: URL) {
        guard let root = activeVault?.url else { return }
        Task {
            do {
                let source = try await fileService.read(url, root: root)
                let text = sessions.first(where: { $0.id == url })?.text ?? source.text
                let destination = try await fileService.create(url.deletingPathExtension().lastPathComponent + " copy", text: text,
                                                              in: url.deletingLastPathComponent(), root: root)
                await refresh()
                await open(destination)
            } catch { report(error) }
        }
    }

    func trash(_ url: URL) {
        guard let root = activeVault?.url else { return }
        Task {
            guard await prepareForFileChange(url) else { return }
            do {
                let location = try await fileService.trash(url, root: root)
                undoTrash = TrashedItem(trashed: location, original: url, root: root)
                sessions.removeAll { $0.id == url }
                if selectedURL == url { selectedURL = sessions.last?.id }
                toast = String(localized: "Note moved to Trash")
                await refresh()
            } catch { unlock(url); report(error) }
        }
    }

    func restoreTrash() {
        guard let item = undoTrash else { return }
        Task {
            do {
                try await fileService.restore(item.trashed, to: item.original, root: item.root)
                undoTrash = nil
                toast = nil
                await refresh()
                if !item.original.hasDirectoryPath { await open(item.original) }
            } catch { report(error) }
        }
    }

    func copy(_ format: CopyFormat) {
        guard let session else { return }
        let rendered = session.rendered ?? MarkdownRenderer.render(session.text, direction: session.direction)
        let plain = rendered.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch format {
        case .markdown:
            pasteboard.setString(session.text, forType: .string)
        case .plainText:
            pasteboard.setString(plain, forType: .string)
        case .htmlSource:
            pasteboard.setString(rendered.cleanBodyHTML, forType: .string)
        case .slack:
            pasteboard.setString(FormatConverter.convert(session.text, to: .slack), forType: .string)
        case .jira:
            pasteboard.setString(FormatConverter.convert(session.text, to: .jira), forType: .string)
        case .linkedIn:
            pasteboard.setString(FormatConverter.convert(session.text, to: .linkedIn), forType: .string)
        case .notion:
            // Notion reads Markdown from plain text and keeps structure from HTML; offer both.
            pasteboard.setString(FrontMatter(session.text).body, forType: .string)
            pasteboard.setString("<meta charset=\"utf-8\">" + rendered.cleanBodyHTML, forType: .html)
        case .richText:
            // Fragment keeps dir attributes so RTL paragraphs stay right-to-left in Mail, Pages, and Notes.
            let fragment = "<meta charset=\"utf-8\"><div dir=\"\(session.direction.rawValue)\">\(rendered.cleanBodyHTML)</div>"
            pasteboard.setString(fragment, forType: .html)
            if let attributed = NSAttributedString(html: Data(fragment.utf8), documentAttributes: nil),
               let rtf = attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:]) {
                pasteboard.setData(rtf, forType: .rtf)
            }
            pasteboard.setString(plain, forType: .string)
        }
        toast = String(localized: "Copied as \(format.title)")
    }
}
