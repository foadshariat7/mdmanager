import os
import AppKit
import Foundation
import Observation
import SwiftData
import UniformTypeIdentifiers
import OSLog
import CryptoKit
import MarkVaultCore

extension LibraryStore {
    var secondarySession: DocumentSession? {
        guard let secondaryURL, secondaryURL != selectedURL else { return nil }
        return sessions.first { $0.id == secondaryURL }
    }
    /// Tabs in display order: pinned first.
    var orderedSessions: [DocumentSession] {
        sessions.filter { pinnedTabs.contains($0.id.path) } + sessions.filter { !pinnedTabs.contains($0.id.path) }
    }

    func togglePin(_ session: DocumentSession) {
        if pinnedTabs.remove(session.id.path) == nil { pinnedTabs.insert(session.id.path) }
        persistWorkspace()
    }

    func openInSecondPane(_ url: URL) {
        Task {
            await open(url, select: false)
            secondaryURL = url
        }
    }

    func closeOtherTabs(keeping session: DocumentSession) {
        Task {
            for other in sessions where other.id != session.id && !pinnedTabs.contains(other.id.path) { await close(other) }
        }
    }

    func persistWorkspace() {
        UserDefaults.standard.set(sessions.map { $0.id.path }, forKey: "openTabs")
        UserDefaults.standard.set(Array(pinnedTabs), forKey: "pinnedTabs")
        UserDefaults.standard.set(secondaryURL?.path, forKey: "secondaryNote")
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: sessions.map { ($0.id.path, $0.mode.rawValue) }), forKey: "tabModes")
        UserDefaults.standard.set(theme.rawValue, forKey: "theme")
        UserDefaults.standard.set(fontSize, forKey: "fontSize")
    }

    func move(_ url: URL) {
        guard let root = activeVault?.url else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Move note to folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = root
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        move(url, to: directory, root: root)
    }

    func move(_ url: URL, to directory: URL, root: URL) {
        Task {
            guard await prepareForFileChange(url) else { return }
            do {
                let destination = try await fileService.move(url, to: directory, root: root)
                guard destination != url else { unlock(url); return }
                try await history.move(from: url, to: destination)
                await clearRecovery(url)
                sessions.removeAll { $0.id == url }
                let item = record(url)
                metadata.removeValue(forKey: url.path)
                item.path = destination.path
                metadata[destination.path] = item
                if favorites.remove(url.path) != nil { favorites.insert(destination.path) }
                movePathState(from: url.path, to: destination.path)
                try container?.mainContext.save()
                let updated = await updateLinks(moves: [url: destination])
                await refresh()
                await open(destination)
                persistWorkspace()
                linkToast(String(localized: "Note moved"), updated: updated)
            } catch { unlock(url); report(error) }
        }
    }

    func report(_ error: Error, context: String = "") {
        logger.error("\(error.localizedDescription, privacy: .public)")
        errorMessage = context.isEmpty ? error.localizedDescription : context + "\n" + error.localizedDescription
    }
}
