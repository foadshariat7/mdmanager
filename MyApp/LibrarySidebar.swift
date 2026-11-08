import SwiftUI
import AppKit
import MarkVaultCore

enum VaultStyle {
    static let accent = Color(red: 0.25, green: 0.45, blue: 0.36)
    static let softAccent = Color(red: 0.25, green: 0.45, blue: 0.36).opacity(0.10)
}

struct LibrarySidebar: View {
    @Bindable var store: LibraryStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: UIScale.shared.scaled(23), weight: .medium))
                    .foregroundStyle(VaultStyle.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("MarkVault").font(.system(size: UIScale.shared.scaled(19), weight: .semibold, design: .rounded))
                    Text("A home for your thoughts").font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 25).padding(.bottom, 25)

            Button { store.quickOpen = true } label: {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("Find a note…")
                    Spacer()
                    Text("⌘P").font(.caption)
                }
                .font(.system(size: UIScale.shared.scaled(12)))
                .foregroundStyle(.secondary)
                .padding(9)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain).padding(.horizontal, 15).padding(.bottom, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(spacing: 3) {
                        ForEach(LibrarySection.allCases) { section in
                            SidebarRow(title: section.title, icon: section.icon,
                                       selected: store.section == section && store.folderFilter == nil && store.tagFilter == nil &&
                                           store.labelFilter == nil,
                                       count: count(section)) {
                                store.section = section
                                store.folderFilter = nil
                                store.tagFilter = nil
                                store.labelFilter = nil
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SidebarCaption(title: "VAULTS")
                        ForEach(store.vaults) { vault in
                            Button { Task { await store.activate(vault) } } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: vault.isGuide ? "book.closed" : "externaldrive")
                                        .foregroundStyle(VaultStyle.accent)
                                    Text(vault.name).lineLimit(1)
                                    Spacer()
                                    if store.activeVault == vault {
                                        Circle().fill(VaultStyle.accent).frame(width: 5, height: 5)
                                    }
                                }.font(.system(size: UIScale.shared.scaled(12), weight: .medium)).padding(.horizontal, 11)
                                .padding(.vertical, 7)
                            }.buttonStyle(.plain)
                        }
                        if !store.folders.isEmpty {
                            OutlineGroup(store.folders, children: \.children) { folder in
                                Button {
                                    store.folderFilter = folder.path
                                    store.tagFilter = nil
                                    store.section = .all
                                } label: {
                                    Label(folder.name, systemImage: "folder")
                                        .font(.system(size: UIScale.shared.scaled(12)))
                                        .foregroundStyle(store.folderFilter == folder.path ? VaultStyle.accent : .secondary)
                                }.buttonStyle(.plain)
                                .dropDestination(for: URL.self) { urls, _ in
                                    guard let root = store.activeVault?.url else { return false }
                                    for url in urls { store.move(url, to: root.appendingPathComponent(folder.path), root: root) }
                                    return !urls.isEmpty
                                }
                                .contextMenu {
                                    Button("New Note Here…") { store.promptForNote(in: folder.path) }
                                    Button("New Subfolder…") { store.newFolder(in: folder.path) }
                                    Divider()
                                    Menu("Export Folder") {
                                        ForEach(LibraryStore.ExportFormat.allCases) { format in
                                            Button(format.title + "…") { store.exportFolder(folder.path, as: format) }
                                        }
                                    }
                                    Button("Rename…") { store.renameFolder(folder.path) }
                                    Button("Reveal in Finder") {
                                        if let root = store.activeVault?.url {
                                            NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(folder.path)])
                                        }
                                    }
                                    Divider()
                                    Button("Move to Trash…", role: .destructive) { store.trashFolder(folder.path) }
                                }
                            }.padding(.leading, 18)
                        }
                        HStack(spacing: 0) {
                            Button { store.newFolder() } label: {
                                Label("New folder", systemImage: "folder.badge.plus").font(.system(size: UIScale.shared.scaled(12)))
                                    .foregroundStyle(.secondary).padding(.horizontal, 11).padding(.vertical, 7)
                            }.buttonStyle(.plain).disabled(store.activeVault == nil).help("Create a folder in this vault")
                            Spacer(minLength: 0)
                            Button(action: store.chooseVault) {
                                Label("Open vault", systemImage: "plus").font(.system(size: UIScale.shared.scaled(12)))
                                    .foregroundStyle(.secondary).padding(.horizontal, 11).padding(.vertical, 7)
                            }.buttonStyle(.plain).help("Open another folder as a vault")
                        }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        SidebarCaption(title: "COLLECTIONS")
                        ForEach(store.collections) { collection in
                            Button { store.show(collection) } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: collection.icon).frame(width: 15).foregroundStyle(VaultStyle.accent)
                                    Text(collection.name).lineLimit(1)
                                    Spacer()
                                }
                                .font(.system(size: UIScale.shared.scaled(12)))
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .background(store.activeCollection == collection ? VaultStyle.softAccent : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(collection.query)
                            .accessibilityAddTraits(store.activeCollection == collection ? .isSelected : [])
                            .contextMenu {
                                Button("Rename…") { store.renameCollection(collection) }
                                Button("Delete", role: .destructive) { store.deleteCollection(collection) }
                            }
                        }
                    }
                    let usedLabels = LabelColor.allCases.filter { label in store.files.contains { store.labels[$0.url.path] == label } }
                    if !usedLabels.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            SidebarCaption(title: "LABELS")
                            ForEach(usedLabels) { label in
                                Button {
                                    store.labelFilter = store.labelFilter == label ? nil : label
                                    store.section = .all
                                } label: {
                                    HStack(spacing: 9) {
                                        Circle().fill(label.color).frame(width: 9, height: 9)
                                        Text(label.title)
                                        Spacer()
                                        Text("\(store.files.filter { store.labels[$0.url.path] == label }.count)")
                                            .font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                                    }
                                    .font(.system(size: UIScale.shared.scaled(12)))
                                    .padding(.horizontal, 11).padding(.vertical, 5)
                                    .background(store.labelFilter == label ? VaultStyle.softAccent : .clear,
                                                in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityAddTraits(store.labelFilter == label ? .isSelected : [])
                            }
                        }
                    }
                    if !store.tags.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            SidebarCaption(title: "TAGS")
                            ForEach(store.tagCounts, id: \.tag) { tag, count in
                                Button {
                                    store.tagFilter = store.tagFilter == tag ? nil : tag
                                    store.folderFilter = nil
                                    store.section = .all
                                } label: {
                                    HStack(spacing: 9) {
                                        Text("#").foregroundStyle(VaultStyle.accent)
                                        Text(tag).lineLimit(1)
                                        Spacer()
                                        Text("\(count)").font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                                    }
                                    .font(.system(size: UIScale.shared.scaled(12)))
                                    .padding(.horizontal, 11).padding(.vertical, 5)
                                    .background(store.tagFilter == tag ? VaultStyle.softAccent : .clear,
                                                in: RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(.horizontal, 14)
            }
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield").foregroundStyle(VaultStyle.accent)
                    Text("Local files. Yours, always.").foregroundStyle(.secondary)
                }.font(.system(size: UIScale.shared.scaled(10)))
                HStack {
                    Button { store.showPalette = true } label: { Image(systemName: "command") }.accessibilityLabel(Text("Command palette"))
                        .help("Command palette (⌘⇧P)")
                    Spacer()
                    Button { store.showShortcuts = true } label: { Image(systemName: "questionmark.circle") }
                        .accessibilityLabel(Text("Keyboard shortcuts"))
                        .help("Keyboard shortcuts")
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .frame(minWidth: 205)
        .background(.ultraThinMaterial)
    }

    private func count(_ section: LibrarySection) -> Int {
        switch section {
        case .all: store.files.count
        case .favorites: store.files.filter { store.favorites.contains($0.url.path) }.count
        case .recent: store.files.filter { store.recent.contains($0.url.path) }.count
        case .tasks: store.allTasks.filter { !$0.done }.count
        }
    }
}

private struct SidebarCaption: View {
    let title: LocalizedStringKey
    var body: some View {
        Text(title).font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1.4)
            .foregroundStyle(.tertiary).padding(.horizontal, 11)
    }
}

private struct SidebarRow: View {
    let title: String
    let icon: String
    let selected: Bool
    let count: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: UIScale.shared.scaled(13))).frame(width: 17)
                Text(LocalizedStringKey(title)).font(.system(size: UIScale.shared.scaled(12), weight: selected ? .semibold : .regular))
                Spacer()
                Text("\(count)").font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
            }
            .foregroundStyle(selected ? VaultStyle.accent : .primary)
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(selected ? VaultStyle.softAccent : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
    }
}
