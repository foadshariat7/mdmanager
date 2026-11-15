import Foundation

/// Moving and copying notes between vaults, and deciding which folders are safe to delete as a whole vault.
extension FileService {
    /// Moves or copies the note at `url` (inside `sourceRoot`) into `directory` (inside `destinationRoot`) and
    /// returns its new URL. A name already taken gets a number ("Plan 2.md"); nothing is ever overwritten.
    /// Local images the note shows are copied along to the same relative place, unless a file is already there.
    public func transfer(_ url: URL, from sourceRoot: URL, to directory: URL, in destinationRoot: URL,
                         copy: Bool) throws -> URL {
        try validate(url, root: sourceRoot)
        let target = directory.standardizedFileURL
        let targetPath = Self.canonicalPath(target), rootPath = Self.canonicalPath(destinationRoot)
        guard targetPath == rootPath || targetPath.hasPrefix(rootPath + "/") else { throw VaultError.outsideVault }
        let destination = Self.availableURL(for: url.lastPathComponent, in: target)
        try validate(destination, root: destinationRoot)
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if copy {
            try FileManager.default.copyItem(at: url, to: destination)
        } else {
            try FileManager.default.moveItem(at: url, to: destination)
        }
        copyImages(in: text, from: url.deletingLastPathComponent(), sourceRoot: sourceRoot,
                   to: target, destinationRoot: destinationRoot)
        return destination
    }

    /// `name` in `directory`, or "name 2", "name 3"… when it is taken.
    static func availableURL(for name: String, in directory: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    /// Copies each local image the note shows, keeping its path relative to the note. Skips remote images,
    /// images outside either vault, and destinations that already exist. Best effort: a failed copy only
    /// leaves that image missing in the new place.
    private func copyImages(in text: String, from sourceDirectory: URL, sourceRoot: URL,
                            to destinationDirectory: URL, destinationRoot: URL) {
        for path in MarkdownAssets.localImagePaths(in: text) {
            let source = sourceDirectory.appendingPathComponent(path).standardizedFileURL
            let target = destinationDirectory.appendingPathComponent(path).standardizedFileURL
            guard (try? validate(source, root: sourceRoot)) != nil, (try? validate(target, root: destinationRoot)) != nil,
                  FileManager.default.fileExists(atPath: source.path),
                  !FileManager.default.fileExists(atPath: target.path) else { continue }
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: source, to: target)
        }
    }

    /// Why a folder must not be moved to the Trash as a vault.
    public enum DeletionRefusal: Sendable, Equatable {
        /// A system location, the home folder, or one of its standard folders (Desktop, Documents, iCloud Drive…).
        case protectedFolder
        /// The root of a disk.
        case wholeDisk
    }

    /// Why a folder must not be moved to the Trash as a vault, or nil when it may be. Refuses the disk root,
    /// volumes, the home folder and its standard folders (Desktop, Documents, Downloads, Library…), system
    /// locations, and the iCloud Drive root.
    public static func vaultDeletionRefusal(for folder: URL,
                                            home: URL = FileManager.default.homeDirectoryForCurrentUser) -> DeletionRefusal? {
        let path = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let homePath = Self.realHome(home).standardizedFileURL.path
        let system: Set<String> = [
            "/", "/Users", "/Applications", "/System", "/Library", "/Volumes", "/private", "/usr", "/bin", "/sbin",
            "/opt", "/etc", "/var", "/tmp", homePath
        ]
        let protected = system.union(["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
                                      "Applications",
                 "Library/Mobile Documents", "Library/Mobile Documents/com~apple~CloudDocs"]
            .map { homePath + "/" + $0 })
        if protected.contains(path) { return .protectedFolder }
        let parts = path.split(separator: "/")
        if parts.count == 2, parts[0] == "Volumes" { return .wholeDisk }
        if path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/Applications/") { return .protectedFolder }
        return nil
    }

    /// The user's real home folder, even inside the App Sandbox (where the home directory is the app container).
    static func realHome(_ home: URL) -> URL {
        let path = home.path
        if let range = path.range(of: "/Library/Containers/") { return URL(fileURLWithPath: String(path[..<range.lowerBound])) }
        return home
    }
}

/// Finds the local files a note shows as images.
public enum MarkdownAssets {
    /// `![alt](path "title")` or `![alt](<path with spaces>)`: the path is in group 1 or group 2.
    private static let markdownImage = SafeRegex(#"!\[[^\]]*\]\(\s*(?:<([^>]+)>|([^)\s]+))(?:\s+"[^"]*")?\s*\)"#)
    private static let htmlImage = SafeRegex(#"<img[^>]+src=["']([^"']+)["']"#, options: [.caseInsensitive])

    /// Relative paths of local images in Markdown (`![alt](path)`) and HTML (`<img src>`) form, percent-decoded,
    /// without duplicates. Remote, absolute, and `data:` sources are left out.
    public static func localImagePaths(in text: String) -> [String] {
        let ns = text as NSString
        var seen = Set<String>()
        var paths: [String] = []
        for expression in [markdownImage, htmlImage] {
            for match in expression.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let group = (1..<match.numberOfRanges).first(where: { match.range(at: $0).location != NSNotFound })
                else { continue }
                let raw = ns.substring(with: match.range(at: group))
                let path = raw.removingPercentEncoding ?? raw
                guard !path.isEmpty, !path.hasPrefix("/"), !path.contains(":"), seen.insert(path).inserted else { continue }
                paths.append(path)
            }
        }
        return paths
    }
}
