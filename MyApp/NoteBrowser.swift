import SwiftUI
import AppKit
import MarkVaultCore

struct NoteBrowser: View {
    @Bindable var store: LibraryStore
    @State private var grid = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.tagFilter.map { "#\($0)" } ?? store.folderFilter?.components(separatedBy: "/").last ?? store.section.title)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                    Text(store.searchHits == nil ? "\(store.visibleFiles.count) notes · a little room to think"
                                                 : "\(store.visibleFiles.count) results for “\(store.query)”")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { store.promptForNote() } label: { Image(systemName: "square.and.pencil").font(.system(size: 16)) }.accessibilityLabel(Text("New Note"))
                    .buttonStyle(.plain).foregroundStyle(VaultStyle.accent).help("New note (⌘N)")
            }.padding(.horizontal, 20).padding(.top, 27).padding(.bottom, 20)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                TextField("Search your notes", text: $store.query)
                    .textFieldStyle(.plain).font(.system(size: 12))
                if store.isSearching { ProgressView().controlSize(.mini) }
                if !store.query.isEmpty {
                    Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.accessibilityLabel(Text("Clear search"))
                        .buttonStyle(.plain)
                }
            }
            .padding(9).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 18)
            .onChange(of: store.query) { _, _ in store.search() }

            HStack {
                Menu {
                    Button("Name") { store.sortByDate = false }
                    Button("Last modified") { store.sortByDate = true }
                } label: {
                    HStack(spacing: 4) {
                        Text(store.sortByDate ? "LAST MODIFIED" : "NAME")
                        Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                    }.font(.system(size: 9, weight: .medium)).tracking(0.8)
                }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Button { grid.toggle() } label: { Image(systemName: grid ? "list.bullet" : "square.grid.2x2") }.accessibilityLabel(Text("Toggle list and grid"))
                    .buttonStyle(.plain).help("Toggle list and grid")
            }.foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 15)
            Divider().opacity(0.5)

            if store.visibleFiles.isEmpty {
                ContentUnavailableView {
                    Label(store.query.isEmpty ? "Room for an idea" : "No matching notes", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(store.query.isEmpty ? "Create a note or open a folder to get started." : "Try another word or clear your filters.")
                } actions: {
                    Button("New Note") { store.promptForNote() }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible())], spacing: grid ? 12 : 1) {
                        ForEach(store.visibleFiles) { file in
                            let hit = store.searchHits?[file.url]?.hit
                            NoteRow(file: file, selected: store.selectedURL == file.url,
                                    favorite: store.favorites.contains(file.url.path),
                                    tags: store.tagsByFile[file.url] ?? [], card: grid,
                                    hit: hit, query: store.query) {
                                Task {
                                    if let hit, hit.line > 0 { await store.open(file.url, line: hit.line) }
                                    else { await store.open(file.url) }
                                }
                            }
                            .contextMenu {
                                Button("Open") { Task { await store.open(file.url) } }
                                Button(store.favorites.contains(file.url.path) ? "Remove Favorite" : "Add to Favorites") {
                                    store.toggleFavorite(file.url)
                                }
                                Divider()
                                Button("Rename…") { store.rename(file.url) }
                                Button("Duplicate") { store.duplicate(file.url) }
                                Button("Move to Folder…") { store.move(file.url) }
                                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                                Divider()
                                Button("Move to Trash", role: .destructive) { store.trash(file.url) }
                            }
                            .draggable(file.url)
                        }
                    }.padding(grid ? 12 : 7)
                }
            }
            Spacer(minLength: 0)
            Divider().opacity(0.5)
            HStack {
                Circle().fill(VaultStyle.accent.opacity(0.6)).frame(width: 5, height: 5)
                Text(store.isLoading ? "Updating library…" : "Everything stays on your Mac")
                    .font(.system(size: 9)).foregroundStyle(.secondary)
                if !store.largeFiles.isEmpty {
                    Text("· \(store.largeFiles.count) large notes not searchable")
                        .font(.system(size: 9)).foregroundStyle(.orange)
                        .help(store.largeFiles.map(\.lastPathComponent).joined(separator: "\n") + "\n\nNotes over 8 MB open normally but are left out of search, tags, links, and tasks.")
                }
                Spacer()
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct NoteRow: View {
    let file: VaultFile
    let selected: Bool
    let favorite: Bool
    let tags: [String]
    let card: Bool
    var hit: SearchHit? = nil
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
                        Image(systemName: "doc.text").font(.system(size: 11)).foregroundStyle(selected ? VaultStyle.accent : .secondary)
                        Text(file.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        if favorite { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.orange) }
                    }
                    if let hit, !hit.snippet.isEmpty {
                        Text(highlightedSnippet).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
                        Text(hit.count == 1 ? "1 match · \(file.relativePath)" : "\(hit.count) matches · \(file.relativePath)")
                            .font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
                    } else {
                        Text(file.relativePath).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if !tags.isEmpty {
                        HStack(spacing: 5) {
                            ForEach(Array(tags.prefix(2)), id: \.self) { tag in
                                Text("#" + tag).font(.system(size: 9))
                                    .foregroundStyle(VaultStyle.accent).padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(VaultStyle.softAccent, in: Capsule())
                            }
                        }
                    }
                    HStack {
                        Text(file.modified, format: .dateTime.month(.abbreviated).day())
                        Spacer()
                        Text(file.size.formatted(.byteCount(style: .file)))
                    }.font(.system(size: 9)).foregroundStyle(.tertiary)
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
