import Foundation
import Observation
import MarkVaultCore

@MainActor @Observable
final class DocumentSession: Identifiable {
    let id: URL
    let root: URL
    var title: String { id.deletingPathExtension().lastPathComponent }
    private(set) var text: String
    private(set) var base: Data
    private(set) var savedText: String
    private(set) var rendered: RenderedDocument?
    var direction: TextDirection
    var conflict: FileSnapshot?
    var errorMessage: String?
    var isSaving = false
    var recovered = false
    var selectedHeading: String?
    /// Latest request to scroll editor and preview to a source line (outline, search results, backlinks).
    var lineRequest: LineRequest?
    /// Fractional source line at the top of the editor viewport (1-based); -1 means scrolled to the end.
    var editorTopLine: Double = 1
    /// Set when the user scrolls the preview in Split mode, so the editor can follow.
    var previewScroll: ScrollRequest?
    var mode: WorkspaceMode = .preview
    var isDirty: Bool { text != savedText }
    /// Set while the note's file is being renamed or moved, so no keystroke goes to the old path.
    var isReadOnly = false
    var words: Int { WritingStats.words(in: text) }
    /// Word goal from the note's `goal:` front matter, or the app default (0 = none).
    var defaultGoal = 0
    var goal: Int? { WritingStats.goal(in: text) ?? (defaultGoal > 0 ? defaultGoal : nil) }
    /// Reports words added by typing (never negative), for daily totals and streaks.
    @ObservationIgnored var onWordsWritten: ((Int) -> Void)?
    @ObservationIgnored private var lastWordCount: Int?
    var readingMinutes: Int { max(1, words / 220) }
    @ObservationIgnored private let files: FileService
    @ObservationIgnored private let recovery: RecoveryService
    @ObservationIgnored let history: HistoryService
    /// Called after the text changes so the library can re-index this note.
    @ObservationIgnored var onTextChange: ((DocumentSession) -> Void)?
    /// Bumps when a version is written so the history window can reload.
    var historyRevision = 0
    @ObservationIgnored private var hadBOM: Bool
    @ObservationIgnored var nativeEditor: VaultTextView?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var options = RenderOptions()
    @ObservationIgnored private var noteKeys: Set<String>?

    init(url: URL, root: URL, snapshot: FileSnapshot, files: FileService, recovery: RecoveryService, history: HistoryService) {
        id = url
        self.root = root
        text = snapshot.text
        savedText = snapshot.text
        base = snapshot.data
        hadBOM = snapshot.hadBOM
        direction = Self.resolveDirection(snapshot.text, default: .auto)
        self.files = files
        self.recovery = recovery
        self.history = history
        scheduleRender()
        lastWordCount = (snapshot.text as NSString).length < 1_000_000 ? WritingStats.words(in: snapshot.text) : nil
    }

    func edit(_ value: String) {
        guard value != text else { return }
        text = value
        revision += 1
        direction = Self.resolveDirection(value, default: defaultDirection)
        scheduleRender()
        onTextChange?(self)
        // Track words written (skipped for very large notes to keep typing instant).
        if (value as NSString).length < 1_000_000 {
            let count = WritingStats.words(in: value)
            if let last = lastWordCount, count > last { onWordsWritten?(count - last) }
            lastWordCount = count
        }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(150))
                // A save may have finished during the pause; writing then would leave a stale entry behind.
                if isDirty { try await recovery.write(RecoveryEntry(url: id, text: text, base: base)) }
                try await Task.sleep(for: .milliseconds(550))
                await save()
            } catch is CancellationError {
                return
            } catch {
                errorMessage = String(localized: "Recovery could not be written: \(error.localizedDescription)")
            }
        }
    }

    /// Direction for notes without `dir:` in their front matter (Settings ▸ Default direction).
    var defaultDirection: TextDirection = .auto {
        didSet {
            guard defaultDirection != oldValue else { return }
            direction = Self.resolveDirection(text, default: defaultDirection)
            scheduleRender()
        }
    }

    static func resolveDirection(_ text: String, default fallback: TextDirection) -> TextDirection {
        let matter = FrontMatter(text)
        return matter.fields["dir"] == nil ? fallback : matter.direction
    }

    func setDirection(_ value: TextDirection) {
        edit(FrontMatter.settingDirection(value, in: text))
    }

    func configure(options: RenderOptions) {
        guard options != self.options else { return }
        self.options = options
        scheduleRender()
    }

    func reveal(line: Int) { lineRequest = LineRequest(line: line) }

    func setNoteKeys(_ keys: Set<String>) {
        guard keys != noteKeys else { return }
        noteKeys = keys
        scheduleRender()
    }

    private func scheduleRender() {
        renderTask?.cancel()
        let source = text
        let direction = direction
        let options = options
        let keys = noteKeys
        renderTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let result = await Task.detached(priority: .userInitiated) {
                MarkdownRenderer.render(source, direction: direction, options: options, noteKeys: keys)
            }.value
            guard !Task.isCancelled, let self, self.text == source else { return }
            rendered = result
        }
    }

    func recoverIfNeeded() async {
        do {
            guard let entry = try await recovery.read(id) else { return }
            // Ignore entries that hold nothing unsaved: same as the text they were based on, or as the file now.
            let entryBase = entry.base.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(entry.base.dropFirst(3)) : entry.base
            if entry.text == text || entry.text == String(data: entryBase, encoding: .utf8) {
                try await recovery.clear(id)
                return
            }
            recovered = true
            text = entry.text
            direction = Self.resolveDirection(text, default: defaultDirection)
            if entry.base != base {
                conflict = try await files.read(id, root: root)
            }
            scheduleRender()
        } catch { errorMessage = error.localizedDescription }
    }

    func save() async {
        guard isDirty, !isSaving, conflict == nil else { return }
        isSaving = true
        let source = text
        var succeeded = false
        do {
            try await recovery.write(RecoveryEntry(url: id, text: source, base: base))
            // Keep the version being replaced, at most every 5 minutes while writing.
            await snapshot(savedText, reason: "Autosave", minimumInterval: 300)
            let data = try await files.save(source, at: id, root: root, expected: base, hadBOM: hadBOM)
            base = data
            savedText = source
            recovered = false
            succeeded = true
            // Clear only when nothing newer is pending; typing during the save keeps its own entry.
            if !isDirty { try await recovery.clear(id) }
        } catch VaultError.conflict {
            do { conflict = try await files.read(id, root: root) }
            catch { errorMessage = error.localizedDescription }
        } catch { errorMessage = error.localizedDescription }
        isSaving = false
        // Text typed during the save is saved right away (an older, unrelated error no longer blocks this).
        if succeeded, isDirty, conflict == nil { await save() }
    }

    /// Writes a version; failures are shown but never block saving.
    func snapshot(_ value: String, reason: String, minimumInterval: TimeInterval = 0) async {
        do {
            if try await history.snapshot(value, for: id, reason: reason, minimumInterval: minimumInterval) {
                historyRevision += 1
            }
        } catch { errorMessage = String(localized: "Version history could not be saved: \(error.localizedDescription)") }
    }

    func saveVersion() async { await snapshot(text, reason: "Saved version") }

    /// Replaces the text with an older version; the current text is kept as a version first.
    func restore(_ value: String) async {
        await snapshot(text, reason: "Before restore")
        edit(value)
    }

    func checkExternalChanges() async {
        guard !isSaving else { return }
        let capturedRevision = revision
        do {
            let snapshot = try await files.read(id, root: root)
            guard !isSaving, capturedRevision == revision, snapshot.data != base else { return }
            if isDirty {
                conflict = snapshot
                try await recovery.write(RecoveryEntry(url: id, text: text, base: base))
            } else {
                base = snapshot.data
                hadBOM = snapshot.hadBOM
                savedText = snapshot.text
                text = snapshot.text
                direction = Self.resolveDirection(text, default: defaultDirection)
                revision += 1
                scheduleRender()
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func resolveConflict(keepMine: Bool) async {
        guard let external = conflict else { return }
        do {
            // Preserve the displaced version before resolving either direction.
            await snapshot(keepMine ? external.text : text, reason: keepMine ? "Replaced disk version" : "Before using disk version")
            let archive = id.appendingPathExtension("conflict-\(UUID().uuidString)")
            try await recovery.write(RecoveryEntry(url: archive, text: keepMine ? external.text : text, base: base))
            base = external.data
            hadBOM = external.hadBOM
            savedText = external.text
            conflict = nil
            errorMessage = nil
            if keepMine {
                await save()
            } else {
                text = external.text
                direction = Self.resolveDirection(text, default: defaultDirection)
                revision += 1
                scheduleRender()
                try await recovery.clear(id)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    /// Why this note cannot be saved right now, for the quit dialog.
    var saveProblem: String {
        if conflict != nil { return String(localized: "It changed on disk while you were editing.") }
        return errorMessage ?? String(localized: "It could not be saved.")
    }

    /// Writes the current text to recovery storage so it is restored on next launch. Returns false if that fails.
    func preserveForRecovery() async -> Bool {
        do {
            try await recovery.write(RecoveryEntry(url: id, text: text, base: base))
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func flush() async -> Bool {
        saveTask?.cancel()
        while isSaving {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        await save()
        return !isDirty && conflict == nil
    }
}
