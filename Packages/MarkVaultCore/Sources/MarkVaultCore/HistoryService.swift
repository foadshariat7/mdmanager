import Foundation
import CryptoKit

/// A stored snapshot of a note.
public struct HistoryVersion: Identifiable, Sendable, Equatable {
    /// The snapshot's file name, unique within a note's history.
    public var id: String { file.lastPathComponent }
    /// Location of the snapshot file in the history folder.
    public let file: URL
    /// When the snapshot was taken, to the millisecond.
    public let date: Date
    /// Why it was taken, e.g. `auto` or a user label (underscores shown as spaces).
    public let reason: String
    /// Snapshot size in bytes.
    public let size: Int
}

/// Keeps plain-text snapshots of notes in Application Support, outside the vault.
/// Each note gets a folder named by a hash of its path; files are `<milliseconds>-<reason>.md`.
public actor HistoryService {
    private let directory: URL
    private let limit: Int

    /// Creates a history store in `directory` that keeps at most `limit` versions per note.
    public init(directory: URL, limit: Int = 200) {
        self.directory = directory
        self.limit = limit
    }

    private func folder(for url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(String(hash.prefix(32)), isDirectory: true)
    }

    /// Stores `text` as a version unless it equals the newest one, or the newest is younger than `minimumInterval`.
    /// Returns true when a version was written.
    @discardableResult
    public func snapshot(_ text: String, for url: URL, reason: String = "auto", minimumInterval: TimeInterval = 0,
                         now: Date = .now) throws -> Bool {
        let existing = try versions(for: url)
        if let latest = existing.first {
            if now.timeIntervalSince(latest.date) < minimumInterval { return false }
            if try read(latest) == text { return false }
        }
        let folder = folder(for: url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(url.standardizedFileURL.path.utf8).write(to: folder.appendingPathComponent("path.txt"), options: .atomic)
        let millis = Int64((now.timeIntervalSince1970 * 1000).rounded())
        let safeReason = reason.filter { $0.isLetter || $0.isNumber || $0 == " " }.replacingOccurrences(of: " ", with: "_")
        let file = folder.appendingPathComponent("\(millis)-\(safeReason.isEmpty ? "auto" : safeReason).md")
        try Data(text.utf8).write(to: file, options: .withoutOverwriting)
        for old in try versions(for: url).dropFirst(limit) { try FileManager.default.removeItem(at: old.file) }
        return true
    }

    /// Newest first.
    public func versions(for url: URL) throws -> [HistoryVersion] {
        let folder = folder(for: url)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return files.compactMap { file -> HistoryVersion? in
            guard file.pathExtension == "md" else { return nil }
            let name = file.deletingPathExtension().lastPathComponent
            let parts = name.split(separator: "-", maxSplits: 1)
            guard let millis = parts.first.flatMap({ Int64($0) }) else { return nil }
            let reason = parts.count > 1 ? parts[1].replacingOccurrences(of: "_", with: " ") : "auto"
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return HistoryVersion(file: file, date: Date(timeIntervalSince1970: Double(millis) / 1000), reason: reason, size: size)
        }.sorted { $0.date > $1.date }
    }

    /// Text of `version`; throws `outsideVault` if its file is not inside the history directory.
    public func read(_ version: HistoryVersion) throws -> String {
        guard version.file.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/") else {
            throw VaultError.outsideVault
        }
        return try String(contentsOf: version.file, encoding: .utf8)
    }

    /// Keeps history attached to a note after it is renamed or moved.
    public func move(from old: URL, to new: URL) throws {
        let source = folder(for: old)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let destination = folder(for: new)
        if FileManager.default.fileExists(atPath: destination.path) {
            for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            where file.pathExtension == "md" {
                let target = destination.appendingPathComponent(file.lastPathComponent)
                if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.moveItem(at: file, to: target) }
            }
            try FileManager.default.removeItem(at: source)
        } else {
            try FileManager.default.moveItem(at: source, to: destination)
        }
        try Data(new.standardizedFileURL.path.utf8).write(to: destination.appendingPathComponent("path.txt"), options: .atomic)
    }
}

/// Line-level diff for showing what changed between two versions.
public enum LineDiff {
    /// Whether a line is unchanged, only in the new text, or only in the old text.
    public enum Kind: Sendable { case same, added, removed }
    /// One line of a diff.
    public struct Line: Sendable, Equatable {
        /// How the line changed.
        public let kind: Kind
        /// The line's text, without its terminator.
        public let text: String
    }

    /// Line diff from `old` to `new` in document order, with removals before additions in each change.
    public static func compare(_ old: String, _ new: String) -> [Line] {
        let before = ProseScanner.lines(of: old).map(String.init)
        let after = ProseScanner.lines(of: new).map(String.init)
        let difference = after.difference(from: before)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.insert(offset)
            }
        }
        var result: [Line] = []
        var i = 0, j = 0
        while i < before.count || j < after.count {
            if i < before.count, removed.contains(i) {
                result.append(Line(kind: .removed, text: before[i]))
                i += 1
            } else if j < after.count, inserted.contains(j) {
                result.append(Line(kind: .added, text: after[j]))
                j += 1
            } else if i < before.count, j < after.count {
                result.append(Line(kind: .same, text: before[i]))
                i += 1
                j += 1
            } else {
                break
            }
        }
        return result
    }
}
