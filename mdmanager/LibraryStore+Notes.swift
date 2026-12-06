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
    /// Notes and resolved links for the graph. With `center`, only notes within `depth` links of it (either direction).
    func graph(center: URL?, depth: Int) -> (nodes: [VaultFile], edges: [(Int, Int)]) {
        var adjacency: [URL: Set<URL>] = [:]
        for (source, links) in outgoingLinks {
            for link in links {
                guard let target = resolve(link.target, from: source), target != source else { continue }
                adjacency[source, default: []].insert(target)
                adjacency[target, default: []].insert(source)
            }
        }
        var included = Set(files.map(\.url))
        if let center {
            var frontier: Set<URL> = [center]
            included = [center]
            for _ in 0..<max(1, depth) {
                frontier = Set(frontier.flatMap { adjacency[$0] ?? [] }).subtracting(included)
                included.formUnion(frontier)
            }
        }
        let nodes = files.filter { included.contains($0.url) }
        let index = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($0.element.url, $0.offset) })
        var edges: [(Int, Int)] = []
        var seen = Set<String>()
        for (source, targets) in adjacency {
            guard let a = index[source] else { continue }
            for target in targets {
                guard let b = index[target], a < b, seen.insert("\(a)-\(b)").inserted else { continue }
                edges.append((a, b))
            }
        }
        return (nodes, edges)
    }

    /// Notes that mention `url`'s title in plain text without linking to it.
    func unlinkedMentions(of url: URL) async -> [(file: VaultFile, mention: MentionFinder.Mention)] {
        let title = url.deletingPathExtension().lastPathComponent
        let linking = Set((backlinks[url] ?? []).map(\.source.url))
        var texts = contents
        for session in sessions { texts[session.id] = session.text }
        let candidates = files.filter { $0.url != url && !linking.contains($0.url) }
            .compactMap { file in texts[file.url].map { (file, $0) } }
        return await Task.detached(priority: .utility) {
            candidates.flatMap { file, text in MentionFinder.mentions(of: title, in: text).prefix(5).map { (file, $0) } }
        }.value
    }

    /// Turns one plain mention into a wiki link (a version of the note is saved first).
    func link(_ mention: MentionFinder.Mention, in file: VaultFile, to title: String) async {
        guard let root = activeVault?.url else { return }
        do {
            if let session = sessions.first(where: { $0.id == file.url }) {
                await session.snapshot(session.text, reason: "Before link update")
                session.edit(MentionFinder.linking(mention, to: title, in: session.text))
            } else {
                let snapshot = try await fileService.read(file.url, root: root)
                // The mention must still be where it was found.
                guard NSMaxRange(mention.range) <= (snapshot.text as NSString).length,
                      (snapshot.text as NSString).substring(with: mention.range).lowercased() == title.lowercased()
                        || (snapshot.text as NSString).substring(with: mention.range)
                            .compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                else { toast = String(localized: "That note changed. Try again."); return }
                try await history.snapshot(snapshot.text, for: file.url, reason: "Before link update")
                _ = try await fileService.save(MentionFinder.linking(mention, to: title, in: snapshot.text), at: file.url,
                                               root: root, expected: snapshot.data, hadBOM: snapshot.hadBOM)
                scheduleRefresh()
            }
            toast = String(localized: "Linked in \(file.title)")
        } catch { report(error) }
    }

    /// Handles a link clicked in the preview.
    func followLink(_ url: URL, from source: URL) {
        let session = sessions.first { $0.id == source }
        switch url.scheme {
        case "vault-copy": if let session { copyBlock(url, in: session) }
        case "vault-task": if let session { toggleTaskLink(url, in: session) }
        case "vault-tag":
            let raw = String(url.absoluteString.dropFirst("vault-tag:".count))
            tagFilter = raw.removingPercentEncoding ?? raw
            folderFilter = nil
            section = .all
        case WikiLinks.scheme: openOrCreateNote(url, from: source)
        default: break
        }
    }

    /// `vault-copy:KIND-INDEX`: copies one code block, table, or section of the note.
    func copyBlock(_ url: URL, in session: DocumentSession) {
        let parts = url.absoluteString.dropFirst("vault-copy:".count).split(separator: "-")
        guard parts.count == 2, let kind = BlockExtractor.Kind(rawValue: String(parts[0])), let index = Int(parts[1]),
              let text = BlockExtractor.source(of: kind, index: index, in: session.text) else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        switch kind {
        case .code: toast = String(localized: "Code copied")
        case .table: toast = String(localized: "Table copied")
        case .section: toast = String(localized: "Section copied")
        }
    }

    /// `vault-task:LINE-HASH`: toggles a checkbox, only if that line still holds the same task.
    func toggleTaskLink(_ url: URL, in session: DocumentSession) {
        let parts = url.absoluteString.dropFirst("vault-task:".count).split(separator: "-", maxSplits: 1)
        guard let line = parts.first.flatMap({ Int($0) }), !session.isReadOnly else { return }
        let hash = parts.count > 1 ? String(parts[1]) : nil
        if let updated = TaskParser.toggle(session.text, line: line, expectedHash: hash) {
            session.edit(updated)
        } else {
            toast = String(localized: "The note changed. Click the checkbox again.")
        }
    }

    /// Opens the linked note, or offers to create it next to the current note.
    func openOrCreateNote(_ url: URL, from source: URL) {
        let raw = String(url.absoluteString.dropFirst(WikiLinks.scheme.count + 1))
        let target = raw.removingPercentEncoding ?? raw
        if let destination = resolve(target, from: source) {
            Task { await open(destination) }
            return
        }
        let name = (WikiLinks.stripAnchor(target) as NSString).lastPathComponent
        let title = name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(title)” doesn’t exist yet")
        alert.informativeText = String(localized: "Create it next to this note?")
        alert.addButton(withTitle: String(localized: "Create Note"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, let root = activeVault?.url else { return }
        Task {
            do {
                let created = try await fileService.create(title, text: "# \(title)\n\n", in: source.deletingLastPathComponent(),
                        root: root)
                await refresh()
                await open(created)
            } catch { report(error) }
        }
    }

    /// Opens a note and scrolls editor and preview to a source line.
    func open(_ url: URL, line: Int) async {
        await open(url)
        sessions.first { $0.id == url }?.reveal(line: line)
    }

    func open(_ url: URL) async { await open(url, select: true) }

    func open(_ url: URL, select: Bool) async {
        if sessions.contains(where: { $0.id == url }) { if select { selectedURL = url }; return }
        guard let vault = vaults.first(where: { url.path.hasPrefix($0.url.path + "/") }) else { return }
        do {
            let snapshot = try await fileService.read(url, root: vault.url)
            let session = DocumentSession(url: url, root: vault.url, snapshot: snapshot, files: fileService, recovery: recovery,
                    history: history)
            session.defaultDirection = defaultDirection
            session.isWriteProtected = !FileManager.default.isWritableFile(atPath: url.path)
                || !FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
            session.defaultGoal = defaultNoteGoal
            session.onWordsWritten = { [weak self] in self?.recordWords($0) }
            session.setNoteKeys(noteKeys)
            session.onTextChange = { [weak self] in self?.scheduleLiveIndex($0) }
            session.configure(options: renderOptions)
            await session.recoverIfNeeded()
            if let saved = (UserDefaults.standard.dictionary(forKey: "tabModes") as? [String: String])?[url.path],
               let mode = WorkspaceMode(rawValue: saved) { session.mode = mode }
            sessions.append(session)
            persistWorkspace()
            if select { selectedURL = url }
            UserDefaults.standard.set(url.path, forKey: "lastNote")
            let item = record(url)
            item.lastOpened = .now
            recent.insert(url.path)
            try container?.mainContext.save()
        } catch { report(error) }
    }

    func close(_ session: DocumentSession) async {
        if secondaryURL == session.id { secondaryURL = nil }
        guard await session.flush() else { errorMessage = String(localized: "Resolve this note’s save issue before closing it."); return }
        sessions.removeAll { $0.id == session.id }
        persistWorkspace()
        if selectedURL == session.id { selectedURL = sessions.last?.id }
    }

    /// Searches notes with filters (`tag:`, `path:`, `modified:`, `has:`, `title:`, `"phrase"`, `-word`).
    func search() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, activeVault != nil else { searchHits = nil; isSearching = false; return }
        let parsed = SearchQuery.parse(text)
        // Open notes are searched with their unsaved text.
        var texts = contents
        for session in sessions { texts[session.id] = session.text }
        let documents = files.map {
            SearchDocument(url: $0.url, title: $0.title, relativePath: $0.relativePath, text: texts[$0.url] ?? "",
                           tags: tagsByFile[$0.url] ?? [], modified: $0.modified)
        }
        let index = files.count > Self.indexedSearchThreshold ? searchIndex : nil
        let open = Set(sessions.map(\.id))
        isSearching = true
        searchTask = Task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            var candidates = documents
            if let index, let paths = try? await index.candidates(for: parsed) {
                let set = Set(paths)
                candidates = documents.filter { set.contains($0.url.path) || open.contains($0.url) }
            }
            // Flags only the library knows: is:orphan and is:favorite.
            if parsed.has.contains("orphan") {
                let orphans = orphanURLs()
                candidates = candidates.filter { orphans.contains($0.url) }
            }
            if parsed.has.contains("favorite") || parsed.has.contains("favourite") || parsed.has.contains("starred") {
                let starred = favorites
                candidates = candidates.filter { starred.contains($0.url.path) }
            }
            let pool = candidates
            let hits = await Task.detached(priority: .userInitiated) { SearchEngine.search(parsed, in: pool) }.value
            guard !Task.isCancelled else { return }
            searchHits = Dictionary(uniqueKeysWithValues: hits.enumerated().map { ($0.element.url, (rank: $0.offset, hit: $0.element)) })
            isSearching = false
        }
    }

    func record(_ url: URL) -> NoteMetadata {
        if let existing = metadata[url.path] { return existing }
        let new = NoteMetadata(path: url.path)
        metadata[url.path] = new
        container?.mainContext.insert(new)
        return new
    }

    func setLabel(_ label: LabelColor?, for url: URL) {
        let item = record(url)
        item.color = label?.rawValue ?? ""
        labels[url.path] = label
        FinderTags.apply(label, to: url)
        do { try container?.mainContext.save() } catch { report(error) }
    }

    /// Places `moved` notes just before `target` in the custom order (switching to it if needed).
    func arrange(_ moved: [URL], before target: URL) {
        if sortOrder != .custom { sortOrder = .custom }
        var order = visibleFiles.map(\.url).filter { !moved.contains($0) }
        let index = order.firstIndex(of: target) ?? order.endIndex
        order.insert(contentsOf: moved.filter { url in files.contains { $0.url == url } }, at: index)
        for (position, url) in order.enumerated() {
            record(url).sortIndex = Double(position)
            customOrder[url.path] = Double(position)
        }
        do { try container?.mainContext.save() } catch { report(error) }
    }

    /// Keeps per-note state (labels, custom order) attached when a note's path changes.
    func movePathState(from old: String, to new: String) {
        if let label = labels.removeValue(forKey: old) { labels[new] = label }
        if let index = customOrder.removeValue(forKey: old) { customOrder[new] = index }
    }

    func toggleFavorite(_ url: URL) {
        let item = record(url)
        item.favorite.toggle()
        if item.favorite { favorites.insert(url.path) } else { favorites.remove(url.path) }
        do { try container?.mainContext.save() } catch { report(error) }
    }

    func promptForNote(template: String = "# {{title}}\n\n", in folderPath: String? = nil, suggestedName: String? = nil) {
        guard let root = activeVault?.url else { return }
        let directory = folderPath.map { root.appendingPathComponent($0, isDirectory: true) } ?? currentFolderURL ?? root
        let place = directory == root ? (activeVault?.name ?? "") : directory.lastPathComponent
        guard let name = askForName(title: String(localized: "A new thought"),
                                    message: String(localized: "Give your note a name. It will be saved in “\(place)”."),
                                    initial: suggestedName ?? String(localized: "Untitled"),
                                    confirm: String(localized: "Create Note")) else { return }
        let content = TemplateEngine.expand(template, title: name, clipboard: NSPasteboard.general.string(forType: .string) ?? "")
        Task {
            do {
                let url = try await fileService.create(name, text: content, in: directory, root: root)
                await refresh()
                await open(url)
                session?.mode = .split
            } catch { report(error) }
        }
    }

    /// Starts a new note from a note in the templates folder.
    func newNote(fromTemplate file: VaultFile) {
        Task {
            guard let root = activeVault?.url else { return }
            do {
                let text = try await fileService.read(file.url, root: root).text
                promptForNote(template: text)
            } catch { report(error) }
        }
    }

    /// Creates the templates folder with a starter template, then shows it.
    func createTemplatesFolder() {
        guard let root = activeVault?.url else { return }
        Task {
            do {
                let name = try FileService.validName(templatesFolder.isEmpty ? "Templates" : templatesFolder)
                let folder = root.appendingPathComponent(name, isDirectory: true)
                if !FileManager.default.fileExists(atPath: folder.path) {
                    _ = try await fileService.createFolder(name, in: root, root: root)
                }
                let sample = "# {{title}}\n\nCreated {{date}} at {{time}}\n\n## Notes\n\n"
                let url = try await fileService.create("Example template", text: sample, in: folder, root: root)
                await refresh()
                folderFilter = name
                section = .all
                await open(url)
            } catch { report(error) }
        }
    }

    /// Opens today's note in the daily folder, creating it (from Templates/Daily.md if present) when missing.
    func openDailyNote(for date: Date = .now) {
        guard let root = activeVault?.url else { return }
        Task {
            do {
                let folderName = try FileService.validName(dailyFolder.isEmpty ? "Daily" : dailyFolder)
                let folder = root.appendingPathComponent(folderName, isDirectory: true)
                let name = DailyNote.name(for: date)
                let url = folder.appendingPathComponent(name + ".md")
                if !FileManager.default.fileExists(atPath: url.path) {
                    if !FileManager.default.fileExists(atPath: folder.path) {
                        _ = try await fileService.createFolder(folderName, in: root, root: root)
                    }
                    var template = DailyNote.defaultTemplate
                    if let custom = templates.first(where: { WikiLinks.key($0.title) == WikiLinks.key("Daily") }) {
                        template = try await fileService.read(custom.url, root: root).text
                    }
                    _ = try await fileService.create(name, text: TemplateEngine.expand(template, title: name), in: folder, root: root)
                    await refresh()
                }
                await open(url)
            } catch { report(error, context: String(localized: "Today’s note could not be opened.")) }
        }
    }

    /// Shows a small modal name prompt; returns nil on cancel.
    func askForName(title: String, message: String = "", initial: String, confirm: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 26)
        field.baseWritingDirection = .natural
        alert.accessoryView = field
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }
}
