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
    var labels: [String: LabelColor] = [:]
    /// Custom sort position per note path.
    var customOrder: [String: Double] = [:]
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
    var writingLog: [String: Int] = UserDefaults.standard.dictionary(forKey: "writingLog") as? [String: Int] ?? [:]

    /// Distraction-free reading: the preview alone, without library or toolbars.
    var readerMode = false {
        didSet {
            if readerMode { focusMode = false }
            applyRenderOptions()
        }
    }
    var favorites: Set<String> = []
    /// Folder trees of vaults other than the open one, keyed by vault folder (loaded when expanded).
    var otherVaultFolders: [URL: [FolderNode]] = [:]
    var recent: Set<String> = []
    var tagsByFile: [URL: [String]] = [:]
    var taskFiles: Set<URL> = []
    var indexedTasks: [TaskItem] = []
    /// Ranked search results keyed by note; nil when not searching.
    var searchHits: [URL: (rank: Int, hit: SearchHit)]?
    /// Notes that link to each note, built from `[[wiki]]` and relative `.md` links.
    var backlinks: [URL: [Backlink]] = [:]
    var outgoingLinks: [URL: [NoteLink]] = [:]
    /// `WikiLinks.key` of every note title and vault-relative path, used to mark missing links.
    var noteKeys: Set<String> = []
    @ObservationIgnored var contents: [URL: String] = [:]
    @ObservationIgnored var noteCache: [URL: CachedNote] = [:]
    @ObservationIgnored var liveFacts: [URL: (text: String, facts: NoteFacts)] = [:]
    @ObservationIgnored var liveIndexTask: Task<Void, Never>?
    @ObservationIgnored var refreshGeneration = 0
    @ObservationIgnored var linkIndex: LinkIndex?
    /// Persistent full-text index of the active vault (nil if it could not be opened; everything still works).
    @ObservationIgnored var searchIndex: SearchIndexStore?
    @ObservationIgnored var indexedPaths: Set<String>?
    /// Vaults larger than this use the index to narrow search candidates; smaller ones scan every note,
    /// which also matches inside words.
    static let indexedSearchThreshold = 2_000
    /// Notes over the indexing size limit in the active vault.
    var largeFiles: [URL] = []
    var tagFilter: String?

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
    var isExporting = false
    @ObservationIgnored var container: ModelContainer?
    @ObservationIgnored var watcher: VaultWatcher?
    @ObservationIgnored var refreshTask: Task<Void, Never>?
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var metadata: [String: NoteMetadata] = [:]
    @ObservationIgnored var started = false
    @ObservationIgnored var accessedURLs: [URL] = []
    @ObservationIgnored var undoTrash: TrashedItem?
    @ObservationIgnored let logger = Logger(subsystem: "MarkVault", category: "Library")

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

    /// Notes larger than this are listed and can be opened, but are not indexed for search, tags, links, or tasks.
    static let maxIndexedBytes = 8_000_000

    /// Appends to `Inbox.md` at the root of the active vault, creating it if needed. Returns true on success.
    /// Save each capture as its own note in an Inbox folder (instead of appending to one Inbox note).
    var captureAsSeparateNotes = UserDefaults.standard.bool(forKey: "captureAsSeparateNotes") {
        didSet { UserDefaults.standard.set(captureAsSeparateNotes, forKey: "captureAsSeparateNotes") }
    }

    // MARK: Find & replace

    var showFindReplace = false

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
    var selectedCollectionID: UUID?

    // MARK: Properties table

    var showProperties = false
    /// The Slides & Speaker Notes editor for the open note.
    var showSpeakerNotes = false

    // MARK: Link & asset doctor

    var showDoctor = false

    // MARK: Git

    var isGitRepository = false
    /// Git state per vault-relative path (modified, untracked…).
    var gitStates: [String: GitStatus.State] = [:]
    var gitName = UserDefaults.standard.string(forKey: "gitName") ?? "" {
        didSet { UserDefaults.standard.set(gitName, forKey: "gitName") }
    }
    var gitEmail = UserDefaults.standard.string(forKey: "gitEmail") ?? "" {
        didSet { UserDefaults.standard.set(gitEmail, forKey: "gitEmail") }
    }

    // MARK: On-device smart tools

    /// Off by default; turned on in Settings.
    var smartToolsEnabled = UserDefaults.standard.bool(forKey: "smartToolsEnabled") {
        didSet { UserDefaults.standard.set(smartToolsEnabled, forKey: "smartToolsEnabled") }
    }
    var smartResult: SmartTools.Result?

    // MARK: Graph and mentions

    var showGraph = false

    // MARK: Tabs and panes

    /// Pinned tabs stay first and are not closed by Close Note.
    var pinnedTabs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "pinnedTabs") ?? [])
    /// The note shown in the second pane, beside the selected one.
    var secondaryURL: URL? { didSet { persistWorkspace() } }

}
