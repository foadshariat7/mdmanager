import SwiftUI
import AppKit
import MarkVaultCore

struct NoteBrowser: View {
    @Bindable var store: LibraryStore
    @AppStorage("browserLayout") private var layout = BrowserLayout.list

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.activeCollection?.name ?? store.tagFilter.map { "#\($0)" } ??
                            store.folderFilter?.components(separatedBy: "/").last ?? store.section.title)
                        .font(.system(size: UIScale.shared.scaled(22), weight: .semibold, design: .rounded))
                    Text(store.searchHits == nil ? "\(store.visibleFiles.count) notes · a little room to think"
                                                 : "\(store.visibleFiles.count) results for “\(store.query)”")
                        .font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                }
                Spacer()
                Button { store.promptForNote() } label: { Image(systemName: "square.and.pencil")
                        .font(.system(size: UIScale.shared.scaled(16))) }.accessibilityLabel(Text("New Note"))
                    .buttonStyle(.plain).foregroundStyle(VaultStyle.accent).help("New note (⌘N)")
            }.padding(.horizontal, 20).padding(.top, 27).padding(.bottom, 20)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                TextField("Search your notes", text: $store.query)
                    .textFieldStyle(.plain).font(.system(size: UIScale.shared.scaled(12)))
                    .help("Filters: tag:work  path:projects  modified:7d  has:task  title:plan  \"exact phrase\"  -exclude")
                if store.isSearching { ProgressView().controlSize(.mini) }
                if !store.query.isEmpty && store.activeCollection == nil {
                    Button { store.saveSearchAsCollection() } label: { Image(systemName: "plus.rectangle.on.folder") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Save this search as a collection").accessibilityLabel(Text("Save search as collection"))
                }
                if !store.query.isEmpty {
                    Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .accessibilityLabel(Text("Clear search"))
                        .buttonStyle(.plain)
                }
            }
            .padding(9).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 18)
            .onChange(of: store.query) { _, _ in store.search() }

            HStack {
                Menu {
                    Picker("Sort by", selection: $store.sortOrder) {
                        ForEach(NoteSort.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 4) {
                        Text(store.searchHits == nil ? store.sortOrder.title.uppercased() : String(localized: "BEST MATCH"))
                        Image(systemName: "chevron.down").font(.system(size: UIScale.shared.scaled(7), weight: .bold))
                    }.font(.system(size: UIScale.shared.scaled(9), weight: .medium)).tracking(0.8)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("Sort notes"))
                        .accessibilityValue(Text(store.searchHits == nil ? store.sortOrder.title : String(localized: "BEST MATCH")))
                }.menuStyle(.borderlessButton).fixedSize().help("Sort notes")
                Spacer()
                Picker("Layout", selection: $layout) {
                    ForEach(BrowserLayout.allCases) { option in
                        Image(systemName: option.icon).accessibilityLabel(Text(option.title)).help(option.title).tag(option)
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }.foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 12)
            Divider().opacity(0.5)

            if store.visibleFiles.isEmpty {
                ContentUnavailableView {
                    Label(store.query.isEmpty ? "Room for an idea" : "No matching notes", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(store.query.isEmpty ? "Create a note or open a folder to get started." : "Try another word or clear your filters.")
                } actions: {
                    Button("New Note") { store.promptForNote() }
                }
            } else if layout == .outline {
                List {
                    OutlineGroup(OutlineItem.tree(store.visibleFiles), children: \.children) { item in
                        if let file = item.file {
                            Button { open(file) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                        .foregroundStyle(store.selectedURL == file.url ? VaultStyle.accent : .secondary)
                                    Text(file.title).lineLimit(1)
                                    if let label = store.labels[file.url.path] { Circle().fill(label.color).frame(width: 7, height: 7) }
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .fontWeight(store.selectedURL == file.url ? .semibold : .regular)
                            .contextMenu { NoteContextMenu(store: store, file: file) }
                            .draggable(file.url)
                        } else {
                            Label(item.name, systemImage: "folder").foregroundStyle(.secondary)
                        }
                    }
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
            } else {
                ScrollView {
                    LazyVGrid(columns: layout == .grid ? [GridItem(.adaptive(minimum: 170), spacing: 12)] : [GridItem(.flexible())],
                              spacing: layout == .grid ? 12 : 1) {
                        ForEach(store.visibleFiles) { file in
                            NoteRow(file: file, selected: store.selectedURL == file.url,
                                    favorite: store.favorites.contains(file.url.path),
                                    label: store.labels[file.url.path],
                                    git: store.gitStates[file.relativePath],
                                    tags: store.tagsByFile[file.url] ?? [], card: layout == .grid,
                                    hit: store.searchHits?[file.url]?.hit, query: store.query) { open(file) }
                            .contextMenu { NoteContextMenu(store: store, file: file) }
                            .draggable(file.url)
                            // Dropping a note on another arranges it there (custom order).
                            .dropDestination(for: URL.self) { urls, _ in
                                guard store.searchHits == nil, !urls.contains(file.url) else { return false }
                                store.arrange(urls, before: file.url)
                                return true
                            }
                        }
                    }.padding(layout == .grid ? 12 : 7)
                }
            }
            Spacer(minLength: 0)
            Divider().opacity(0.5)
            HStack {
                Circle().fill(VaultStyle.accent.opacity(0.6)).frame(width: 5, height: 5)
                Text(store.isLoading ? "Updating library…" : "Everything stays on your Mac")
                    .font(.system(size: UIScale.shared.scaled(9))).foregroundStyle(.secondary)
                if store.isGitRepository {
                    Button { store.commitChanges() } label: {
                        let title = store.gitChangeCount == 0
                            ? String(localized: "Git: clean") : String(localized: "Commit \(store.gitChangeCount)")
                        Label(title,
                                systemImage: "arrow.triangle.branch")
                            .font(.system(size: UIScale.shared.scaled(9)))
                    }
                    .buttonStyle(.plain).foregroundStyle(store.gitChangeCount == 0 ? Color.secondary : VaultStyle.accent)
                    .disabled(store.gitChangeCount == 0)
                    .help("Commit all changes in this vault")
                }
                if !store.largeFiles.isEmpty {
                    Text("· \(store.largeFiles.count) large notes not searchable")
                        .font(.system(size: UIScale.shared.scaled(9))).foregroundStyle(.orange)
                        .help(store.largeFiles.map(\.lastPathComponent).joined(separator: "\n") + "\n\n"
                              + String(localized: "Notes over 8 MB open normally but are left out of search, tags, links, and tasks."))
                }
                Spacer()
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        // Arrow keys move through the list; Return opens (full keyboard navigation).
        .focusable()
        .onMoveCommand { direction in
            let notes = store.visibleFiles
            guard !notes.isEmpty else { return }
            let current = notes.firstIndex { $0.url == store.selectedURL }
            let next: Int
            switch direction {
            case .down: next = min((current ?? -1) + 1, notes.count - 1)
            case .up: next = max((current ?? notes.count) - 1, 0)
            default: return
            }
            open(notes[next])
        }
        // Drop files, images, PDFs, or web links here to make notes from them.
        .dropDestination(for: URL.self) { urls, _ in
            let outside = urls.filter { url in !store.files.contains { $0.url == url } }
            guard !outside.isEmpty else { return false }
            store.importDropped(outside)
            return true
        }
    }

    private func open(_ file: VaultFile) {
        Task {
            if let hit = store.searchHits?[file.url]?.hit, hit.line > 0 {
                await store.open(file.url, line: hit.line)
            } else {
                await store.open(file.url)
            }
        }
    }
}

/// Actions for a note, shared by every note list layout.
struct NoteContextMenu: View {
    @Bindable var store: LibraryStore
    let file: VaultFile
    var body: some View {
        Button("Open") { Task { await store.open(file.url) } }
        Button("Open in Second Pane") { store.openInSecondPane(file.url) }
        Button(store.favorites.contains(file.url.path) ? "Remove Favorite" : "Add to Favorites") {
            store.toggleFavorite(file.url)
        }
        Menu("Label") {
            Button("None") { store.setLabel(nil, for: file.url) }
            Divider()
            ForEach(LabelColor.allCases) { label in
                Button {
                    store.setLabel(label, for: file.url)
                } label: {
                    Label(label.title, systemImage: store.labels[file.url.path] == label ? "checkmark.circle.fill" : "circle.fill")
                }.tint(label.color)
            }
        }
        Divider()
        Button("Rename…") { store.rename(file.url) }
        Button("Duplicate") { store.duplicate(file.url) }
        Button("Move to Folder…") { store.move(file.url) }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
        Divider()
        Button("Move to Trash", role: .destructive) { store.trash(file.url) }
    }
}

private struct NoteRow: View {
    let file: VaultFile
    let selected: Bool
    let favorite: Bool
    var label: LabelColor?
    var git: GitStatus.State?
    let tags: [String]
    let card: Bool
    var hit: SearchHit?
    var query = ""
    let action: () -> Void

    /// Snippet with the query terms in bold where they appear verbatim (case-insensitive).
    private var highlightedSnippet: AttributedString {
        var text = AttributedString(hit?.snippet ?? "")
        for term in query.split(whereSeparator: \.isWhitespace) {
            var searchRange = text.startIndex..<text.endIndex
            while let range = text[searchRange].range(of: String(term), options: [.caseInsensitive, .diacriticInsensitive]) {
                text[range].inlinePresentationIntent = .stronglyEmphasized
                text[range].foregroundColor = .primary
                searchRange = range.upperBound..<text.endIndex
            }
        }
        return text
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(selected ? VaultStyle.accent : .clear)
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "doc.text").font(.system(size: UIScale.shared.scaled(11)))
                            .foregroundStyle(selected ? VaultStyle.accent : .secondary)
                        Text(file.title).font(.system(size: UIScale.shared.scaled(12), weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        if let git {
                            Text(git.rawValue).font(.system(size: UIScale.shared.scaled(8), weight: .bold, design: .monospaced))
                                .foregroundStyle(git == .untracked ? .green : git == .conflicted ? .red : .orange)
                                .help(git.helpText)
                                .accessibilityLabel(Text(git == .untracked ? "Not in Git" : "Changed in Git"))
                        }
                        if let label {
                            Circle().fill(label.color).frame(width: 7, height: 7).accessibilityLabel(Text(label.title))
                        }
                        if favorite { Image(systemName: "star.fill").font(.system(size: UIScale.shared.scaled(9)))
                                .foregroundStyle(.orange) }
                    }
                    if let hit, !hit.snippet.isEmpty {
                        Text(highlightedSnippet).font(.system(size: UIScale.shared.scaled(10.5))).foregroundStyle(.secondary).lineLimit(2)
                        Text(hit.count == 1 ? "1 match · \(file.relativePath)" : "\(hit.count) matches · \(file.relativePath)")
                            .font(.system(size: UIScale.shared.scaled(9))).foregroundStyle(.tertiary).lineLimit(1)
                    } else {
                        Text(file.relativePath).font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if !tags.isEmpty {
                        HStack(spacing: 5) {
                            ForEach(Array(tags.prefix(2)), id: \.self) { tag in
                                Text("#" + tag).font(.system(size: UIScale.shared.scaled(9)))
                                    .foregroundStyle(VaultStyle.accent).padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(VaultStyle.softAccent, in: Capsule())
                            }
                        }
                    }
                    HStack {
                        Text(file.modified, format: .dateTime.month(.abbreviated).day())
                        Spacer()
                        Text(file.size.formatted(.byteCount(style: .file)))
                    }.font(.system(size: UIScale.shared.scaled(9))).foregroundStyle(.tertiary)
                }.padding(.vertical, card ? 16 : 12).padding(.trailing, 10)
            }
            .padding(.leading, 5)
            .background(selected ? VaultStyle.softAccent : Color.primary.opacity(card ? 0.025 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? VaultStyle.accent.opacity(0.14) : .clear))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private extension GitStatus.State {
    /// Tooltip for a note's Git badge.
    var helpText: String {
        switch self {
        case .untracked: String(localized: "New, not in Git yet")
        case .conflicted: String(localized: "Merge conflict")
        default: String(localized: "Changed since the last commit")
        }
    }
}
