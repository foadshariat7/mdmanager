import Foundation
import CryptoKit

/// A note as read from disk: decoded text plus the exact bytes, for conflict checks on save.
public struct FileSnapshot: Sendable {
    /// File contents decoded as UTF-8, without any byte order mark.
    public let text: String
    /// Raw file bytes, BOM included; pass them as `expected` when saving.
    public let data: Data
    /// Whether the file started with a UTF-8 byte order mark, so saving can keep it.
    public let hadBOM: Bool
}

/// Serializes app file operations and checks disk revisions inside coordinated writes.
public actor FileService {
    /// Creates a file service; calls on one instance run one at a time.
    public init() {}

    /// Throws `VaultError.outsideVault` unless `url`, with symlinks resolved, is strictly inside `root`.
    public func validate(_ url: URL, root: URL) throws {
        guard Self.canonicalPath(url).hasPrefix(Self.canonicalPath(root) + "/") else { throw VaultError.outsideVault }
    }

    /// The path with symlinks resolved, also for items that do not exist yet: the deepest existing folder is
    /// resolved and the rest appended. (Resolving a missing path directly keeps prefixes such as `/private`
    /// that an existing path loses, so the two would not compare equal.)
    static func canonicalPath(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var tail: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            tail.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath().standardizedFileURL
        for component in tail { resolved.appendPathComponent(component) }
        let path = resolved.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Every `.md` and `.markdown` file under `root`, sorted by title; skips hidden files, packages, and symlinks. Supports cancellation.
    public func list(_ root: URL) throws -> [VaultFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, error in
                enumerationError = error
                return false
            }) else { throw VaultError.missingFile }
        var result: [VaultFile] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            guard values.isRegularFile == true, ["md", "markdown"].contains(url.pathExtension.lowercased()) else { continue }
            try validate(url, root: root)
            result.append(VaultFile(url: url, title: url.deletingPathExtension().lastPathComponent,
                relativePath: Self.relativePath(of: url, in: root),
                modified: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0))
        }
        if let enumerationError { throw enumerationError }
        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Reads a note inside `root`, stripping a UTF-8 BOM from the text; throws `invalidEncoding` for non-UTF-8 data.
    public func read(_ url: URL, root: URL) throws -> FileSnapshot {
        try validate(url, root: root)
        let data = try Data(contentsOf: url)
        let bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        guard let text = String(data: bom ? Data(data.dropFirst(3)) : data, encoding: .utf8) else { throw VaultError.invalidEncoding }
        return FileSnapshot(text: text, data: data, hadBOM: bom)
    }

    /// Atomically writes `text` (with a BOM if `hadBOM`) only if the file still equals `expected`, else throws `conflict`.
    public func save(_ text: String, at url: URL, root: URL, expected: Data, hadBOM: Bool = false) throws -> Data {
        try validate(url, root: root)
        guard try Data(contentsOf: url) == expected else { throw VaultError.conflict }
        let output = (hadBOM ? Data([0xEF, 0xBB, 0xBF]) : Data()) + Data(text.utf8)
        var coordinationError: NSError?
        var operationError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { coordinatedURL in
            do {
                let disk = try Data(contentsOf: coordinatedURL)
                guard disk == expected else { throw VaultError.conflict }
                guard FileManager.default.isWritableFile(atPath: coordinatedURL.path) else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try output.write(to: coordinatedURL, options: .atomic)
            } catch { operationError = error }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
        return output
    }

    /// Path of `url` relative to `root`, robust to symlinked prefixes such as /var → /private/var.
    public static func relativePath(of url: URL, in root: URL) -> String {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let parts = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard parts.count > base.count, Array(parts.prefix(base.count)) == base else { return "" }
        return parts.dropFirst(base.count).joined(separator: "/")
    }

    /// Returns a trimmed single path component, or throws for names that could escape or hide.
    public static func validName(_ name: String) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix("."), !clean.contains("/"), !clean.contains(":"),
              !clean.contains("\\") else { throw VaultError.invalidName }
        return clean
    }

    /// Validates a directory that may be the vault root itself.
    private func validateDirectory(_ directory: URL, root: URL) throws {
        let resolvedRoot = Self.canonicalPath(root), resolved = Self.canonicalPath(directory)
        guard resolved == resolvedRoot || resolved.hasPrefix(resolvedRoot + "/") else { throw VaultError.outsideVault }
    }

    /// Creates a note in `directory`, which must be the vault `root` or inside it.
    public func create(_ name: String, text: String, in directory: URL, root: URL? = nil) throws -> URL {
        let clean = try Self.validName(name)
        let lower = clean.lowercased()
        let filename = lower.hasSuffix(".md") || lower.hasSuffix(".markdown") ? clean : clean + ".md"
        try validateDirectory(directory, root: root ?? directory)
        let url = directory.appendingPathComponent(filename)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Renames a note in its folder, adding the old extension unless `name` ends in `.md` or `.markdown`; never overwrites.
    public func rename(_ url: URL, to name: String, root: URL) throws -> URL {
        let clean = try Self.validName(name)
        let lower = clean.lowercased()
        let filename = lower.hasSuffix(".md") || lower.hasSuffix(".markdown") ? clean : clean + "." + url.pathExtension
        let destination = url.deletingLastPathComponent().appendingPathComponent(filename)
        try validate(url, root: root)
        try validateDirectory(destination.deletingLastPathComponent(), root: root)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// Vault-relative paths of image and PDF files (for the link doctor).
    public func listAssets(_ root: URL) throws -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { throw VaultError.missingFile }
        let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "tif", "tiff", "pdf"]
        var result: [String] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            guard values.isRegularFile == true, extensions.contains(url.pathExtension.lowercased()) else { continue }
            result.append(Self.relativePath(of: url, in: root))
        }
        return result.sorted()
    }

    /// Relative paths of every visible, non-symlinked folder in the vault, including empty ones.
    public func folders(_ root: URL) throws -> [String] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { throw VaultError.missingFile }
        var result: [String] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            guard values.isDirectory == true, values.isPackage != true else { continue }
            let relative = Self.relativePath(of: url, in: root)
            if !relative.isEmpty { result.append(relative) }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Creates the folder `name` in `parent`, which must be in the vault, and returns its URL; fails if it exists.
    public func createFolder(_ name: String, in parent: URL, root: URL) throws -> URL {
        let clean = try Self.validName(name)
        try validateDirectory(parent, root: root)
        let url = parent.appendingPathComponent(clean, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// Saves an image (or other attachment) into an `assets` folder beside `note` and returns the Markdown path
    /// relative to the note, e.g. `assets/pasted-2026-11-08-1.png`. Never overwrites an existing file.
    public func saveAsset(_ data: Data, name: String, fileExtension: String, beside note: URL, root: URL) throws -> String {
        let directory = note.deletingLastPathComponent()
        try validateDirectory(directory, root: root)
        let assets = directory.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let ext = fileExtension.lowercased().filter { $0.isLetter || $0.isNumber }
        var base = String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if base.isEmpty { base = "image" }
        for attempt in 1...10_000 {
            let filename = (attempt == 1 ? base : "\(base)-\(attempt)") + "." + (ext.isEmpty ? "png" : ext)
            let url = assets.appendingPathComponent(filename)
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            try data.write(to: url, options: .withoutOverwriting)
            return "assets/" + (filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? filename)
        }
        throw VaultError.invalidName
    }

    /// Renames a folder in place and returns its new URL; fails if the name is invalid or already taken.
    public func renameFolder(_ url: URL, to name: String, root: URL) throws -> URL {
        let clean = try Self.validName(name)
        try validate(url, root: root)
        let destination = url.deletingLastPathComponent().appendingPathComponent(clean, isDirectory: true)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// Moves an item in the vault to the Trash and returns its new location, for undo.
    public func trash(_ url: URL, root: URL) throws -> URL {
        try validate(url, root: root)
        var destination: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
        guard let destination else { throw VaultError.missingFile }
        return destination as URL
    }

    /// Moves an item into `directory` under the same name and returns the new URL; a no-op if it is already there.
    public func move(_ url: URL, to directory: URL, root: URL) throws -> URL {
        let destination = directory.appendingPathComponent(url.lastPathComponent)
        try validate(url, root: root)
        try validate(destination, root: root)
        guard destination != url else { return url }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// Moves a trashed item back to `url`, which must be inside the vault.
    public func restore(_ trashed: URL, to url: URL, root: URL) throws {
        try validate(url, root: root)
        try FileManager.default.moveItem(at: trashed, to: url)
    }

    /// Notes whose path or text contains `query` after normalization, in `files` order; reads a file only when its path does not match.
    public func search(_ query: String, files: [VaultFile], root: URL) throws -> [URL] {
        let needle = SearchNormalizer.normalize(query)
        var matches: [URL] = []
        for file in files {
            try Task.checkCancellation()
            if SearchNormalizer.normalize(file.relativePath).contains(needle) {
                matches.append(file.url)
            } else {
                let content = try read(file.url, root: root)
                if SearchNormalizer.normalize(content.text).contains(needle) { matches.append(file.url) }
            }
        }
        return matches
    }
}

/// Unsaved editor text kept outside the vault so edits survive a crash or a missing file.
public struct RecoveryEntry: Codable, Sendable, Identifiable {
    /// The note's path.
    public var id: String { url.path }
    /// The note the text belongs to.
    public let url: URL
    /// The unsaved editor text.
    public let text: String
    /// Disk bytes the edits started from, for conflict detection when restoring.
    public let base: Data
    /// When the entry was written.
    public let date: Date
    /// Creates an entry; `date` defaults to now.
    public init(url: URL, text: String, base: Data, date: Date = .now) {
        self.url = url; self.text = text; self.base = base; self.date = date
    }
}

/// Stores one recovery entry per note as JSON in `directory`, named by a SHA-256 hash of the note's path.
public actor RecoveryService {
    private let directory: URL
    /// Creates a service that keeps entries in `directory`, which is created on first write.
    public init(directory: URL) { self.directory = directory }
    private func location(_ url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + ".json")
    }
    /// Saves `entry` atomically, replacing any earlier entry for the same note.
    public func write(_ entry: RecoveryEntry) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(entry).write(to: location(entry.url), options: .atomic)
    }
    /// The stored entry for `url`, or nil if there is none.
    public func read(_ url: URL) throws -> RecoveryEntry? {
        let path = location(url)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try JSONDecoder().decode(RecoveryEntry.self, from: Data(contentsOf: path))
    }
    /// Deletes the entry for `url`, if there is one.
    public func clear(_ url: URL) throws {
        let path = location(url)
        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
    }
}
