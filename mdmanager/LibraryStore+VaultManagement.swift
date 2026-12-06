import os
import AppKit
import Foundation
import SwiftData
import MarkVaultCore

/// Removing and deleting vaults, listing folders of vaults that are not open, and moving or copying notes
/// between vaults.
extension LibraryStore {
    /// The built-in Getting Started vault was removed from the list (its files are kept).
    static let hideGuideKey = "hideGuideVault"

    // MARK: Folders of every vault

    /// Folder trees of vaults other than the open one, loaded when their row is expanded.
    func loadFolders(for vault: VaultLocation) async {
        guard vault != activeVault else { return }
        do {
            otherVaultFolders[vault.url] = FolderNode.tree(folders: try await fileService.folders(vault.url), files: [])
        } catch {
            Log.files.error("Folders not listed for a vault: \(error.localizedDescription, privacy: .public)")
            otherVaultFolders[vault.url] = []
        }
    }

    /// Opens `vault` and shows only the notes in `path`.
    func showFolder(_ path: String, in vault: VaultLocation) async {
        if vault != activeVault { await activate(vault) }
        folderFilter = path
        tagFilter = nil
        section = .all
    }

    // MARK: Remove and delete

    /// Takes a vault off the list. Its folder and notes are not touched; open notes in it are saved and closed.
    func removeVault(_ vault: VaultLocation) {
        Task {
            guard await closeSessions(inside: vault.url) != nil else {
                errorMessage = String(localized: "A note in this vault could not be saved, so the vault was kept.")
                return
            }
            await forget(vault)
            toast = String(localized: "“\(vault.name)” removed from the list. Its files were not changed.")
        }
    }

    /// After confirmation, moves the vault's whole folder to the Trash (where it can be put back) and takes it off
    /// the list. Refuses system, home, and disk folders, and the built-in Getting Started vault.
    func deleteVault(_ vault: VaultLocation) {
        guard !vault.isGuide else { return }
        if let refusal = FileService.vaultDeletionRefusal(for: vault.url) {
            switch refusal {
            case .protectedFolder:
                errorMessage = String(localized: "“\(vault.name)” is a system or home folder, so it can’t be moved to the Trash. Use Remove from List instead.")
            case .wholeDisk:
                errorMessage = String(localized: "“\(vault.name)” is a whole disk, so it can’t be moved to the Trash. Use Remove from List instead.")
            }
            return
        }
        Task {
            let notes = vault == activeVault ? files.count : ((try? await fileService.list(vault.url))?.count ?? 0)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Move the folder “\(vault.name)” to the Trash?")
            alert.informativeText = String(localized: "The whole folder goes to the Trash: \(notes) notes and every other file in it. You can put it back from the Trash in Finder.")
            alert.addButton(withTitle: String(localized: "Move to Trash"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.buttons.first?.hasDestructiveAction = true
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard await closeSessions(inside: vault.url) != nil else {
                errorMessage = String(localized: "A note in this vault could not be saved, so the folder was not moved.")
                return
            }
            do {
                try FileManager.default.trashItem(at: vault.url, resultingItemURL: nil)
            } catch {
                report(error, context: String(localized: "The folder could not be moved to the Trash. You can still remove the vault from the list."))
                return
            }
            await forget(vault)
            toast = String(localized: "“\(vault.name)” moved to the Trash")
        }
    }

    /// Drops a vault from the list, its saved folder access, and its cached state; opens another vault if needed.
    private func forget(_ vault: VaultLocation) async {
        if vault.isGuide {
            UserDefaults.standard.set(true, forKey: Self.hideGuideKey)
        } else if let container {
            let path = vault.url.path
            do {
                for record in try container.mainContext.fetch(FetchDescriptor<SavedVault>()) where record.path == path {
                    container.mainContext.delete(record)
                }
                try container.mainContext.save()
            } catch { report(error) }
            if let index = accessedURLs.firstIndex(of: vault.url) {
                accessedURLs.remove(at: index).stopAccessingSecurityScopedResource()
            }
        }
        vaults.removeAll { $0 == vault }
        otherVaultFolders[vault.url] = nil
        guard activeVault == vault else { return }
        if let next = vaults.first {
            await activate(next)
        } else {
            watcher?.stop()
            activeVault = nil
            files = []
            folders = []
            folderFilter = nil
        }
    }

    /// Puts the built-in Getting Started vault back on the list.
    func showGuideVault() {
        guard UserDefaults.standard.bool(forKey: Self.hideGuideKey) else { return }
        UserDefaults.standard.set(false, forKey: Self.hideGuideKey)
        let guide = URL.applicationSupportDirectory.appendingPathComponent("MarkVault/Getting Started", isDirectory: true)
        guard FileManager.default.fileExists(atPath: guide.path), !vaults.contains(where: { $0.url == guide }) else { return }
        let vault = VaultLocation(url: guide, name: "Getting Started", isGuide: true)
        vaults.insert(vault, at: 0)
        Task { await activate(vault) }
    }

    var isGuideHidden: Bool { !vaults.contains(where: \.isGuide) }

    // MARK: Moving and copying notes between vaults

    /// What a drop should do, from the keys held while dropping: ⌘ copies; ⇧ (or no key) moves.
    static var dropCopies: Bool { NSEvent.modifierFlags.contains(.command) }

    /// Moves or copies dropped notes into `directory` of `destination`. Notes from the same vault move with link
    /// updates (as before); notes from another vault, or from Finder, are moved or copied with their local images.
    func transfer(_ urls: [URL], to directory: URL, in destination: VaultLocation, copy: Bool) {
        let notes = urls.filter { ["md", "markdown"].contains($0.pathExtension.lowercased()) }
        guard !notes.isEmpty else { return }
        Task {
            var count = 0
            for url in notes {
                let source = vaults.first { url.standardizedFileURL.path.hasPrefix($0.url.standardizedFileURL.path + "/") }
                if source == destination && !copy {
                    move(url, to: directory, root: destination.url)
                    continue
                }
                // From Finder (outside every vault): always a copy, so the original stays where it was.
                let copying = copy || source == nil
                if !copying {
                    guard await prepareForFileChange(url) else { continue }
                }
                do {
                    let target = try await fileService.transfer(url, from: source?.url ?? url.deletingLastPathComponent(),
                                                                to: directory, in: destination.url, copy: copying)
                    if !copying { await forgetMovedNote(url, now: target) }
                    count += 1
                } catch {
                    if !copying { unlock(url) }
                    report(error)
                }
            }
            guard count > 0 else { return }
            await refresh()
            if destination != activeVault, otherVaultFolders[destination.url] != nil { await loadFolders(for: destination) }
            persistWorkspace()
            toast = copy
                ? String(localized: "Copied \(count) notes to “\(destination.name)”")
                : String(localized: "Moved \(count) notes to “\(destination.name)”")
        }
    }

    /// Carries a moved note's history, label, and favorite to its new path and closes its old tab.
    private func forgetMovedNote(_ url: URL, now destination: URL) async {
        do { try await history.move(from: url, to: destination) } catch {
            Log.files.error("History not moved: \(error.localizedDescription, privacy: .public)")
        }
        await clearRecovery(url)
        sessions.removeAll { $0.id == url }
        if selectedURL == url { selectedURL = sessions.last?.id }
        if let item = metadata.removeValue(forKey: url.path) {
            item.path = destination.path
            metadata[destination.path] = item
            do { try container?.mainContext.save() } catch { report(error) }
        }
        if favorites.remove(url.path) != nil { favorites.insert(destination.path) }
        movePathState(from: url.path, to: destination.path)
    }
}
