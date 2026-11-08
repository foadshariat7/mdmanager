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
    // MARK: Writing goals and streaks

    enum FocusDimming: String, CaseIterable { case off, paragraph, sentence }
    var wordsToday: Int { writingLog[WritingStats.dayKey(.now)] ?? 0 }
    var streak: Int { WritingStats.streak(log: writingLog, threshold: max(1, dailyWordGoal)) }

    func recordWords(_ count: Int) {
        let key = WritingStats.dayKey(.now)
        writingLog[key, default: 0] += count
        if writingLog.count > 400, let oldest = writingLog.keys.sorted().first { writingLog.removeValue(forKey: oldest) }
        UserDefaults.standard.set(writingLog, forKey: "writingLog")
    }
    /// Focus or reader mode: library, toolbars, and panels are hidden.
    var isDistractionFree: Bool { focusMode || readerMode }

    /// How notes are rendered in the preview right now.
    var renderOptions: RenderOptions {
        var options = RenderOptions()
        options.theme = theme
        options.fontSize = fontSize
        options.lineHeight = lineHeight
        options.contentWidth = Int(readerMode ? max(contentWidth, 820) : contentWidth)
        options.font = previewFont
        options.customCSS = customCSS
        options.scripts = true
        options.digits = digits
        options.remoteImages = remoteImages
        return options
    }

    func applyRenderOptions() {
        let options = renderOptions
        sessions.forEach { $0.configure(options: options) }
    }
    /// Every task in the vault; open notes contribute their live (possibly unsaved) text.
    var allTasks: [TaskItem] {
        let open = Set(sessions.map(\.id))
        let templateURLs = Set(templates.map(\.url))
        let all = indexedTasks.filter { !open.contains($0.url) } + sessions.flatMap { TaskParser.tasks(in: $0.text, url: $0.id) }
        // Template placeholders and empty "- [ ]" lines are not real tasks.
        return all.filter { !templateURLs.contains($0.url) && !$0.text.isEmpty }
    }
    /// Tags with how many notes use them; nested tags like `project/alpha` are kept whole.
    var tagCounts: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for tags in tagsByFile.values { for tag in tags { counts[tag, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
    }
    var tags: [String] { tagCounts.map(\.tag) }
    var session: DocumentSession? { sessions.first { $0.id == selectedURL } }
    var visibleFiles: [VaultFile] {
        let result = files.filter { file in
            if let folderFilter, !file.relativePath.hasPrefix(folderFilter + "/") { return false }
            if let tagFilter, !(tagsByFile[file.url] ?? []).contains(where: { $0 == tagFilter || $0.hasPrefix(tagFilter + "/") }) {
                return false
            }
            if let searchHits, searchHits[file.url] == nil { return false }
            if let labelFilter, labels[file.url.path] != labelFilter { return false }
            switch section {
            case .all: return true
            case .favorites: return favorites.contains(file.url.path)
            case .recent: return recent.contains(file.url.path)
            case .tasks: return taskFiles.contains(file.url)
            }
        }
        if let searchHits { return result.sorted { (searchHits[$0.url]?.rank ?? .max) < (searchHits[$1.url]?.rank ?? .max) } }
        switch sortOrder {
        case .name: return result
        case .modified: return result.sorted { $0.modified > $1.modified }
        case .size: return result.sorted { $0.size > $1.size }
        case .custom:
            // Arranged notes first in their order; the rest keep name order after them.
            return result.enumerated().sorted { lhs, rhs in
                let left = customOrder[lhs.element.url.path] ?? Double(1_000_000 + lhs.offset)
                let right = customOrder[rhs.element.url.path] ?? Double(1_000_000 + rhs.offset)
                return left < right
            }.map(\.element)
        }
    }
}
