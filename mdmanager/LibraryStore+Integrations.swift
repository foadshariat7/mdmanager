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
    var gitChangeCount: Int { gitStates.count }

    func refreshGit() async {
        guard let root = activeVault?.url, !(activeVault?.isGuide ?? true) else {
            isGitRepository = false; gitStates = [:]; return
        }
        isGitRepository = await GitService.isRepository(root)
        do { gitStates = isGitRepository ? try await GitService.status(root) : [:] } catch {
            Log.git.error("git status failed: \(error.localizedDescription, privacy: .public)")
            gitStates = [:]
        }
    }

    func commitChanges() {
        guard let root = activeVault?.url, isGitRepository else { return }
        guard let message = askForName(title: String(localized: "Commit changes"),
                                       message: String(localized: "\(gitChangeCount) changed files in this vault"),
                                       initial: String(localized: "Update notes"), confirm: String(localized: "Commit")),
              !message.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task {
            _ = await flushAll()
            do {
                try await GitService.commit(root, message: message, name: gitName, email: gitEmail)
                toast = String(localized: "Committed")
            } catch { report(error) }
            await refreshGit()
        }
    }

    func runSmartTool(_ action: SmartTools.Action) {
        guard smartToolsEnabled, let session else { return }
        let text = session.text
        let tags = self.tags
        Task { smartResult = await SmartTools.run(action, text: text, vaultTags: tags) }
    }

    // MARK: Smart drop

    /// Turns dropped items into notes in the folder being viewed: Markdown/text files are copied in,
    /// images and PDFs go to assets/ with a note that shows or links them, web links become link notes.
    func importDropped(_ urls: [URL]) {
        guard let root = activeVault?.url, let folder = currentFolderURL else { return }
        Task {
            var created = 0
            for url in urls {
                do {
                    let ext = url.pathExtension.lowercased()
                    if url.isFileURL {
                        let name = url.deletingPathExtension().lastPathComponent
                        if ["md", "markdown", "txt", "text"].contains(ext) {
                            let data = try Data(contentsOf: url)
                            // Not UTF-8: read as Latin-1, which accepts every byte, rather than inserting replacement characters.
                            let text = String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1) ?? ""
                            _ = try await fileService.create(name, text: text, in: folder, root: root)
                        } else if ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "pdf", "tif", "tiff"].contains(ext) {
                            let note = folder.appendingPathComponent(name + ".md")
                            let path = try await fileService.saveAsset(try Data(contentsOf: url), name: name, fileExtension: ext,
                                                                       beside: note, root: root)
                            let link = ext == "pdf" ? "[\(url.lastPathComponent)](\(path))" : "![\(name)](\(path))"
                            let body = "# \(name)\n\n\(link)\n"
                            _ = try await fileService.create(name, text: body, in: folder, root: root)
                        } else { continue }
                    } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                        let last = url.deletingPathExtension().lastPathComponent
                        let title = ((url.host() ?? "Link") + (last.isEmpty || last == "/" ? "" : " " + last))
                            .replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: ":", with: " ")
                        let body = "# \(title)\n\n<\(url.absoluteString)>\n\nSaved \(DailyNote.name(for: .now)).\n"
                        _ = try await fileService.create(title, text: body, in: folder, root: root)
                    } else { continue }
                    created += 1
                } catch {
                    report(error, context: String(localized: "“\(url.lastPathComponent)” could not be added."))
                }
            }
            if created > 0 {
                toast = created == 1 ? String(localized: "Added 1 note") : String(localized: "Added \(created) notes")
                await refresh()
            }
        }
    }
}
