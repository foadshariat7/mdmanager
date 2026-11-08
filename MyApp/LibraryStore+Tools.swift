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
    /// Current text of every note in scope (open notes include unsaved edits).
    func findTargets(wholeVault: Bool) -> [(file: VaultFile, text: String)] {
        let open = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.text) })
        if !wholeVault {
            guard let session, let file = files.first(where: { $0.url == session.id }) else { return [] }
            return [(file, session.text)]
        }
        return files.compactMap { file in (open[file.url] ?? contents[file.url]).map { (file, $0) } }
    }

    /// Replaces in every note in scope. Each changed note gets a "Before replace" version first.
    func replaceAll(_ query: FindQuery, with template: String, wholeVault: Bool) async -> (notes: Int, replacements: Int) {
        guard let root = activeVault?.url else { return (0, 0) }
        var notes = 0, total = 0
        var failures: [String] = []
        for target in findTargets(wholeVault: wholeVault) {
            do {
                if let session = sessions.first(where: { $0.id == target.file.url }) {
                    guard case let .success((text, count)) = FindReplace.replaceAll(in: session.text, query: query, with: template),
                          count > 0 else { continue }
                    await session.snapshot(session.text, reason: "Before replace")
                    session.edit(text)
                    notes += 1; total += count
                } else {
                    let snapshot = try await fileService.read(target.file.url, root: root)
                    guard case let .success((text, count)) = FindReplace.replaceAll(in: snapshot.text, query: query, with: template),
                          count > 0 else { continue }
                    try await history.snapshot(snapshot.text, for: target.file.url, reason: "Before replace")
                    _ = try await fileService.save(text, at: target.file.url, root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
                    notes += 1; total += count
                }
            } catch {
                failures.append(target.file.title)
                logger.error("Replace skipped a note: \(error.localizedDescription, privacy: .public)")
            }
        }
        if !failures.isEmpty {
            errorMessage = String(localized: "These notes were not changed: \(failures.joined(separator: ", "))")
        }
        scheduleRefresh()
        return (notes, total)
    }
    /// The collection whose search is showing, while the search field still holds its query.
    var activeCollection: SmartCollection? {
        collections.first { $0.query == query.trimmingCharacters(in: .whitespaces) && $0.id == selectedCollectionID }
    }

    func show(_ collection: SmartCollection) {
        section = .all
        folderFilter = nil
        tagFilter = nil
        labelFilter = nil
        selectedCollectionID = collection.id
        query = collection.query
        search()
    }

    func saveSearchAsCollection() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let name = askForName(title: String(localized: "Save search as collection"),
                                                    message: text, initial: text, confirm: String(localized: "Save")) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let collection = SmartCollection(name: clean, query: text, icon: "sparkle.magnifyingglass")
        collections.append(collection)
        selectedCollectionID = collection.id
    }

    func renameCollection(_ collection: SmartCollection) {
        guard let index = collections.firstIndex(of: collection),
              let name = askForName(title: String(localized: "Rename collection"), initial: collection.name,
                                    confirm: String(localized: "Rename")),
              !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        collections[index].name = name.trimmingCharacters(in: .whitespaces)
    }

    func deleteCollection(_ collection: SmartCollection) {
        collections.removeAll { $0.id == collection.id }
        if selectedCollectionID == collection.id { selectedCollectionID = nil }
    }

    /// Notes with no resolved links in or out.
    func orphanURLs() -> Set<URL> {
        var connected = Set<URL>()
        for (source, links) in outgoingLinks {
            for link in links {
                if let target = resolve(link.target, from: source), target != source {
                    connected.insert(source)
                    connected.insert(target)
                }
            }
        }
        return Set(files.map(\.url)).subtracting(connected)
    }

    /// Front-matter fields of every note (open notes use their unsaved text).
    func properties() -> [(file: VaultFile, fields: [String: String])] {
        var texts = contents
        for session in sessions { texts[session.id] = session.text }
        return files.map { file in (file, texts[file.url].map { FrontMatter($0).fields } ?? [:]) }
    }

    /// Sets (or, with an empty value, removes) one property in a note.
    func setProperty(_ key: String, to value: String, in file: VaultFile) async {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        func change(_ text: String) -> String {
            trimmed.isEmpty ? FrontMatter.removing(key, in: text) : FrontMatter.setting(key, to: trimmed, in: text)
        }
        if let session = sessions.first(where: { $0.id == file.url }) {
            session.edit(change(session.text))
            return
        }
        guard let root = activeVault?.url else { return }
        do {
            let snapshot = try await fileService.read(file.url, root: root)
            let updated = change(snapshot.text)
            guard updated != snapshot.text else { return }
            try await history.snapshot(snapshot.text, for: file.url, reason: "Autosave", minimumInterval: 300)
            _ = try await fileService.save(updated, at: file.url, root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
            contents[file.url] = updated
            scheduleRefresh()
        } catch { report(error, context: String(localized: "“\(file.title)” was not changed.")) }
    }

    func diagnose() async -> LinkDoctor.Report {
        guard let root = activeVault?.url else { return LinkDoctor.Report() }
        var texts = contents
        for session in sessions { texts[session.id] = session.text }
        let assets: [String]
        do { assets = try await fileService.listAssets(root) } catch {
            Log.files.error("Could not list assets: \(error.localizedDescription, privacy: .public)")
            assets = []
        }
        let notes = files
        return await Task.detached(priority: .userInitiated) {
            LinkDoctor.scan(files: notes, texts: texts, assets: assets, root: root)
        }.value
    }

    /// Applies `transform` to a note's text, in the editor if open, otherwise on disk with a version saved first.
    @discardableResult
    func rewriteNote(_ url: URL, reason: String, _ transform: (String) -> String) async -> Bool {
        if let session = sessions.first(where: { $0.id == url }) {
            let updated = transform(session.text)
            guard updated != session.text else { return false }
            await session.snapshot(session.text, reason: reason)
            session.edit(updated)
            return true
        }
        guard let root = activeVault?.url else { return false }
        do {
            let snapshot = try await fileService.read(url, root: root)
            let updated = transform(snapshot.text)
            guard updated != snapshot.text else { return false }
            try await history.snapshot(snapshot.text, for: url, reason: reason)
            _ = try await fileService.save(updated, at: url, root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
            scheduleRefresh()
            return true
        } catch {
            report(error)
            return false
        }
    }

    func trashAsset(_ relativePath: String) async {
        guard let root = activeVault?.url else { return }
        do {
            _ = try await fileService.trash(root.appendingPathComponent(relativePath), root: root)
            toast = String(localized: "Moved to Trash")
        } catch { report(error) }
    }

    func createNote(named title: String, beside source: URL) async {
        guard let root = activeVault?.url else { return }
        let name = (WikiLinks.stripAnchor(title) as NSString).lastPathComponent
        let clean = name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
        do {
            _ = try await fileService.create(clean, text: "# \(clean)\n\n", in: source.deletingLastPathComponent(), root: root)
            await refresh()
        } catch { report(error) }
    }

    /// Creates a note in the current folder and opens it (used by Shortcuts).
    func createNote(named name: String, text: String) async -> Bool {
        guard let root = activeVault?.url, let folder = currentFolderURL else { return false }
        do {
            let body = text.isEmpty ? "# \(name)\n\n" : text
            let url = try await fileService.create(name, text: body, in: folder, root: root)
            await refresh()
            await open(url)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Opens a note given its file path, if it is inside an open vault (Spotlight, Handoff).
    func openPath(_ path: String) {
        guard vaults.contains(where: { path.hasPrefix($0.url.path + "/") }), FileManager.default.fileExists(atPath: path) else { return }
        let url = URL(fileURLWithPath: path)
        Task {
            if let vault = vaults.first(where: { path.hasPrefix($0.url.path + "/") }), vault != activeVault { await activate(vault) }
            await open(url)
        }
    }
}
