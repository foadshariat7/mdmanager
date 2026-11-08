import Foundation
import SwiftData
import MarkVaultCore

@Model
final class SavedVault {
    @Attribute(.unique) var path: String
    var bookmark: Data
    var name: String
    init(path: String, bookmark: Data, name: String) {
        self.path = path
        self.bookmark = bookmark
        self.name = name
    }
}

@Model
final class NoteMetadata {
    @Attribute(.unique) var path: String
    var favorite: Bool
    var lastOpened: Date?
    var color: String
    init(path: String, favorite: Bool = false) {
        self.path = path
        self.favorite = favorite
        color = "sage"
    }
}

struct VaultLocation: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let name: String
    let isGuide: Bool
}

enum LibrarySection: String, CaseIterable, Identifiable {
    case all = "All notes", favorites = "Favorites", recent = "Recently opened", tasks = "With tasks"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: String(localized: "All notes")
        case .favorites: String(localized: "Favorites")
        case .recent: String(localized: "Recently opened")
        case .tasks: String(localized: "Tasks")
        }
    }
    var icon: String {
        switch self {
        case .all: "square.stack.3d.up"
        case .favorites: "star"
        case .recent: "clock"
        case .tasks: "checkmark.circle"
        }
    }
}

enum WorkspaceMode: String, CaseIterable {
    case editor = "Editor", split = "Split", preview = "Preview"
    var icon: String {
        switch self {
        case .editor: "square.and.pencil"
        case .split: "rectangle.split.2x1"
        case .preview: "doc.richtext"
        }
    }
}

struct FolderNode: Identifiable {
    var id: String { path }
    let path: String
    let name: String
    var children: [FolderNode]?
    static func tree(folders: [String], files: [VaultFile]) -> [FolderNode] {
        var paths = Set(folders)
        for file in files {
            let components = file.relativePath.split(separator: "/").dropLast()
            for count in 1..<(components.count + 1) {
                paths.insert(components.prefix(count).joined(separator: "/"))
            }
        }
        func nodes(parent: String) -> [FolderNode] {
            paths.filter { ($0 as NSString).deletingLastPathComponent == parent }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { path in
                    let descendants = nodes(parent: path)
                    return FolderNode(path: path, name: (path as NSString).lastPathComponent,
                                      children: descendants.isEmpty ? nil : descendants)
                }
        }
        return nodes(parent: "")
    }
}

enum CopyFormat: CaseIterable, Identifiable {
    case markdown, plainText, richText, htmlSource
    var id: Self { self }
    var title: String {
        switch self {
        case .markdown: String(localized: "Markdown")
        case .plainText: String(localized: "Plain Text")
        case .richText: String(localized: "Rich Text")
        case .htmlSource: String(localized: "HTML Source")
        }
    }
    var icon: String {
        switch self {
        case .markdown: "doc.on.doc"
        case .plainText: "text.alignleft"
        case .richText: "textformat"
        case .htmlSource: "chevron.left.forwardslash.chevron.right"
        }
    }
}

extension TextDirection {
    /// Order used by ⌘⇧D: Automatic → Right to left → Left to right → Automatic.
    var next: TextDirection {
        switch self {
        case .auto: .rtl
        case .rtl: .ltr
        case .ltr: .auto
        }
    }
    var title: String {
        switch self {
        case .auto: String(localized: "Automatic")
        case .ltr: String(localized: "Left to right")
        case .rtl: String(localized: "Right to left")
        }
    }
    var icon: String {
        switch self {
        case .auto: "character.textbox"
        case .ltr: "text.alignleft"
        case .rtl: "text.alignright"
        }
    }
}

struct Backlink: Identifiable, Hashable {
    var id: String { source.url.path + ":\(line)" }
    let source: VaultFile
    let line: Int
    let context: String
    static func == (lhs: Backlink, rhs: Backlink) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Per-note facts derived from note text, computed off the main actor.
struct VaultIndexSnapshot: Sendable {
    var tags: [URL: [String]] = [:]
    var tasks = Set<URL>()
    var taskItems: [TaskItem] = []
    var links: [URL: [NoteLink]] = [:]
    var keys = Set<String>()
    init(files: [VaultFile], texts: [URL: String]) {
        for file in files {
            keys.insert(WikiLinks.key(file.title))
            keys.insert(WikiLinks.key(file.relativePath))
            guard let text = texts[file.url] else { continue }
            tags[file.url] = TagExtractor.tags(in: text)
            let fileLinks = WikiLinks.links(in: text)
            if !fileLinks.isEmpty { links[file.url] = fileLinks }
            let items = TaskParser.tasks(in: text, url: file.url)
            if items.contains(where: { !$0.done }) { tasks.insert(file.url) }
            taskItems.append(contentsOf: items)
        }
    }
}

/// A request to scroll editor and preview to a line; a new id re-triggers the same line.
struct LineRequest: Equatable {
    let line: Int
    let id = UUID()
}

/// Templates that ship with the app; notes in the vault's templates folder are listed alongside them.
enum BuiltInTemplate: CaseIterable, Identifiable {
    case meeting, journal
    var id: Self { self }
    var title: String {
        switch self {
        case .meeting: String(localized: "Meeting")
        case .journal: String(localized: "Journal")
        }
    }
    var icon: String {
        switch self {
        case .meeting: "person.2"
        case .journal: "sun.max"
        }
    }
    var text: String {
        switch self {
        case .meeting: "# {{title}}\n\n{{date}} {{time}}\n\n## Attendees\n\n## Discussion\n\n## Action items\n\n- [ ] \n"
        case .journal: "# {{title}}\n\n{{weekday}}, {{date}}\n\n## On my mind\n\n## Today’s intention\n\n## Something worth remembering\n"
        }
    }
}
