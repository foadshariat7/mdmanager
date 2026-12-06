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
    /// Notes in the vault's templates folder, offered by New from Template.
    var templates: [VaultFile] {
        let prefix = templatesFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/"
        return files.filter { $0.relativePath.hasPrefix(prefix) }
    }
    var canUndoTrash: Bool { undoTrash != nil && toast?.hasSuffix("moved to Trash") == true }
    /// The folder new notes go into: the selected folder, or the vault root.
    var currentFolderURL: URL? {
        guard let root = activeVault?.url else { return nil }
        guard let folderFilter else { return root }
        return root.appendingPathComponent(folderFilter, isDirectory: true)
    }

    func start() async {
        guard !started else { return }
        started = true
        do {
            let guide = URL.applicationSupportDirectory.appendingPathComponent("MarkVault/Getting Started", isDirectory: true)
            if !FileManager.default.fileExists(atPath: guide.path) {
                try FileManager.default.createDirectory(at: guide, withIntermediateDirectories: true)
                for (name, text) in WelcomeNotes.notes {
                    _ = try await fileService.create(name, text: text, in: guide)
                }
            }
            let showGuide = !UserDefaults.standard.bool(forKey: Self.hideGuideKey)
            vaults = showGuide ? [VaultLocation(url: guide, name: "Getting Started", isGuide: true)] : []
            vaults += try restoreSavedVaults()
            let last = UserDefaults.standard.string(forKey: "lastVault")
            guard let vault = vaults.first(where: { $0.url.path == last }) ?? vaults.first else { return }
            await activate(vault)
            await restoreTabs()
            let lastNote = UserDefaults.standard.string(forKey: "lastNote")
            let first = files.first { $0.url.path == lastNote } ??
                files.first { $0.title == "Welcome to MarkVault" } ?? files.first
            if let first { await open(first.url) }
        } catch { report(error) }
    }

    /// Reopens vaults saved as security-scoped bookmarks, refreshing stale bookmarks.
    /// A vault that can no longer be opened is reported and skipped.
    func restoreSavedVaults() throws -> [VaultLocation] {
        guard let container else { return [] }
        var restored: [VaultLocation] = []
        for record in try container.mainContext.fetch(FetchDescriptor<SavedVault>()) {
            var stale = false
            do {
                let url = try URL(resolvingBookmarkData: record.bookmark,
                    options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
                guard url.startAccessingSecurityScopedResource() else {
                    throw CocoaError(.fileReadNoPermission)
                }
                accessedURLs.append(url)
                if stale {
                    record.bookmark = try url.bookmarkData(options: .withSecurityScope,
                        includingResourceValuesForKeys: nil, relativeTo: nil)
                    try container.mainContext.save()
                }
                restored.append(VaultLocation(url: url, name: record.name, isGuide: false))
            } catch {
                report(error, context: "Open \(record.name) again to restore folder access.")
            }
        }
        return restored
    }

    /// Reopens the tabs (and the second pane) from the last session, if their files still exist.
    func restoreTabs() async {
        let tabPaths = UserDefaults.standard.stringArray(forKey: "openTabs") ?? []
        for path in tabPaths {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path), vaults.contains(where: { path.hasPrefix($0.url.path + "/") }) {
                await open(url)
            }
        }
        if let path = UserDefaults.standard.string(forKey: "secondaryNote"), sessions.contains(where: { $0.id.path == path }) {
            secondaryURL = URL(fileURLWithPath: path)
        }
    }

    func chooseVault() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Open a vault")
        panel.message = String(localized: "Choose a folder of Markdown files. Your files stay in this folder.")
        panel.prompt = String(localized: "Open Vault")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await addVault(url) }
    }

    func addVault(_ url: URL) async {
        if let existing = vaults.first(where: { $0.url == url }) { await activate(existing); return }
        do {
            guard url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
            accessedURLs.append(url)
            let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            if let container {
                container.mainContext.insert(SavedVault(path: url.path, bookmark: bookmark, name: url.lastPathComponent))
                try container.mainContext.save()
            }
            let vault = VaultLocation(url: url, name: url.lastPathComponent, isGuide: false)
            vaults.append(vault)
            await activate(vault)
            if let first = files.first { await open(first.url) }
        } catch { report(error) }
    }

    func activate(_ vault: VaultLocation) async {
        activeVault = vault
        section = .all
        folderFilter = nil
        tagFilter = nil
        labelFilter = nil
        query = ""
        searchHits = nil
        UserDefaults.standard.set(vault.url.path, forKey: "lastVault")
        openSearchIndex(for: vault.url)
        watcher?.stop()
        watcher = VaultWatcher(url: vault.url) { [weak self] in self?.scheduleRefresh() }
        if watcher?.isWatching == false { errorMessage = String(localized: "Live folder watching could not start. Reopen the vault to retry.") }
        await refresh()
    }

    func openSearchIndex(for vault: URL) {
        searchIndex = nil
        indexedPaths = nil
        noteCache = [:]
        let hash = SHA256.hash(data: Data(vault.standardizedFileURL.path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let url = URL.applicationSupportDirectory.appendingPathComponent("MarkVault/Index/\(hash).sqlite")
        do {
            searchIndex = try SearchIndexStore(url: url)
        } catch {
            logger.error("Search index unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            await refresh()
            for session in sessions { await session.checkExternalChanges() }
        }
    }

    /// Re-lists the vault and re-reads only notes whose modification date or size changed.
    func refresh() async {
        guard let vault = activeVault else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true
        defer { if generation == refreshGeneration { isLoading = false } }
        do {
            let result = try await fileService.list(vault.url)
            let folderPaths = try await fileService.folders(vault.url)
            guard generation == refreshGeneration, activeVault == vault else { return }
            files = result
            folders = FolderNode.tree(folders: folderPaths, files: result)
            if let folderFilter, !folderPaths.contains(folderFilter) { self.folderFilter = nil }

            guard let warmed = await warmFromIndex(result, generation: generation),
                  let changed = await readChanged(result, skipping: Set(warmed.map(\.file.url)), in: vault, generation: generation)
            else { return }
            let fresh = warmed + changed
            let warmedURLs = Set(warmed.map(\.file.url))
            let input = fresh
            let computed = await Task.detached(priority: .userInitiated) {
                input.map { ($0, NoteFacts(text: $0.text, url: $0.file.url)) }
            }.value
            guard generation == refreshGeneration, activeVault == vault else { return }
            for (note, facts) in computed {
                noteCache[note.file.url] = CachedNote(modified: note.file.modified, size: note.file.size, text: note.text,
                                                      facts: facts, tooLarge: note.tooLarge)
            }
            let present = Set(result.map(\.url))
            noteCache = noteCache.filter { present.contains($0.key) }
            applyIndex()
            Task { await refreshGit() }
            updateSearchIndex(changed: computed.map(\.0).filter { !$0.tooLarge && !warmedURLs.contains($0.file.url) }
                    .map { ($0.file, $0.text) },
                              present: Set(result.map(\.url.path)))
        } catch is CancellationError {
            return
        } catch {
            report(error)
        }
    }

    /// First refresh of a vault: reuses text from the persistent index for files that have not changed.
    /// Returns nil if a newer refresh started meanwhile.
    func warmFromIndex(_ files: [VaultFile], generation: Int) async -> [LoadedNote]? {
        guard indexedPaths == nil, let searchIndex else { return [] }
        let rows: [String: SearchIndexStore.Row]
        do { rows = try await searchIndex.rows() } catch {
            Log.library.error("Search index unreadable, rebuilding: \(error.localizedDescription, privacy: .public)")
            rows = [:]
        }
        guard generation == refreshGeneration else { return nil }
        indexedPaths = Set(rows.keys)
        return files.compactMap { file in
            guard noteCache[file.url] == nil, let row = rows[file.url.path],
                  row.modified == file.modified, row.size == file.size else { return nil }
            return LoadedNote(file: file, text: row.text, tooLarge: false)
        }
    }

    /// Reads notes that are new or changed since they were cached. Returns nil if a newer refresh started meanwhile.
    func readChanged(_ files: [VaultFile], skipping: Set<URL>, in vault: VaultLocation, generation: Int) async -> [LoadedNote]? {
        var notes: [LoadedNote] = []
        for file in files where !skipping.contains(file.url) {
            if let cached = noteCache[file.url], cached.modified == file.modified, cached.size == file.size { continue }
            if file.size > Self.maxIndexedBytes {
                notes.append(LoadedNote(file: file, text: "", tooLarge: true))
                continue
            }
            do {
                notes.append(LoadedNote(file: file, text: try await fileService.read(file.url, root: vault.url).text, tooLarge: false))
            } catch {
                logger.error("Index skipped a file: \(error.localizedDescription, privacy: .public)")
            }
            guard generation == refreshGeneration else { return nil }
        }
        return notes
    }

    /// Writes changed notes to the persistent index and drops notes that no longer exist.
    func updateSearchIndex(changed: [(VaultFile, String)], present: Set<String>) {
        guard let searchIndex else { return }
        let removed = Array((indexedPaths ?? []).subtracting(present))
        indexedPaths = (indexedPaths ?? []).subtracting(removed).union(changed.map(\.0.url.path))
        let rows = changed.map {
            SearchIndexStore.Entry(path: $0.0.url.path, title: $0.0.title, modified: $0.0.modified, size: $0.0.size, text: $0.1)
        }
        // Spotlight mirrors the same changes (tags come from the in-memory index).
        SpotlightIndexer.index(changed.map { SpotlightNote(file: $0.0, text: $0.1, tags: tagsByFile[$0.0.url] ?? []) })
        SpotlightIndexer.remove(removed)
        Task {
            do {
                try await searchIndex.upsert(rows)
                try await searchIndex.remove(removed)
            } catch { logger.error("Search index update failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Rebuilds tags, tasks, links, and backlinks from the disk cache plus the live text of open notes.
    func applyIndex() {
        guard let root = activeVault?.url else { return }
        let openIDs = Set(sessions.map(\.id))
        liveFacts = liveFacts.filter { openIDs.contains($0.key) }
        var texts: [URL: String] = [:], tags: [URL: [String]] = [:], links: [URL: [NoteLink]] = [:]
        var tasks: [TaskItem] = [], taskURLs = Set<URL>(), keys = Set<String>()
        var large: [URL] = []
        for file in files {
            keys.insert(WikiLinks.key(file.title))
            keys.insert(WikiLinks.key(file.relativePath))
            let cached = noteCache[file.url]
            if cached?.tooLarge == true { large.append(file.url) }
            let live = liveFacts[file.url]
            guard let text = live?.text ?? cached?.text, let facts = live?.facts ?? cached?.facts else { continue }
            texts[file.url] = text
            tags[file.url] = facts.tags
            if !facts.links.isEmpty { links[file.url] = facts.links }
            tasks.append(contentsOf: facts.tasks)
            if facts.tasks.contains(where: { !$0.done }) { taskURLs.insert(file.url) }
        }
        contents = texts
        tagsByFile = tags
        outgoingLinks = links
        indexedTasks = tasks
        taskFiles = taskURLs
        if noteKeys != keys { noteKeys = keys }
        if largeFiles != large { largeFiles = large }
        linkIndex = LinkIndex(files: files, root: root)
        backlinks = buildBacklinks()
        sessions.forEach { $0.setNoteKeys(noteKeys) }
        search()
    }

    /// Re-indexes an open note shortly after typing pauses, so backlinks, tags, and tasks stay current.
    func scheduleLiveIndex(_ session: DocumentSession) {
        liveIndexTask?.cancel()
        liveIndexTask = Task {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            let text = session.text
            let url = session.id
            let facts = await Task.detached(priority: .utility) { NoteFacts(text: text, url: url) }.value
            guard !Task.isCancelled, sessions.contains(where: { $0 === session }) else { return }
            liveFacts[url] = (text, facts)
            applyIndex()
        }
    }
}
