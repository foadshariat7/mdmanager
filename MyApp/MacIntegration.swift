import AppKit
import CoreSpotlight
import UniformTypeIdentifiers
import AppIntents
import OSLog
import MarkVaultCore

/// Spotlight: notes appear in system search; choosing one opens it in MarkVault.
enum SpotlightIndexer {
    static let domain = "com.markvault.notes"
    private static let logger = Logger(subsystem: "MarkVault", category: "Spotlight")

    static func index(_ notes: [SpotlightNote]) {
        guard !notes.isEmpty else { return }
        let items = notes.map { note -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: UTType(filenameExtension: "md") ?? .plainText)
            attributes.title = note.file.title
            let body = FrontMatter(note.text).body
            attributes.contentDescription = String(body.prefix(300))
            attributes.textContent = String(body.prefix(20_000))
            attributes.keywords = note.tags
            attributes.contentModificationDate = note.file.modified
            attributes.contentURL = note.file.url
            return CSSearchableItem(uniqueIdentifier: note.file.url.path, domainIdentifier: domain, attributeSet: attributes)
        }
        CSSearchableIndex.default().indexSearchableItems(items) { error in
            if let error { logger.error("Spotlight indexing failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    static func remove(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: paths) { _ in }
    }
}

/// Finder colour tags mirror MarkVault labels (other Finder tags on the file are kept).
enum FinderTags {
    private static let names: [LabelColor: String] = [.red: "Red", .orange: "Orange", .yellow: "Yellow", .green: "Green",
                                                      .blue: "Blue", .purple: "Purple", .gray: "Gray"]

    static func apply(_ label: LabelColor?, to url: URL) {
        let current = (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
        var tags = current.filter { !names.values.contains($0) }
        if let label, let name = names[label] { tags.append(name) }
        do {
            try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
        } catch {
            Logger(subsystem: "MarkVault", category: "Tags").error("Finder tag not set: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// The Services menu: send selected text from any app to MarkVault.
@MainActor
final class ServicesProvider: NSObject {
    weak var store: LibraryStore?

    @objc func newNoteFromSelection(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pasteboard.string(forType: .string), let store else { return }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Untitled"
        let title = String(firstLine.prefix(60)).filter { !"/:\\".contains($0) }.trimmingCharacters(in: .whitespaces)
        NSApp.activate()
        store.promptForNote(template: "# {{title}}\n\n" + text.replacingOccurrences(of: "{{", with: "{ {") + "\n",
                            suggestedName: title.isEmpty ? "Untitled" : title)
    }

    @objc func addSelectionToInbox(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pasteboard.string(forType: .string), let store else { return }
        Task { _ = await store.capture(text, asTask: false) }
    }
}

// MARK: Shortcuts (App Intents)

/// Lets App Intents reach the running library.
@MainActor
enum IntentBridge {
    static weak var store: LibraryStore?
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case notReady, failed
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "MarkVault has no vault open yet."
        case .failed: "MarkVault could not complete that."
        }
    }
}

struct AddToInboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to MarkVault Inbox"
    static let description = IntentDescription("Appends text (or a task) to the Inbox in MarkVault.")
    static let openAppWhenRun = false

    @Parameter(title: "Text") var text: String
    @Parameter(title: "As a task", default: false) var asTask: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let store = IntentBridge.store else { throw IntentError.notReady }
        guard await store.capture(text, asTask: asTask) else { throw IntentError.failed }
        return .result()
    }
}

struct CreateNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Create MarkVault Note"
    static let description = IntentDescription("Creates a note in the open vault and opens it.")
    static let openAppWhenRun = true

    @Parameter(title: "Title") var name: String
    @Parameter(title: "Text", default: "") var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let store = IntentBridge.store else { throw IntentError.notReady }
        guard await store.createNote(named: name, text: text) else { throw IntentError.failed }
        return .result()
    }
}

struct OpenTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today’s Note"
    static let description = IntentDescription("Opens (or creates) today’s daily note in MarkVault.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let store = IntentBridge.store else { throw IntentError.notReady }
        store.openDailyNote()
        return .result()
    }
}

struct MarkVaultShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddToInboxIntent(), phrases: ["Add to \(.applicationName) inbox"],
                    shortTitle: "Add to Inbox", systemImageName: "tray.and.arrow.down")
        AppShortcut(intent: CreateNoteIntent(), phrases: ["Create a \(.applicationName) note"],
                    shortTitle: "Create Note", systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenTodayIntent(), phrases: ["Open today in \(.applicationName)"],
                    shortTitle: "Today’s Note", systemImageName: "calendar")
    }
}

// MARK: Share extension queue

extension LibraryStore {
    /// Adds items shared from other apps (via the Share extension) to the Inbox, then removes them from the queue.
    /// Does nothing until an App Group is configured (Info.plist key `MarkVaultAppGroup`).
    func importShareQueue() async {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MarkVaultAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return }
        let queue = container.appendingPathComponent("ShareQueue", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(at: queue,
                includingPropertiesForKeys: [.creationDateKey]) else { return }
        let ordered = items.filter { $0.pathExtension == "txt" }.sorted {
            ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
                < ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        }
        for item in ordered {
            guard let text = try? String(contentsOf: item, encoding: .utf8) else { continue }
            // Remove only after the capture is safely saved.
            if await capture(text, asTask: false) { try? FileManager.default.removeItem(at: item) }
        }
    }
}

/// A note to add to Spotlight.
struct SpotlightNote {
    let file: VaultFile
    let text: String
    let tags: [String]
}
