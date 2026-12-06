import SwiftUI
import AppKit
import MarkVaultCore

/// The VAULTS section of the library sidebar: each vault with its folders nested beneath it in alphabetical order.
/// Notes dropped on a vault or folder move there; hold ⌘ to copy instead.
struct VaultList: View {
    @Bindable var store: LibraryStore
    /// Vault folders whose folder list is showing. The open vault starts expanded.
    @State private var expanded: Set<URL> = []
    /// The vault or folder a drag is hovering over, for highlighting.
    @State private var dropTarget: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(store.vaults) { vault in
                vaultRow(vault)
                if expanded.contains(vault.url) {
                    let tree = vault == store.activeVault ? store.folders : (store.otherVaultFolders[vault.url] ?? [])
                    ForEach(tree) { folder in
                        FolderBranch(store: store, vault: vault, folder: folder, depth: 1, dropTarget: $dropTarget)
                    }
                }
            }
        }
        .onAppear { if let active = store.activeVault { expanded.insert(active.url) } }
        .onChange(of: store.activeVault) { previous, active in
            if let active { expanded.insert(active.url) }
            // The vault just left keeps its folders showing, now read from disk rather than the open vault.
            if let previous, expanded.contains(previous.url) { Task { await store.loadFolders(for: previous) } }
        }
        .task(id: expanded) {
            for vault in store.vaults where expanded.contains(vault.url) && vault != store.activeVault
                && store.otherVaultFolders[vault.url] == nil {
                await store.loadFolders(for: vault)
            }
        }
    }

    private func vaultRow(_ vault: VaultLocation) -> some View {
        let isOpen = expanded.contains(vault.url)
        return HStack(spacing: 6) {
            Button {
                toggle(vault)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: UIScale.shared.scaled(9), weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(.tertiary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(isOpen ? "Hide folders" : "Show folders"))
            Button {
                Task { await store.activate(vault) }
                expanded.insert(vault.url)
            } label: { vaultLabel(vault) }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6).padding(.vertical, 7)
        .background(dropTarget == vault.url ? VaultStyle.softAccent : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(VaultStyle.accent, lineWidth: dropTarget == vault.url ? 1.5 : 0))
        .help("Drop notes here to move them into this vault. Hold ⌘ to copy instead.")
        .dropDestination(for: URL.self) { urls, _ in
            store.transfer(urls, to: vault.url, in: vault, copy: LibraryStore.dropCopies)
            return true
        } isTargeted: { targeted in
            dropTarget = targeted ? vault.url : (dropTarget == vault.url ? nil : dropTarget)
        }
        .contextMenu {
            Button("New Folder…") {
                Task {
                    if vault != store.activeVault { await store.activate(vault) }
                    expanded.insert(vault.url)
                    store.newFolder()
                }
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([vault.url]) }
            Divider()
            Button("Remove from List") { store.removeVault(vault) }
            if !vault.isGuide {
                Button("Move Folder to Trash…", role: .destructive) { store.deleteVault(vault) }
            }
        }
    }

    private func vaultLabel(_ vault: VaultLocation) -> some View {
        HStack(spacing: 9) {
            Image(systemName: vault.isGuide ? "book.closed" : "externaldrive")
                .foregroundStyle(VaultStyle.accent)
            Text(vault.name).lineLimit(1)
            Spacer()
            if store.activeVault == vault {
                Circle().fill(VaultStyle.accent).frame(width: 5, height: 5)
                    .accessibilityLabel(Text("Open vault"))
            }
        }
        .font(.system(size: UIScale.shared.scaled(12), weight: .medium))
        .contentShape(Rectangle())
    }

    private func toggle(_ vault: VaultLocation) {
        if expanded.remove(vault.url) == nil {
            expanded.insert(vault.url)
            if vault != store.activeVault { Task { await store.loadFolders(for: vault) } }
        }
    }
}

/// One folder and, when it has subfolders, a disclosure for them.
private struct FolderBranch: View {
    @Bindable var store: LibraryStore
    let vault: VaultLocation
    let folder: FolderNode
    let depth: Int
    @Binding var dropTarget: URL?
    @State private var open = false

    private var url: URL { vault.url.appendingPathComponent(folder.path, isDirectory: true) }
    private var isActiveVault: Bool { vault == store.activeVault }
    private var isSelected: Bool { isActiveVault && store.folderFilter == folder.path }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if folder.children != nil {
                    Button { open.toggle() } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: UIScale.shared.scaled(8), weight: .semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(.tertiary)
                            .frame(width: 12, height: 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(open ? "Hide subfolders" : "Show subfolders"))
                } else {
                    Color.clear.frame(width: 12, height: 12)
                }
                Button { Task { await store.showFolder(folder.path, in: vault) } } label: {
                    Label(folder.name, systemImage: isSelected ? "folder.fill" : "folder")
                        .font(.system(size: UIScale.shared.scaled(12)))
                        .foregroundStyle(isSelected ? VaultStyle.accent : .secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, CGFloat(depth) * 16 + 6).padding(.trailing, 6).padding(.vertical, 5)
            .background(dropTarget == url ? VaultStyle.softAccent : .clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(VaultStyle.accent, lineWidth: dropTarget == url ? 1.5 : 0))
            .dropDestination(for: URL.self) { urls, _ in
                store.transfer(urls, to: url, in: vault, copy: LibraryStore.dropCopies)
                return true
            } isTargeted: { targeted in
                dropTarget = targeted ? url : (dropTarget == url ? nil : dropTarget)
            }
            .contextMenu { menu }
            if open, let children = folder.children {
                ForEach(children) { child in
                    FolderBranch(store: store, vault: vault, folder: child, depth: depth + 1, dropTarget: $dropTarget)
                }
            }
        }
    }

    @ViewBuilder private var menu: some View {
        if isActiveVault {
            Button("New Note Here…") { store.promptForNote(in: folder.path) }
            Button("New Subfolder…") { store.newFolder(in: folder.path) }
            Divider()
            Menu("Export Folder") {
                ForEach(LibraryStore.ExportFormat.allCases) { format in
                    Button(format.title + "…") { store.exportFolder(folder.path, as: format) }
                }
            }
            Button("Rename…") { store.renameFolder(folder.path) }
        }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        if isActiveVault {
            Divider()
            Button("Move to Trash…", role: .destructive) { store.trashFolder(folder.path) }
        }
    }
}
