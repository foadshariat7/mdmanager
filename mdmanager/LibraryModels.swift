import Foundation
import SwiftUI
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
    /// `LabelColor` raw value, or "" for no label (older records may hold "sage", which means none).
    var color: String
    /// Position in the custom sort order; nil until the user arranges notes by hand.
    var sortIndex: Double?
    init(path: String, favorite: Bool = false) {
        self.path = path
        self.favorite = favorite
        color = ""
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
    case editor = "Editor", live = "Live", split = "Split", preview = "Preview"
    var title: String {
        switch self {
        case .editor: String(localized: "Editor")
        case .live: String(localized: "Live")
        case .split: String(localized: "Split")
        case .preview: String(localized: "Preview")
        }
    }
    var icon: String {
        switch self {
        case .editor: "square.and.pencil"
        case .live: "text.word.spacing"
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
    case markdown, plainText, richText, htmlSource, slack, notion, jira, linkedIn
    var id: Self { self }
    var title: String {
        switch self {
        case .markdown: String(localized: "Markdown")
        case .plainText: String(localized: "Plain Text")
        case .richText: String(localized: "Rich Text")
        case .htmlSource: String(localized: "HTML Source")
        case .slack: String(localized: "Slack")
        case .notion: String(localized: "Notion")
        case .jira: String(localized: "Jira")
        case .linkedIn: String(localized: "LinkedIn")
        }
    }
    var icon: String {
        switch self {
        case .markdown: "doc.on.doc"
        case .plainText: "text.alignleft"
        case .richText: "textformat"
        case .htmlSource: "chevron.left.forwardslash.chevron.right"
        case .slack: "number"
        case .notion: "doc.richtext"
        case .jira: "ticket"
        case .linkedIn: "person.crop.square"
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

/// Tags, links, and tasks derived from one note's text; computed off the main actor.
struct NoteFacts: Sendable {
    let tags: [String]
    let links: [NoteLink]
    let tasks: [TaskItem]
    static let empty = NoteFacts(tags: [], links: [], tasks: [])

    init(tags: [String], links: [NoteLink], tasks: [TaskItem]) {
        self.tags = tags; self.links = links; self.tasks = tasks
    }

    init(text: String, url: URL) {
        tags = TagExtractor.tags(in: text)
        links = WikiLinks.links(in: text)
        tasks = TaskParser.tasks(in: text, url: url)
    }
}

/// A note as last read from disk; reused while its modification date and size are unchanged.
struct CachedNote {
    let modified: Date
    let size: Int
    let text: String
    let facts: NoteFacts
    /// Over the indexing size limit: listed and openable, but not searched or parsed.
    let tooLarge: Bool
}

/// The preview was scrolled by the user; the editor should show this (fractional) source line at its top.
struct ScrollRequest: Equatable {
    let line: Double
    let id = UUID()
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

extension PreviewTheme {
    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .paper: String(localized: "Paper")
        case .sepia: String(localized: "Sepia")
        case .midnight: String(localized: "Midnight")
        case .contrast: String(localized: "High Contrast")
        }
    }
}

extension HistoryVersion {
    /// Reasons are stored in English file names; show them in the user's language.
    var reasonTitle: String {
        switch reason {
        case "Autosave", "auto": String(localized: "Autosave")
        case "Saved version": String(localized: "Saved version")
        case "Before restore": String(localized: "Before restore")
        case "Before link update": String(localized: "Before link update")
        case "Before using disk version": String(localized: "Before using disk version")
        case "Replaced disk version": String(localized: "Replaced disk version")
        case "Before merging": String(localized: "Before merging")
        default: reason
        }
    }
}

/// Finder-style colour labels for notes.
enum LabelColor: String, CaseIterable, Identifiable {
    case red, orange, yellow, green, blue, purple, gray
    var id: Self { self }
    var title: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        case .gray: String(localized: "Gray")
        }
    }
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        case .gray: .gray
        }
    }
}

enum NoteSort: String, CaseIterable, Identifiable {
    case name, modified, size, custom
    var id: Self { self }
    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .modified: String(localized: "Last modified")
        case .size: String(localized: "Size")
        case .custom: String(localized: "Custom order")
        }
    }
}

enum BrowserLayout: String, CaseIterable, Identifiable {
    case list, grid, outline
    var id: Self { self }
    var title: String {
        switch self {
        case .list: String(localized: "List")
        case .grid: String(localized: "Grid")
        case .outline: String(localized: "Outline")
        }
    }
    var icon: String {
        switch self {
        case .list: "list.bullet"
        case .grid: "square.grid.2x2"
        case .outline: "list.bullet.indent"
        }
    }
}

/// A folder or note in the note list's outline layout.
struct OutlineItem: Identifiable {
    let id: String
    let name: String
    let file: VaultFile?
    var children: [OutlineItem]?

    /// Builds a folder tree containing only `files`, folders first, each level sorted by `order`.
    static func tree(_ files: [VaultFile]) -> [OutlineItem] {
        func build(_ files: [VaultFile], depth: Int, prefix: String) -> [OutlineItem] {
            var folders: [String: [VaultFile]] = [:]
            var leaves: [OutlineItem] = []
            for file in files {
                let parts = file.relativePath.split(separator: "/")
                if parts.count > depth + 1 {
                    folders[String(parts[depth]), default: []].append(file)
                } else {
                    leaves.append(OutlineItem(id: file.url.path, name: file.title, file: file, children: nil))
                }
            }
            let folderItems = folders.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
                OutlineItem(id: prefix + name + "/", name: name, file: nil,
                            children: build(folders[name] ?? [], depth: depth + 1, prefix: prefix + name + "/"))
            }
            return folderItems + leaves
        }
        return build(files, depth: 0, prefix: "")
    }
}

/// A saved search shown in the sidebar; its notes update as the vault changes.
struct SmartCollection: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var query: String
    var icon: String

    static let defaults: [SmartCollection] = [
        SmartCollection(name: String(localized: "Modified this week"), query: "modified:7d", icon: "calendar"),
        SmartCollection(name: String(localized: "Unchecked tasks"), query: "has:task", icon: "checklist"),
        SmartCollection(name: String(localized: "Swift code"), query: "lang:swift", icon: "swift"),
        SmartCollection(name: String(localized: "Orphan notes"), query: "is:orphan", icon: "circle.dashed")
    ]
}

/// A note read during a vault refresh, before its facts are computed.
struct LoadedNote: Sendable {
    let file: VaultFile
    let text: String
    /// Over the indexing size limit: listed, but its text is not indexed.
    let tooLarge: Bool
}

/// Where a trashed note or folder went, so Undo can put it back.
struct TrashedItem {
    let trashed: URL
    let original: URL
    let root: URL
}
