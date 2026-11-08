import os
import AppKit
import Foundation
import Observation
import SwiftData
import UniformTypeIdentifiers
import OSLog
import CryptoKit
import MarkVaultCore

@MainActor @Observable
final class LibraryStore {
    var vaults: [VaultLocation] = []
    var activeVault: VaultLocation?
    var files: [VaultFile] = []
    var folders: [FolderNode] = []
    var sessions: [DocumentSession] = []
    var selectedURL: URL?
    var section: LibrarySection = .all
    var folderFilter: String?
    var query = ""
    var isSearching = false
    var isLoading = false
    var errorMessage: String?
    var toast: String?
    var showPalette = false
    var quickOpen = false
    var showInspector = true
    var showShortcuts = false
    var sortOrder = NoteSort(rawValue: UserDefaults.standard.string(forKey: "sortOrder") ?? "") ?? .name {
        didSet { UserDefaults.standard.set(sortOrder.rawValue, forKey: "sortOrder") }
    }
    /// Colour label per note path.
    private(set) var labels: [String: LabelColor] = [:]
    /// Custom sort position per note path.
    private(set) var customOrder: [String: Double] = [:]
    var labelFilter: LabelColor?
    var theme: PreviewTheme = .system { didSet { applyRenderOptions() } }
    var fontSize = 17.0 { didSet { applyRenderOptions() } }
    // Typography (Settings ▸ Preview), persisted.
    var lineHeight = UserDefaults.standard.object(forKey: "lineHeight") as? Double ?? 1.85 {
        didSet { UserDefaults.standard.set(lineHeight, forKey: "lineHeight"); applyRenderOptions() }
    }
    var contentWidth = UserDefaults.standard.object(forKey: "contentWidth") as? Double ?? 760 {
        didSet { UserDefaults.standard.set(contentWidth, forKey: "contentWidth"); applyRenderOptions() }
    }
    var previewFont = PreviewFont(rawValue: UserDefaults.standard.string(forKey: "previewFont") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(previewFont.rawValue, forKey: "previewFont"); applyRenderOptions() }
    }
    var customCSS = UserDefaults.standard.string(forKey: "customCSS") ?? "" {
        didSet { UserDefaults.standard.set(customCSS, forKey: "customCSS"); applyRenderOptions() }
    }
    /// Direction for notes that do not set `dir:` themselves.
    var defaultDirection = TextDirection(rawValue: UserDefaults.standard.string(forKey: "defaultDirection") ?? "") ?? .auto {
        didSet {
            UserDefaults.standard.set(defaultDirection.rawValue, forKey: "defaultDirection")
            sessions.forEach { $0.defaultDirection = defaultDirection }
        }
    }
    /// Digits shown in right-to-left text in the preview and exports.
    var digits = Bidi.Digits(rawValue: UserDefaults.standard.string(forKey: "digits") ?? "") ?? .western {
        didSet { UserDefaults.standard.set(digits.rawValue, forKey: "digits"); applyRenderOptions() }
    }
    /// Opt-in: show `https:` images in the preview (the only network use; off by default).
    var remoteImages = UserDefaults.standard.bool(forKey: "preview.remoteImages") {
        didSet { UserDefaults.standard.set(remoteImages, forKey: "preview.remoteImages"); applyRenderOptions() }
    }

    // MARK: Writing goals and streaks

    enum FocusDimming: String, CaseIterable { case off, paragraph, sentence }
    var focusDimming = FocusDimming(rawValue: UserDefaults.standard.string(forKey: "focusDimming") ?? "") ?? .paragraph {
        didSet { UserDefaults.standard.set(focusDimming.rawValue, forKey: "focusDimming") }
    }
    /// Words per day that count toward a streak.
    var dailyWordGoal = UserDefaults.standard.object(forKey: "dailyWordGoal") as? Int ?? 250 {
        didSet { UserDefaults.standard.set(dailyWordGoal, forKey: "dailyWordGoal") }
    }
    /// Word goal for notes without `goal:` (0 = none).
    var defaultNoteGoal = UserDefaults.standard.integer(forKey: "defaultNoteGoal") {
        didSet {
            UserDefaults.standard.set(defaultNoteGoal, forKey: "defaultNoteGoal")
            sessions.forEach { $0.defaultGoal = defaultNoteGoal }
        }
    }
    /// Words written per day (`yyyy-MM-dd`), kept for 400 days.
    private(set) var writingLog: [String: Int] = UserDefaults.standard.dictionary(forKey: "writingLog") as? [String: Int] ?? [:]
    var wordsToday: Int { writingLog[WritingStats.dayKey(.now)] ?? 0 }
    var streak: Int { WritingStats.streak(log: writingLog, threshold: max(1, dailyWordGoal)) }

    func recordWords(_ count: Int) {
        let key = WritingStats.dayKey(.now)
        writingLog[key, default: 0] += count
        if writingLog.count > 400, let oldest = writingLog.keys.sorted().first { writingLog.removeValue(forKey: oldest) }
        UserDefaults.standard.set(writingLog, forKey: "writingLog")
    }

    /// Distraction-free reading: the preview alone, without library or toolbars.
    var readerMode = false {
        didSet {
            if readerMode { focusMode = false }
            applyRenderOptions()
        }
    }
    /// Focus or reader mode: library, toolbars, and panels are hidden.
    var isDistractionFree: Bool { focusMode || readerMode }

    /// How notes are rendered in the preview right now.
    var renderOptions: RenderOptions {
        var options = RenderOptions()
        options.theme = theme
        options.fontSize = fontSize
        options.lineHeight = lineHeight
        options.contentWidth = Int(readerMode ? max(contentWidth, 820) : contentWidth)
        options.font = previewFont
        options.customCSS = customCSS
        options.scripts = true
        options.digits = digits
        options.remoteImages = remoteImages
        return options
    }

    private func applyRenderOptions() {
        let options = renderOptions
        sessions.forEach { $0.configure(options: options) }
    }
    private(set) var favorites: Set<String> = []
    private(set) var recent: Set<String> = []
    private(set) var tagsByFile: [URL: [String]] = [:]
    private(set) var taskFiles: Set<URL> = []
    private var indexedTasks: [TaskItem] = []
    /// Every task in the vault; open notes contribute their live (possibly unsaved) text.
    var allTasks: [TaskItem] {
        let open = Set(sessions.map(\.id))
        let templateURLs = Set(templates.map(\.url))
        let all = indexedTasks.filter { !open.contains($0.url) } + sessions.flatMap { TaskParser.tasks(in: $0.text, url: $0.id) }
        // Template placeholders and empty "- [ ]" lines are not real tasks.
        return all.filter { !templateURLs.contains($0.url) && !$0.text.isEmpty }
    }
    /// Ranked search results keyed by note; nil when not searching.
    private(set) var searchHits: [URL: (rank: Int, hit: SearchHit)]?
    /// Notes that link to each note, built from `[[wiki]]` and relative `.md` links.
    private(set) var backlinks: [URL: [Backlink]] = [:]
    private(set) var outgoingLinks: [URL: [NoteLink]] = [:]
    /// `WikiLinks.key` of every note title and vault-relative path, used to mark missing links.
    private(set) var noteKeys: Set<String> = []
    @ObservationIgnored private var contents: [URL: String] = [:]
    @ObservationIgnored private var noteCache: [URL: CachedNote] = [:]
    @ObservationIgnored private var liveFacts: [URL: (text: String, facts: NoteFacts)] = [:]
    @ObservationIgnored private var liveIndexTask: Task<Void, Never>?
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var linkIndex: LinkIndex?
    /// Persistent full-text index of the active vault (nil if it could not be opened; everything still works).
    @ObservationIgnored private var searchIndex: SearchIndexStore?
    @ObservationIgnored private var indexedPaths: Set<String>?
    /// Vaults larger than this use the index to narrow search candidates; smaller ones scan every note,
    /// which also matches inside words.
    static let indexedSearchThreshold = 2_000
    /// Notes over the indexing size limit in the active vault.
    private(set) var largeFiles: [URL] = []
    var tagFilter: String?
    /// Tags with how many notes use them; nested tags like `project/alpha` are kept whole.
    var tagCounts: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for tags in tagsByFile.values { for tag in tags { counts[tag, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
    }
    var tags: [String] { tagCounts.map(\.tag) }
    var session: DocumentSession? { sessions.first { $0.id == selectedURL } }
    var visibleFiles: [VaultFile] {
        let result = files.filter { file in
            if let folderFilter, !file.relativePath.hasPrefix(folderFilter + "/") { return false }
            if let tagFilter, !(tagsByFile[file.url] ?? []).contains(where: { $0 == tagFilter || $0.hasPrefix(tagFilter + "/") }) {
                return false
            }
            if let searchHits, searchHits[file.url] == nil { return false }
            if let labelFilter, labels[file.url.path] != labelFilter { return false }
            switch section {
            case .all: return true
            case .favorites: return favorites.contains(file.url.path)
            case .recent: return recent.contains(file.url.path)
            case .tasks: return taskFiles.contains(file.url)
            }
        }
        if let searchHits { return result.sorted { (searchHits[$0.url]?.rank ?? .max) < (searchHits[$1.url]?.rank ?? .max) } }
        switch sortOrder {
        case .name: return result
        case .modified: return result.sorted { $0.modified > $1.modified }
        case .size: return result.sorted { $0.size > $1.size }
        case .custom:
            // Arranged notes first in their order; the rest keep name order after them.
            return result.enumerated().sorted { lhs, rhs in
                let left = customOrder[lhs.element.url.path] ?? Double(1_000_000 + lhs.offset)
                let right = customOrder[rhs.element.url.path] ?? Double(1_000_000 + rhs.offset)
                return left < right
            }.map(\.element)
        }
    }

    let fileService = FileService()
    let recovery: RecoveryService
    let history: HistoryService
    var showHistory = false
    /// Hides everything but the editor and keeps the caret line centered.
    var focusMode = false { didSet { if focusMode { readerMode = false } } }

    // MARK: Settings (persisted in UserDefaults)
    var inboxName = UserDefaults.standard.string(forKey: "inboxName") ?? "Inbox" {
        didSet { UserDefaults.standard.set(inboxName, forKey: "inboxName") }
    }
    /// Path of the vault quick capture writes to; empty means the vault that is open.
    var captureVaultPath = UserDefaults.standard.string(forKey: "captureVaultPath") ?? "" {
        didSet { UserDefaults.standard.set(captureVaultPath, forKey: "captureVaultPath") }
    }
    var dailyFolder = UserDefaults.standard.string(forKey: "dailyFolder") ?? "Daily" {
        didSet { UserDefaults.standard.set(dailyFolder, forKey: "dailyFolder") }
    }
    var templatesFolder = UserDefaults.standard.string(forKey: "templatesFolder") ?? "Templates" {
        didSet { UserDefaults.standard.set(templatesFolder, forKey: "templatesFolder") }
    }
    /// Notes in the vault's templates folder, offered by New from Template.
    var templates: [VaultFile] {
        let prefix = templatesFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/"
        return files.filter { $0.relativePath.hasPrefix(prefix) }
    }
    var isExporting = false
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var metadata: [String: NoteMetadata] = [:]
    @ObservationIgnored private var started = false
    @ObservationIgnored private var accessedURLs: [URL] = []
    @ObservationIgnored private var undoTrash: (URL, URL, URL)?
    var canUndoTrash: Bool { undoTrash != nil && toast?.hasSuffix("moved to Trash") == true }
    /// The folder new notes go into: the selected folder, or the vault root.
    var currentFolderURL: URL? {
        guard let root = activeVault?.url else { return nil }
        guard let folderFilter else { return root }
        return root.appendingPathComponent(folderFilter, isDirectory: true)
    }
    @ObservationIgnored private let logger = Logger(subsystem: "MarkVault", category: "Library")

    init() {
        let support = URL.applicationSupportDirectory.appendingPathComponent("MarkVault", isDirectory: true)
        recovery = RecoveryService(directory: support.appendingPathComponent("Recovery", isDirectory: true))
        history = HistoryService(directory: support.appendingPathComponent("History", isDirectory: true))
        do {
            container = try ModelContainer(for: SavedVault.self, NoteMetadata.self)
            if let container {
                for record in try container.mainContext.fetch(FetchDescriptor<NoteMetadata>()) {
                    metadata[record.path] = record
                    if record.favorite { favorites.insert(record.path) }
                    if record.lastOpened != nil { recent.insert(record.path) }
                    if let label = LabelColor(rawValue: record.color) { labels[record.path] = label }
                    if let index = record.sortIndex { customOrder[record.path] = index }
                }
            }
        } catch { errorMessage = String(localized: "Library metadata could not be opened: \(error.localizedDescription)") }
        theme = PreviewTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "system") ?? .system
        let storedFont = UserDefaults.standard.double(forKey: "fontSize")
        fontSize = storedFont > 0 ? storedFont : 17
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
            vaults = [VaultLocation(url: guide, name: "Getting Started", isGuide: true)]
            if let container {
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
                        vaults.append(VaultLocation(url: url, name: record.name, isGuide: false))
                    } catch {
                        report(error, context: "Open \(record.name) again to restore folder access.")
                    }
                }
            }
            let last = UserDefaults.standard.string(forKey: "lastVault")
            let vault = vaults.first { $0.url.path == last } ?? vaults[0]
            await activate(vault)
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
            let lastNote = UserDefaults.standard.string(forKey: "lastNote")
            let first = files.first { $0.url.path == lastNote } ??
                files.first { $0.title == "Welcome to MarkVault" } ?? files.first
            if let first { await open(first.url) }
        } catch { report(error) }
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

    private func openSearchIndex(for vault: URL) {
        searchIndex = nil
        indexedPaths = nil
        noteCache = [:]
        let hash = SHA256.hash(data: Data(vault.standardizedFileURL.path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let url = URL.applicationSupportDirectory.appendingPathComponent("MarkVault/Index/\(hash).sqlite")
        do { searchIndex = try SearchIndexStore(url: url) }
        catch { logger.error("Search index unavailable: \(error.localizedDescription, privacy: .public)") }
    }

    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            await refresh()
            for session in sessions { await session.checkExternalChanges() }
        }
    }

    /// Notes larger than this are listed and can be opened, but are not indexed for search, tags, links, or tasks.
    static let maxIndexedBytes = 8_000_000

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

            var fresh: [(file: VaultFile, text: String, tooLarge: Bool)] = []
            // First refresh of a vault: reuse text from the persistent index for files that have not changed.
            var warmed = Set<URL>()
            if indexedPaths == nil, let searchIndex {
                let rows: [String: SearchIndexStore.Row]
                do { rows = try await searchIndex.rows() } catch {
                    Log.library.error("Search index unreadable, rebuilding: \(error.localizedDescription, privacy: .public)")
                    rows = [:]
                }
                guard generation == refreshGeneration else { return }
                indexedPaths = Set(rows.keys)
                for file in result where noteCache[file.url] == nil {
                    if let row = rows[file.url.path], row.modified == file.modified, row.size == file.size {
                        fresh.append((file, row.text, false))
                        warmed.insert(file.url)
                    }
                }
            }
            for file in result where !warmed.contains(file.url) {
                if let cached = noteCache[file.url], cached.modified == file.modified, cached.size == file.size { continue }
                if file.size > Self.maxIndexedBytes { fresh.append((file, "", true)); continue }
                do { fresh.append((file, try await fileService.read(file.url, root: vault.url).text, false)) }
                catch { logger.error("Index skipped a file: \(error.localizedDescription, privacy: .public)") }
                guard generation == refreshGeneration else { return }
            }
            let input = fresh
            let computed = await Task.detached(priority: .userInitiated) {
                input.map { ($0.file, $0.text, $0.tooLarge, NoteFacts(text: $0.text, url: $0.file.url)) }
            }.value
            guard generation == refreshGeneration, activeVault == vault else { return }
            for (file, text, tooLarge, facts) in computed {
                noteCache[file.url] = CachedNote(modified: file.modified, size: file.size, text: text, facts: facts, tooLarge: tooLarge)
            }
            let present = Set(result.map(\.url))
            noteCache = noteCache.filter { present.contains($0.key) }
            applyIndex()
            Task { await refreshGit() }
            updateSearchIndex(changed: computed.filter { !$0.2 && !warmed.contains($0.0.url) }.map { ($0.0, $0.1) },
                              present: Set(result.map(\.url.path)))
        } catch is CancellationError { return }
        catch { report(error) }
    }

    /// Writes changed notes to the persistent index and drops notes that no longer exist.
    private func updateSearchIndex(changed: [(VaultFile, String)], present: Set<String>) {
        guard let searchIndex else { return }
        let removed = Array((indexedPaths ?? []).subtracting(present))
        indexedPaths = (indexedPaths ?? []).subtracting(removed).union(changed.map(\.0.url.path))
        let rows = changed.map { (path: $0.0.url.path, title: $0.0.title, modified: $0.0.modified, size: $0.0.size, text: $0.1) }
        // Spotlight mirrors the same changes (tags come from the in-memory index).
        SpotlightIndexer.index(changed.map { (file: $0.0, text: $0.1, tags: tagsByFile[$0.0.url] ?? []) })
        SpotlightIndexer.remove(removed)
        Task {
            do {
                try await searchIndex.upsert(rows)
                try await searchIndex.remove(removed)
            } catch { logger.error("Search index update failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Rebuilds tags, tasks, links, and backlinks from the disk cache plus the live text of open notes.
    private func applyIndex() {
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

    // MARK: Links

    /// Resolves a link target the way Obsidian-style vaults do: relative path first, then vault path, then title.
    func resolve(_ target: String, from source: URL, in fileList: [VaultFile]? = nil) -> URL? {
        guard let root = activeVault?.url else { return nil }
        if let fileList { return LinkIndex(files: fileList, root: root).resolve(target, from: source) }
        return (linkIndex ?? LinkIndex(files: files, root: root)).resolve(target, from: source)
    }

    private func buildBacklinks() -> [URL: [Backlink]] {
        var result: [URL: [Backlink]] = [:]
        let byURL = Dictionary(uniqueKeysWithValues: files.map { ($0.url, $0) })
        for (source, links) in outgoingLinks {
            guard let file = byURL[source] else { continue }
            let lines = ProseScanner.lines(of: contents[source] ?? "")
            for link in links {
                guard let target = resolve(link.target, from: source), target != source else { continue }
                let context = lines.indices.contains(link.line - 1) ? String(lines[link.line - 1]).trimmingCharacters(in: .whitespaces) : ""
                result[target, default: []].append(Backlink(source: file, line: link.line, context: context))
            }
        }
        return result.mapValues { $0.sorted { $0.source.title.localizedStandardCompare($1.source.title) == .orderedAscending } }
    }

    /// After notes move, rewrites links that pointed at them (and relative links inside moved notes).
    /// Resolution uses the file list from before the move. Returns how many notes were changed.
    private func updateLinks(moves: [URL: URL]) async -> Int {
        guard let root = activeVault?.url, !moves.isEmpty else { return 0 }
        let before = files
        let plan = LinkUpdatePlan(moves: moves, files: before, root: root)
        let movedTitles = Set(moves.keys.map { WikiLinks.key($0.deletingPathExtension().lastPathComponent) })
        let movedNames = Set(moves.keys.map(\.lastPathComponent))
        var changed = 0
        var failures: [String] = []
        for file in before {
            let oldSource = file.url
            let newSource = moves[oldSource] ?? oldSource
            let session = sessions.first { $0.id == oldSource || $0.id == newSource }
            // Cheap filter: skip notes that cannot mention a moved note (moved notes are always checked).
            if moves[oldSource] == nil, session == nil, let cached = contents[oldSource] {
                let mentions = movedNames.contains { cached.contains($0) || cached.contains($0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0) }
                    || (cached.contains("[[") && movedTitles.contains { title in
                        WikiLinks.links(in: cached).contains { WikiLinks.key(($0.target as NSString).lastPathComponent) == title }
                    })
                if !mentions { continue }
            }
            do {
                let snapshot = session == nil ? try await fileService.read(newSource, root: root) : nil
                guard let text = session?.text ?? snapshot?.text else { continue }
                let updated = plan.updatedText(text, oldSource: oldSource)
                guard updated != text else { continue }
                if let session {
                    await session.snapshot(text, reason: "Before link update")
                    session.edit(updated)
                } else if let snapshot {
                    try await history.snapshot(text, for: newSource, reason: "Before link update")
                    _ = try await fileService.save(updated, at: newSource, root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
                }
                changed += 1
            } catch {
                failures.append(newSource.deletingPathExtension().lastPathComponent)
                logger.error("Link update skipped a note: \(error.localizedDescription, privacy: .public)")
            }
        }
        if !failures.isEmpty {
            errorMessage = String(localized: "Links could not be updated in: \(failures.joined(separator: ", ")). Those notes were left unchanged.")
        }
        return changed
    }

    private func linkToast(_ base: String, updated: Int) {
        toast = updated == 0 ? base
            : updated == 1 ? String(localized: "\(base) · links updated in 1 note")
            : String(localized: "\(base) · links updated in \(updated) notes")
    }

    /// Checks or unchecks a task in its note, in the editor if the note is open, otherwise on disk.
    func toggleTask(_ task: TaskItem) {
        if let session = sessions.first(where: { $0.id == task.url }) {
            guard !session.isReadOnly else { return }
            if let updated = TaskParser.toggle(session.text, line: task.line, expectedHash: task.lineHash) { session.edit(updated) }
            else { toast = String(localized: "That task changed. The list has been updated.") }
            return
        }
        guard let root = activeVault?.url else { return }
        Task {
            do {
                let snapshot = try await fileService.read(task.url, root: root)
                guard let updated = TaskParser.toggle(snapshot.text, line: task.line, expectedHash: task.lineHash) else {
                    errorMessage = String(localized: "That task moved. The list has been refreshed.")
                    await refresh()
                    return
                }
                _ = try await fileService.save(updated, at: task.url, root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
                contents[task.url] = updated
                indexedTasks = indexedTasks.filter { $0.url != task.url } + TaskParser.tasks(in: updated, url: task.url)
            } catch { report(error) }
        }
    }

    /// Appends to `Inbox.md` at the root of the active vault, creating it if needed. Returns true on success.
    /// Save each capture as its own note in an Inbox folder (instead of appending to one Inbox note).
    var captureAsSeparateNotes = UserDefaults.standard.bool(forKey: "captureAsSeparateNotes") {
        didSet { UserDefaults.standard.set(captureAsSeparateNotes, forKey: "captureAsSeparateNotes") }
    }

    /// Creates `Inbox/2026-11-08 1430 First words.md` holding the capture.
    private func captureAsNote(_ entry: String, asTask: Bool, folderName: String, root: URL) async -> Bool {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = root.appendingPathComponent(folderName, isDirectory: true)
        let stamp = DailyNote.name(for: .now) + " " + Date.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            .replacingOccurrences(of: ":", with: "")
        let firstWords = text.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
            .filter { !"/:\\".contains($0) }
        let name = (stamp + " " + firstWords).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let body = asTask ? "- [ ] " + text + "\n" : text + "\n"
        do {
            if !FileManager.default.fileExists(atPath: folder.path) {
                _ = try await fileService.createFolder(folderName, in: root, root: root)
            }
            var attempt = 1
            while true {
                do {
                    _ = try await fileService.create(attempt == 1 ? name : "\(name) \(attempt)", text: body, in: folder, root: root)
                    break
                } catch CocoaError.fileWriteFileExists where attempt < 50 { attempt += 1 }
            }
            toast = String(localized: "Saved to \(folderName)")
            scheduleRefresh()
            return true
        } catch {
            report(error, context: String(localized: "Your capture was not saved."))
            return false
        }
    }

    /// The vault quick capture writes to: the chosen one if it is still available, otherwise the open vault.
    var captureVault: VaultLocation? {
        vaults.first { !captureVaultPath.isEmpty && $0.url.path == captureVaultPath } ?? activeVault
    }

    func capture(_ entry: String, asTask: Bool) async -> Bool {
        guard let root = captureVault?.url, !entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let title: String
        do { title = try FileService.validName(inboxName.isEmpty ? "Inbox" : inboxName) }
        catch { report(error, context: String(localized: "Check the inbox name in Settings.")); return false }
        if captureAsSeparateNotes { return await captureAsNote(entry, asTask: asTask, folderName: title, root: root) }
        let inbox = root.appendingPathComponent(title + ".md")
        do {
            if let session = sessions.first(where: { $0.id.standardizedFileURL == inbox.standardizedFileURL }) {
                guard session.conflict == nil, !session.isReadOnly else {
                    errorMessage = String(localized: "“\(title)” has changes to resolve first. Your capture was not saved.")
                    return false
                }
                session.edit(Inbox.appending(entry, asTask: asTask, to: session.text, title: title))
                guard await session.flush() else {
                    errorMessage = String(localized: "“\(title)” could not be saved: \(session.saveProblem) Your capture is in the open note.")
                    return false
                }
            } else if FileManager.default.fileExists(atPath: inbox.path) {
                let snapshot = try await fileService.read(inbox, root: root)
                _ = try await fileService.save(Inbox.appending(entry, asTask: asTask, to: snapshot.text, title: title), at: inbox,
                                               root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
            } else {
                _ = try await fileService.create(title, text: Inbox.appending(entry, asTask: asTask, to: nil, title: title), in: root)
            }
            toast = asTask ? String(localized: "Task added to \(title)") : String(localized: "Added to \(title)")
            scheduleRefresh()
            return true
        } catch {
            report(error, context: String(localized: "Your capture was not saved."))
            return false
        }
    }

    // MARK: Find & replace

    var showFindReplace = false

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

    // MARK: Smart collections

    var collections: [SmartCollection] = {
        guard let data = UserDefaults.standard.data(forKey: "smartCollections"),
              let saved = try? JSONDecoder().decode([SmartCollection].self, from: data) else { return SmartCollection.defaults }
        return saved
    }() {
        didSet {
            if let data = try? JSONEncoder().encode(collections) { UserDefaults.standard.set(data, forKey: "smartCollections") }
        }
    }
    /// The collection whose search is showing, while the search field still holds its query.
    var activeCollection: SmartCollection? {
        collections.first { $0.query == query.trimmingCharacters(in: .whitespaces) && $0.id == selectedCollectionID }
    }
    var selectedCollectionID: UUID?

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
    private func orphanURLs() -> Set<URL> {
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

    // MARK: Properties table

    var showProperties = false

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

    // MARK: Link & asset doctor

    var showDoctor = false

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

    // MARK: Git

    private(set) var isGitRepository = false
    /// Git state per vault-relative path (modified, untracked…).
    private(set) var gitStates: [String: GitStatus.State] = [:]
    var gitName = UserDefaults.standard.string(forKey: "gitName") ?? "" {
        didSet { UserDefaults.standard.set(gitName, forKey: "gitName") }
    }
    var gitEmail = UserDefaults.standard.string(forKey: "gitEmail") ?? "" {
        didSet { UserDefaults.standard.set(gitEmail, forKey: "gitEmail") }
    }
    var gitChangeCount: Int { gitStates.count }

    func refreshGit() async {
        guard let root = activeVault?.url, !(activeVault?.isGuide ?? true) else {
            isGitRepository = false; gitStates = [:]; return
        }
        isGitRepository = await GitService.isRepository(root)
        do { gitStates = isGitRepository ? try await GitService.status(root) : [:] } catch {
            Log.git.error("git status failed: \(error.localizedDescription, privacy: .public)")
            gitStates = [:]
        }
    }

    func commitChanges() {
        guard let root = activeVault?.url, isGitRepository else { return }
        guard let message = askForName(title: String(localized: "Commit changes"),
                                       message: String(localized: "\(gitChangeCount) changed files in this vault"),
                                       initial: String(localized: "Update notes"), confirm: String(localized: "Commit")),
              !message.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task {
            _ = await flushAll()
            do {
                try await GitService.commit(root, message: message, name: gitName, email: gitEmail)
                toast = String(localized: "Committed")
            } catch { report(error) }
            await refreshGit()
        }
    }

    // MARK: On-device smart tools

    /// Off by default; turned on in Settings.
    var smartToolsEnabled = UserDefaults.standard.bool(forKey: "smartToolsEnabled") {
        didSet { UserDefaults.standard.set(smartToolsEnabled, forKey: "smartToolsEnabled") }
    }
    var smartResult: SmartTools.Result?

    func runSmartTool(_ action: SmartTools.Action) {
        guard smartToolsEnabled, let session else { return }
        let text = session.text
        let tags = self.tags
        Task { smartResult = await SmartTools.run(action, text: text, vaultTags: tags) }
    }

    // MARK: Smart drop

    /// Turns dropped items into notes in the folder being viewed: Markdown/text files are copied in,
    /// images and PDFs go to assets/ with a note that shows or links them, web links become link notes.
    func importDropped(_ urls: [URL]) {
        guard let root = activeVault?.url, let folder = currentFolderURL else { return }
        Task {
            var created = 0
            for url in urls {
                do {
                    let ext = url.pathExtension.lowercased()
                    if url.isFileURL {
                        let name = url.deletingPathExtension().lastPathComponent
                        if ["md", "markdown", "txt", "text"].contains(ext) {
                            let data = try Data(contentsOf: url)
                            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                            _ = try await fileService.create(name, text: text, in: folder, root: root)
                        } else if ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "pdf", "tif", "tiff"].contains(ext) {
                            let note = folder.appendingPathComponent(name + ".md")
                            let path = try await fileService.saveAsset(try Data(contentsOf: url), name: name, fileExtension: ext,
                                                                       beside: note, root: root)
                            let body = ext == "pdf" ? "# \(name)\n\n[\(url.lastPathComponent)](\(path))\n" : "# \(name)\n\n![\(name)](\(path))\n"
                            _ = try await fileService.create(name, text: body, in: folder, root: root)
                        } else { continue }
                    } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                        let last = url.deletingPathExtension().lastPathComponent
                        let title = ((url.host() ?? "Link") + (last.isEmpty || last == "/" ? "" : " " + last))
                            .replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: ":", with: " ")
                        let body = "# \(title)\n\n<\(url.absoluteString)>\n\nSaved \(DailyNote.name(for: .now)).\n"
                        _ = try await fileService.create(title, text: body, in: folder, root: root)
                    } else { continue }
                    created += 1
                } catch {
                    report(error, context: String(localized: "“\(url.lastPathComponent)” could not be added."))
                }
            }
            if created > 0 {
                toast = created == 1 ? String(localized: "Added 1 note") : String(localized: "Added \(created) notes")
                await refresh()
            }
        }
    }

    // MARK: Graph and mentions

    var showGraph = false

    /// Notes and resolved links for the graph. With `center`, only notes within `depth` links of it (either direction).
    func graph(center: URL?, depth: Int) -> (nodes: [VaultFile], edges: [(Int, Int)]) {
        var adjacency: [URL: Set<URL>] = [:]
        for (source, links) in outgoingLinks {
            for link in links {
                guard let target = resolve(link.target, from: source), target != source else { continue }
                adjacency[source, default: []].insert(target)
                adjacency[target, default: []].insert(source)
            }
        }
        var included = Set(files.map(\.url))
        if let center {
            var frontier: Set<URL> = [center]
            included = [center]
            for _ in 0..<max(1, depth) {
                frontier = Set(frontier.flatMap { adjacency[$0] ?? [] }).subtracting(included)
                included.formUnion(frontier)
            }
        }
        let nodes = files.filter { included.contains($0.url) }
        let index = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($0.element.url, $0.offset) })
        var edges: [(Int, Int)] = []
        var seen = Set<String>()
        for (source, targets) in adjacency {
            guard let a = index[source] else { continue }
            for target in targets {
                guard let b = index[target], a < b, seen.insert("\(a)-\(b)").inserted else { continue }
                edges.append((a, b))
            }
        }
        return (nodes, edges)
    }

    /// Notes that mention `url`'s title in plain text without linking to it.
    func unlinkedMentions(of url: URL) async -> [(file: VaultFile, mention: MentionFinder.Mention)] {
        let title = url.deletingPathExtension().lastPathComponent
        let linking = Set((backlinks[url] ?? []).map(\.source.url))
        var texts = contents
        for session in sessions { texts[session.id] = session.text }
        let candidates = files.filter { $0.url != url && !linking.contains($0.url) }.compactMap { file in texts[file.url].map { (file, $0) } }
        return await Task.detached(priority: .utility) {
            candidates.flatMap { file, text in MentionFinder.mentions(of: title, in: text).prefix(5).map { (file, $0) } }
        }.value
    }

    /// Turns one plain mention into a wiki link (a version of the note is saved first).
    func link(_ mention: MentionFinder.Mention, in file: VaultFile, to title: String) async {
        guard let root = activeVault?.url else { return }
        do {
            if let session = sessions.first(where: { $0.id == file.url }) {
                await session.snapshot(session.text, reason: "Before link update")
                session.edit(MentionFinder.linking(mention, to: title, in: session.text))
            } else {
                let snapshot = try await fileService.read(file.url, root: root)
                // The mention must still be where it was found.
                guard NSMaxRange(mention.range) <= (snapshot.text as NSString).length,
                      (snapshot.text as NSString).substring(with: mention.range).lowercased() == title.lowercased()
                        || (snapshot.text as NSString).substring(with: mention.range).compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                else { toast = String(localized: "That note changed. Try again."); return }
                try await history.snapshot(snapshot.text, for: file.url, reason: "Before link update")
                _ = try await fileService.save(MentionFinder.linking(mention, to: title, in: snapshot.text), at: file.url,
                                               root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
                scheduleRefresh()
            }
            toast = String(localized: "Linked in \(file.title)")
        } catch { report(error) }
    }

    /// Handles a link clicked in the preview.
    func followLink(_ url: URL, from source: URL) {
        if url.scheme == "vault-copy", let session = sessions.first(where: { $0.id == source }) {
            let parts = url.absoluteString.dropFirst("vault-copy:".count).split(separator: "-")
            guard parts.count == 2, let kind = BlockExtractor.Kind(rawValue: String(parts[0])), let index = Int(parts[1]),
                  let text = BlockExtractor.source(of: kind, index: index, in: session.text) else { NSSound.beep(); return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            switch kind {
            case .code: toast = String(localized: "Code copied")
            case .table: toast = String(localized: "Table copied")
            case .section: toast = String(localized: "Section copied")
            }
            return
        }
        if url.scheme == "vault-task", let session = sessions.first(where: { $0.id == source }) {
            let parts = url.absoluteString.dropFirst("vault-task:".count).split(separator: "-", maxSplits: 1)
            guard let line = parts.first.flatMap({ Int($0) }), !session.isReadOnly else { return }
            let hash = parts.count > 1 ? String(parts[1]) : nil
            if let updated = TaskParser.toggle(session.text, line: line, expectedHash: hash) { session.edit(updated) }
            else { toast = String(localized: "The note changed. Click the checkbox again.") }
            return
        }
        if url.scheme == "vault-tag" {
            let raw = String(url.absoluteString.dropFirst("vault-tag:".count))
            tagFilter = raw.removingPercentEncoding ?? raw
            folderFilter = nil
            section = .all
            return
        }
        guard url.scheme == WikiLinks.scheme else { return }
        let raw = String(url.absoluteString.dropFirst(WikiLinks.scheme.count + 1))
        let target = raw.removingPercentEncoding ?? raw
        if let destination = resolve(target, from: source) {
            Task { await open(destination) }
            return
        }
        let name = (WikiLinks.stripAnchor(target) as NSString).lastPathComponent
        let title = name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(title)” doesn’t exist yet")
        alert.informativeText = String(localized: "Create it next to this note?")
        alert.addButton(withTitle: String(localized: "Create Note"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, let root = activeVault?.url else { return }
        Task {
            do {
                let created = try await fileService.create(title, text: "# \(title)\n\n", in: source.deletingLastPathComponent(), root: root)
                await refresh()
                await open(created)
            } catch { report(error) }
        }
    }

    /// Opens a note and scrolls editor and preview to a source line.
    func open(_ url: URL, line: Int) async {
        await open(url)
        sessions.first { $0.id == url }?.reveal(line: line)
    }

    func open(_ url: URL) async { await open(url, select: true) }

    func open(_ url: URL, select: Bool) async {
        if sessions.contains(where: { $0.id == url }) { if select { selectedURL = url }; return }
        guard let vault = vaults.first(where: { url.path.hasPrefix($0.url.path + "/") }) else { return }
        do {
            let snapshot = try await fileService.read(url, root: vault.url)
            let session = DocumentSession(url: url, root: vault.url, snapshot: snapshot, files: fileService, recovery: recovery, history: history)
            session.defaultDirection = defaultDirection
            session.isWriteProtected = !FileManager.default.isWritableFile(atPath: url.path)
                || !FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
            session.defaultGoal = defaultNoteGoal
            session.onWordsWritten = { [weak self] in self?.recordWords($0) }
            session.setNoteKeys(noteKeys)
            session.onTextChange = { [weak self] in self?.scheduleLiveIndex($0) }
            session.configure(options: renderOptions)
            await session.recoverIfNeeded()
            if let saved = (UserDefaults.standard.dictionary(forKey: "tabModes") as? [String: String])?[url.path],
               let mode = WorkspaceMode(rawValue: saved) { session.mode = mode }
            sessions.append(session)
            persistWorkspace()
            if select { selectedURL = url }
            UserDefaults.standard.set(url.path, forKey: "lastNote")
            let item = record(url)
            item.lastOpened = .now
            recent.insert(url.path)
            try container?.mainContext.save()
        } catch { report(error) }
    }

    func close(_ session: DocumentSession) async {
        if secondaryURL == session.id { secondaryURL = nil }
        guard await session.flush() else { errorMessage = String(localized: "Resolve this note’s save issue before closing it."); return }
        sessions.removeAll { $0.id == session.id }
        persistWorkspace()
        if selectedURL == session.id { selectedURL = sessions.last?.id }
    }

    /// Searches notes with filters (`tag:`, `path:`, `modified:`, `has:`, `title:`, `"phrase"`, `-word`).
    func search() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, activeVault != nil else { searchHits = nil; isSearching = false; return }
        let parsed = SearchQuery.parse(text)
        // Open notes are searched with their unsaved text.
        var texts = contents
        for session in sessions { texts[session.id] = session.text }
        let documents = files.map {
            SearchDocument(url: $0.url, title: $0.title, relativePath: $0.relativePath, text: texts[$0.url] ?? "",
                           tags: tagsByFile[$0.url] ?? [], modified: $0.modified)
        }
        let index = files.count > Self.indexedSearchThreshold ? searchIndex : nil
        let open = Set(sessions.map(\.id))
        isSearching = true
        searchTask = Task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            var candidates = documents
            if let index, let paths = try? await index.candidates(for: parsed) {
                let set = Set(paths)
                candidates = documents.filter { set.contains($0.url.path) || open.contains($0.url) }
            }
            // Flags only the library knows: is:orphan and is:favorite.
            if parsed.has.contains("orphan") {
                let orphans = orphanURLs()
                candidates = candidates.filter { orphans.contains($0.url) }
            }
            if parsed.has.contains("favorite") || parsed.has.contains("favourite") || parsed.has.contains("starred") {
                let starred = favorites
                candidates = candidates.filter { starred.contains($0.url.path) }
            }
            let pool = candidates
            let hits = await Task.detached(priority: .userInitiated) { SearchEngine.search(parsed, in: pool) }.value
            guard !Task.isCancelled else { return }
            searchHits = Dictionary(uniqueKeysWithValues: hits.enumerated().map { ($0.element.url, (rank: $0.offset, hit: $0.element)) })
            isSearching = false
        }
    }

    private func record(_ url: URL) -> NoteMetadata {
        if let existing = metadata[url.path] { return existing }
        let new = NoteMetadata(path: url.path)
        metadata[url.path] = new
        container?.mainContext.insert(new)
        return new
    }

    func setLabel(_ label: LabelColor?, for url: URL) {
        let item = record(url)
        item.color = label?.rawValue ?? ""
        labels[url.path] = label
        FinderTags.apply(label, to: url)
        do { try container?.mainContext.save() } catch { report(error) }
    }

    /// Places `moved` notes just before `target` in the custom order (switching to it if needed).
    func arrange(_ moved: [URL], before target: URL) {
        if sortOrder != .custom { sortOrder = .custom }
        var order = visibleFiles.map(\.url).filter { !moved.contains($0) }
        let index = order.firstIndex(of: target) ?? order.endIndex
        order.insert(contentsOf: moved.filter { url in files.contains { $0.url == url } }, at: index)
        for (position, url) in order.enumerated() {
            record(url).sortIndex = Double(position)
            customOrder[url.path] = Double(position)
        }
        do { try container?.mainContext.save() } catch { report(error) }
    }

    /// Keeps per-note state (labels, custom order) attached when a note's path changes.
    private func movePathState(from old: String, to new: String) {
        if let label = labels.removeValue(forKey: old) { labels[new] = label }
        if let index = customOrder.removeValue(forKey: old) { customOrder[new] = index }
    }

    func toggleFavorite(_ url: URL) {
        let item = record(url)
        item.favorite.toggle()
        if item.favorite { favorites.insert(url.path) } else { favorites.remove(url.path) }
        do { try container?.mainContext.save() } catch { report(error) }
    }

    func promptForNote(template: String = "# {{title}}\n\n", in folderPath: String? = nil, suggestedName: String? = nil) {
        guard let root = activeVault?.url else { return }
        let directory = folderPath.map { root.appendingPathComponent($0, isDirectory: true) } ?? currentFolderURL ?? root
        let place = directory == root ? (activeVault?.name ?? "") : directory.lastPathComponent
        guard let name = askForName(title: String(localized: "A new thought"),
                                    message: String(localized: "Give your note a name. It will be saved in “\(place)”."),
                                    initial: suggestedName ?? String(localized: "Untitled"),
                                    confirm: String(localized: "Create Note")) else { return }
        let content = TemplateEngine.expand(template, title: name, clipboard: NSPasteboard.general.string(forType: .string) ?? "")
        Task {
            do {
                let url = try await fileService.create(name, text: content, in: directory, root: root)
                await refresh()
                await open(url)
                session?.mode = .split
            } catch { report(error) }
        }
    }

    /// Starts a new note from a note in the templates folder.
    func newNote(fromTemplate file: VaultFile) {
        Task {
            guard let root = activeVault?.url else { return }
            do {
                let text = try await fileService.read(file.url, root: root).text
                promptForNote(template: text)
            } catch { report(error) }
        }
    }

    /// Creates the templates folder with a starter template, then shows it.
    func createTemplatesFolder() {
        guard let root = activeVault?.url else { return }
        Task {
            do {
                let name = try FileService.validName(templatesFolder.isEmpty ? "Templates" : templatesFolder)
                let folder = root.appendingPathComponent(name, isDirectory: true)
                if !FileManager.default.fileExists(atPath: folder.path) {
                    _ = try await fileService.createFolder(name, in: root, root: root)
                }
                let sample = "# {{title}}\n\nCreated {{date}} at {{time}}\n\n## Notes\n\n"
                let url = try await fileService.create("Example template", text: sample, in: folder, root: root)
                await refresh()
                folderFilter = name
                section = .all
                await open(url)
            } catch { report(error) }
        }
    }

    /// Opens today's note in the daily folder, creating it (from Templates/Daily.md if present) when missing.
    func openDailyNote(for date: Date = .now) {
        guard let root = activeVault?.url else { return }
        Task {
            do {
                let folderName = try FileService.validName(dailyFolder.isEmpty ? "Daily" : dailyFolder)
                let folder = root.appendingPathComponent(folderName, isDirectory: true)
                let name = DailyNote.name(for: date)
                let url = folder.appendingPathComponent(name + ".md")
                if !FileManager.default.fileExists(atPath: url.path) {
                    if !FileManager.default.fileExists(atPath: folder.path) {
                        _ = try await fileService.createFolder(folderName, in: root, root: root)
                    }
                    var template = DailyNote.defaultTemplate
                    if let custom = templates.first(where: { WikiLinks.key($0.title) == WikiLinks.key("Daily") }) {
                        template = try await fileService.read(custom.url, root: root).text
                    }
                    _ = try await fileService.create(name, text: TemplateEngine.expand(template, title: name), in: folder, root: root)
                    await refresh()
                }
                await open(url)
            } catch { report(error, context: String(localized: "Today’s note could not be opened.")) }
        }
    }

    /// Shows a small modal name prompt; returns nil on cancel.
    func askForName(title: String, message: String = "", initial: String, confirm: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 26)
        field.baseWritingDirection = .natural
        alert.accessoryView = field
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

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
    private func prepareForFileChange(_ url: URL) async -> Bool {
        guard let session = sessions.first(where: { $0.id == url }) else { return true }
        session.isLocked = true
        if await session.flush() { return true }
        session.isLocked = false
        return false
    }

    /// Drops a note's recovery copy after it was saved and moved; failure only leaves a stale copy behind.
    private func clearRecovery(_ url: URL) async {
        do { try await recovery.clear(url) } catch {
            Log.files.error("Recovery copy not cleared: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func unlock(_ url: URL) { sessions.first { $0.id == url }?.isLocked = false }

    /// Saves and closes every open note inside `folder`. Returns nil if one could not be saved.
    private func closeSessions(inside folder: URL) async -> [URL]? {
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
                for file in files where file.url.standardizedFileURL.path.hasPrefix(oldPrefix) {
                    let moved = URL(fileURLWithPath: newPrefix + file.url.standardizedFileURL.path.dropFirst(oldPrefix.count))
                    await clearRecovery(file.url)
                    do { try await history.move(from: file.url, to: moved) }
                    catch { logger.error("History not moved: \(error.localizedDescription, privacy: .public)") }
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
                undoTrash = (location, folder, root)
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
                undoTrash = (location, url, root)
                sessions.removeAll { $0.id == url }
                if selectedURL == url { selectedURL = sessions.last?.id }
                toast = String(localized: "Note moved to Trash")
                await refresh()
            } catch { unlock(url); report(error) }
        }
    }

    func restoreTrash() {
        guard let (trashed, original, root) = undoTrash else { return }
        Task {
            do {
                try await fileService.restore(trashed, to: original, root: root)
                undoTrash = nil
                toast = nil
                await refresh()
                if !original.hasDirectoryPath { await open(original) }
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
    private func exportRendering(text: String, direction: TextDirection) -> RenderedDocument {
        var options = renderOptions
        options.theme = .paper
        options.fontSize = 16
        options.contentWidth = 900
        options.scripts = true
        return MarkdownRenderer.render(text, direction: direction, options: options, noteKeys: noteKeys)
    }

    private func askForExportURL(title: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = title + "." + (type.preferredFilenameExtension ?? "")
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Writes one note in `format`. `text` is the note's current (possibly unsaved) text.
    private func write(_ format: ExportFormat, text: String, direction: TextDirection, note: URL, root: URL, to url: URL) async throws {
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
                try await write(format, text: text, direction: direction, note: note, root: root, to: url)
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
            do { try await NoteExporter.print(html: html, assets: assets, over: NSApp.keyWindow) }
            catch { report(error) }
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
                    if let open = sessions.first(where: { $0.id == note.url }) { text = open.text }
                    else { text = try await fileService.read(note.url, root: root).text }
                    try await write(format, text: text, direction: DocumentSession.resolveDirection(text, default: defaultDirection), note: note.url, root: root, to: target)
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

    // MARK: Tabs and panes

    /// Pinned tabs stay first and are not closed by Close Note.
    private(set) var pinnedTabs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "pinnedTabs") ?? [])
    /// The note shown in the second pane, beside the selected one.
    var secondaryURL: URL? { didSet { persistWorkspace() } }
    var secondarySession: DocumentSession? {
        guard let secondaryURL, secondaryURL != selectedURL else { return nil }
        return sessions.first { $0.id == secondaryURL }
    }
    /// Tabs in display order: pinned first.
    var orderedSessions: [DocumentSession] {
        sessions.filter { pinnedTabs.contains($0.id.path) } + sessions.filter { !pinnedTabs.contains($0.id.path) }
    }

    func togglePin(_ session: DocumentSession) {
        if pinnedTabs.remove(session.id.path) == nil { pinnedTabs.insert(session.id.path) }
        persistWorkspace()
    }

    func openInSecondPane(_ url: URL) {
        Task {
            await open(url, select: false)
            secondaryURL = url
        }
    }

    func closeOtherTabs(keeping session: DocumentSession) {
        Task {
            for other in sessions where other.id != session.id && !pinnedTabs.contains(other.id.path) { await close(other) }
        }
    }

    func persistWorkspace() {
        UserDefaults.standard.set(sessions.map { $0.id.path }, forKey: "openTabs")
        UserDefaults.standard.set(Array(pinnedTabs), forKey: "pinnedTabs")
        UserDefaults.standard.set(secondaryURL?.path, forKey: "secondaryNote")
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: sessions.map { ($0.id.path, $0.mode.rawValue) }), forKey: "tabModes")
        UserDefaults.standard.set(theme.rawValue, forKey: "theme")
        UserDefaults.standard.set(fontSize, forKey: "fontSize")
    }

    func move(_ url: URL) {
        guard let root = activeVault?.url else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Move note to folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = root
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        move(url, to: directory, root: root)
    }

    func move(_ url: URL, to directory: URL, root: URL) {
        Task {
            guard await prepareForFileChange(url) else { return }
            do {
                let destination = try await fileService.move(url, to: directory, root: root)
                guard destination != url else { unlock(url); return }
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
                persistWorkspace()
                linkToast(String(localized: "Note moved"), updated: updated)
            } catch { unlock(url); report(error) }
        }
    }

    func report(_ error: Error, context: String = "") {
        logger.error("\(error.localizedDescription, privacy: .public)")
        errorMessage = context.isEmpty ? error.localizedDescription : context + "\n" + error.localizedDescription
    }
}
