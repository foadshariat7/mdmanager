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
    // MARK: Links

    /// Resolves a link target the way Obsidian-style vaults do: relative path first, then vault path, then title.
    func resolve(_ target: String, from source: URL, in fileList: [VaultFile]? = nil) -> URL? {
        guard let root = activeVault?.url else { return nil }
        if let fileList { return LinkIndex(files: fileList, root: root).resolve(target, from: source) }
        return (linkIndex ?? LinkIndex(files: files, root: root)).resolve(target, from: source)
    }

    func buildBacklinks() -> [URL: [Backlink]] {
        var result: [URL: [Backlink]] = [:]
        let byURL = Dictionary(uniqueKeysWithValues: files.map { ($0.url, $0) })
        for (source, links) in outgoingLinks {
            guard let file = byURL[source] else { continue }
            let lines = ProseScanner.lines(of: contents[source] ?? "")
            for link in links {
                guard let target = resolve(link.target, from: source), target != source else { continue }
                let context = lines.indices.contains(link.line - 1) ? String(lines[link.line - 1]).trimmingCharacters(in: .whitespaces) : ""
                result[target, default: []].append(Backlink(source: file, line: link.line, context: context))
            }
        }
        return result.mapValues { $0.sorted { $0.source.title.localizedStandardCompare($1.source.title) == .orderedAscending } }
    }

    /// After notes move, rewrites links that pointed at them (and relative links inside moved notes).
    /// Resolution uses the file list from before the move. Returns how many notes were changed.
    func updateLinks(moves: [URL: URL]) async -> Int {
        guard let root = activeVault?.url, !moves.isEmpty else { return 0 }
        let before = files
        let plan = LinkUpdatePlan(moves: moves, files: before, root: root)
        let movedTitles = Set(moves.keys.map { WikiLinks.key($0.deletingPathExtension().lastPathComponent) })
        let movedNames = Set(moves.keys.map(\.lastPathComponent))
        var changed = 0
        var failures: [String] = []
        for file in before {
            let oldSource = file.url
            let newSource = moves[oldSource] ?? oldSource
            let session = sessions.first { $0.id == oldSource || $0.id == newSource }
            // Cheap filter: skip notes that cannot mention a moved note (moved notes are always checked).
            if moves[oldSource] == nil, session == nil, let cached = contents[oldSource] {
                let mentions = movedNames.contains { cached.contains($0) ||
                        cached.contains($0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0) }
                    || (cached.contains("[[") && movedTitles.contains { title in
                        WikiLinks.links(in: cached).contains { WikiLinks.key(($0.target as NSString).lastPathComponent) == title }
                    })
                if !mentions { continue }
            }
            do {
                let snapshot = session == nil ? try await fileService.read(newSource, root: root) : nil
                guard let text = session?.text ?? snapshot?.text else { continue }
                let updated = plan.updatedText(text, oldSource: oldSource)
                guard updated != text else { continue }
                if let session {
                    await session.snapshot(text, reason: "Before link update")
                    session.edit(updated)
                } else if let snapshot {
                    try await history.snapshot(text, for: newSource, reason: "Before link update")
                    _ = try await fileService.save(updated, at: newSource, root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
                }
                changed += 1
            } catch {
                failures.append(newSource.deletingPathExtension().lastPathComponent)
                logger.error("Link update skipped a note: \(error.localizedDescription, privacy: .public)")
            }
        }
        if !failures.isEmpty {
            errorMessage = String(localized: "Links could not be updated in: \(failures.joined(separator: ", ")). Those notes were left unchanged.")
        }
        return changed
    }

    func linkToast(_ base: String, updated: Int) {
        toast = updated == 0 ? base
            : updated == 1 ? String(localized: "\(base) · links updated in 1 note")
            : String(localized: "\(base) · links updated in \(updated) notes")
    }

    /// Checks or unchecks a task in its note, in the editor if the note is open, otherwise on disk.
    func toggleTask(_ task: TaskItem) {
        if let session = sessions.first(where: { $0.id == task.url }) {
            guard !session.isReadOnly else { return }
            if let updated = TaskParser.toggle(session.text, line: task.line, expectedHash: task.lineHash) {
                session.edit(updated)
            } else {
                toast = String(localized: "That task changed. The list has been updated.")
            }
            return
        }
        guard let root = activeVault?.url else { return }
        Task {
            do {
                let snapshot = try await fileService.read(task.url, root: root)
                guard let updated = TaskParser.toggle(snapshot.text, line: task.line, expectedHash: task.lineHash) else {
                    errorMessage = String(localized: "That task moved. The list has been refreshed.")
                    await refresh()
                    return
                }
                _ = try await fileService.save(updated, at: task.url, root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
                contents[task.url] = updated
                indexedTasks = indexedTasks.filter { $0.url != task.url } + TaskParser.tasks(in: updated, url: task.url)
            } catch { report(error) }
        }
    }

    /// Creates `Inbox/2026-11-08 1430 First words.md` holding the capture.
    func captureAsNote(_ entry: String, asTask: Bool, folderName: String, root: URL) async -> Bool {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = root.appendingPathComponent(folderName, isDirectory: true)
        let stamp = DailyNote.name(for: .now) + " " + Date.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            .replacingOccurrences(of: ":", with: "")
        let firstWords = text.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
            .filter { !"/:\\".contains($0) }
        let name = (stamp + " " + firstWords).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let body = asTask ? "- [ ] " + text + "\n" : text + "\n"
        do {
            if !FileManager.default.fileExists(atPath: folder.path) {
                _ = try await fileService.createFolder(folderName, in: root, root: root)
            }
            var attempt = 1
            while true {
                do {
                    _ = try await fileService.create(attempt == 1 ? name : "\(name) \(attempt)", text: body, in: folder, root: root)
                    break
                } catch CocoaError.fileWriteFileExists where attempt < 50 { attempt += 1 }
            }
            toast = String(localized: "Saved to \(folderName)")
            scheduleRefresh()
            return true
        } catch {
            report(error, context: String(localized: "Your capture was not saved."))
            return false
        }
    }

    /// The vault quick capture writes to: the chosen one if it is still available, otherwise the open vault.
    var captureVault: VaultLocation? {
        vaults.first { !captureVaultPath.isEmpty && $0.url.path == captureVaultPath } ?? activeVault
    }

    func capture(_ entry: String, asTask: Bool) async -> Bool {
        guard let root = captureVault?.url, !entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let title: String
        do {
            title = try FileService.validName(inboxName.isEmpty ? "Inbox" : inboxName)
        } catch {
            report(error, context: String(localized: "Check the inbox name in Settings."))
            return false
        }
        if captureAsSeparateNotes { return await captureAsNote(entry, asTask: asTask, folderName: title, root: root) }
        let inbox = root.appendingPathComponent(title + ".md")
        do {
            if let session = sessions.first(where: { $0.id.standardizedFileURL == inbox.standardizedFileURL }) {
                guard session.conflict == nil, !session.isReadOnly else {
                    errorMessage = String(localized: "“\(title)” has changes to resolve first. Your capture was not saved.")
                    return false
                }
                session.edit(Inbox.appending(entry, asTask: asTask, to: session.text, title: title))
                guard await session.flush() else {
                    errorMessage = String(localized: "“\(title)” could not be saved: \(session.saveProblem) Your capture is in the open note.")
                    return false
                }
            } else if FileManager.default.fileExists(atPath: inbox.path) {
                let snapshot = try await fileService.read(inbox, root: root)
                _ = try await fileService.save(Inbox.appending(entry, asTask: asTask, to: snapshot.text, title: title), at: inbox,
                                               root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
            } else {
                _ = try await fileService.create(title, text: Inbox.appending(entry, asTask: asTask, to: nil, title: title), in: root)
            }
            toast = asTask ? String(localized: "Task added to \(title)") : String(localized: "Added to \(title)")
            scheduleRefresh()
            return true
        } catch {
            report(error, context: String(localized: "Your capture was not saved."))
            return false
        }
    }
}
