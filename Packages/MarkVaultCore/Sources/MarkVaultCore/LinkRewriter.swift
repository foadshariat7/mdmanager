import Foundation

/// The syntax a link was written in: `[[wiki]]` or `[text](path.md)`.
public enum LinkKind: Sendable { case wiki, markdown }

/// Rewrites note links in place, preserving labels, anchors, and line endings.
public enum LinkRewriter {
    /// Rewrites link targets in prose (not code, not front matter). `transform` receives the target
    /// without its `#anchor` (percent-decoded for Markdown links) and returns a replacement, or nil to keep it.
    /// Labels, aliases, and anchors are preserved.
    public static func retarget(in source: String, _ transform: (String, LinkKind) -> String?) -> String {
        let offset = FrontMatter(source).bodyLineOffset
        var lines = ProseScanner.splitLines(source)
        guard lines.count > offset else { return source }
        let body = lines[offset...].map(\.content).joined(separator: "\n")
        var segmentsByLine: [Int: [(location: Int, text: String)]] = [:]
        ProseScanner.forEachProseSegment(in: body) { segment, line in
            // Each segment is a slice of its own line string.
            let location = segment.base.utf16.distance(from: segment.base.startIndex, to: segment.startIndex)
            segmentsByLine[line, default: []].append((location, String(segment)))
        }
        var changed = false
        for (lineNumber, segments) in segmentsByLine {
            let index = offset + lineNumber - 1
            guard lines.indices.contains(index) else { continue }
            var rewritten = lines[index].content
            for segment in segments.sorted(by: { $0.location > $1.location }) {
                let updated = retargetSegment(segment.text, transform)
                guard updated != segment.text else { continue }
                rewritten = (rewritten as NSString).replacingCharacters(
                    in: NSRange(location: segment.location, length: segment.text.utf16.count), with: updated)
            }
            if rewritten != lines[index].content {
                lines[index].content = rewritten
                changed = true
            }
        }
        // Original line endings are kept line by line.
        return changed ? ProseScanner.join(lines) : source
    }

    private static func retargetSegment(_ text: String, _ transform: (String, LinkKind) -> String?) -> String {
        var output = text
        var replacements: [(NSRange, String)] = []
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        for match in WikiLinks.pattern.matches(in: text, range: full) {
            let range = match.range(at: 1)
            let raw = ns.substring(with: range)
            let anchorIndex = raw.firstIndex(of: "#")
            let target = WikiLinks.stripAnchor(raw)
            guard !target.isEmpty, let replacement = transform(target, .wiki) else { continue }
            replacements.append((range, replacement + (anchorIndex.map { String(raw[$0...]) } ?? "")))
        }
        for match in WikiLinks.markdownLink.matches(in: text, range: full) {
            let range = match.range(at: 1)
            let raw = ns.substring(with: range)
            guard let replacement = transform(raw.removingPercentEncoding ?? raw, .markdown) else { continue }
            let bracketed = range.location > 0 && ns.substring(with: NSRange(location: range.location - 1, length: 1)) == "<"
            let encoded = bracketed
                ? replacement
                : (replacement.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? replacement)
            replacements.append((range, encoded))
        }
        for (range, value) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            output = (output as NSString).replacingCharacters(in: range, with: value)
        }
        return output
    }

    /// Relative path from a directory to a file, e.g. `../Projects/Plan.md`.
    public static func relativePath(from directory: URL, to file: URL) -> String {
        let from = directory.standardizedFileURL.pathComponents
        let to = file.standardizedFileURL.pathComponents
        var common = 0
        while common < min(from.count, to.count), from[common] == to[common] { common += 1 }
        let ups = Array(repeating: "..", count: from.count - common)
        return (ups + to[common...]).joined(separator: "/")
    }
}

/// Precomputed lookups so resolving a link is O(1) instead of a scan of every note.
public struct LinkIndex: Sendable {
    /// The vault root that vault-relative paths are resolved against.
    public let root: URL
    private let byStandardPath: [String: URL]
    private let byRelativeKey: [String: URL]
    private let byTitleKey: [String: [URL]]

    /// Builds lookups by absolute path, vault-relative path, and title for `files`; the first file wins for a duplicate path.
    public init(files: [VaultFile], root: URL) {
        self.root = root
        var paths: [String: URL] = [:], relative: [String: URL] = [:], titles: [String: [URL]] = [:]
        for file in files {
            paths[file.url.standardizedFileURL.path] = file.url
            relative[WikiLinks.key(file.relativePath)] = relative[WikiLinks.key(file.relativePath)] ?? file.url
            titles[WikiLinks.key(file.title), default: []].append(file.url)
        }
        byStandardPath = paths
        byRelativeKey = relative
        byTitleKey = titles
    }

    /// Relative path first, then vault path, then title (same folder preferred).
    public func resolve(_ target: String, from source: URL) -> URL? {
        let clean = WikiLinks.stripAnchor(target)
        guard !clean.isEmpty else { return nil }
        let directory = source.deletingLastPathComponent()
        let lower = clean.lowercased()
        if clean.contains("/") || lower.hasSuffix(".md") || lower.hasSuffix(".markdown") {
            for candidate in [clean, clean + ".md"] {
                if let url = byStandardPath[directory.appendingPathComponent(candidate).standardizedFileURL.path] { return url }
            }
            if let url = byRelativeKey[WikiLinks.key(clean)] { return url }
            let relative = FileService.relativePath(of: directory, in: root)
            if let url = byRelativeKey[WikiLinks.key(relative + "/" + clean)] { return url }
        }
        let candidates = byTitleKey[WikiLinks.key((clean as NSString).lastPathComponent)] ?? []
        return candidates.first { $0.deletingLastPathComponent() == directory } ?? candidates.first
    }
}

/// One-off link resolution without keeping an index.
public enum LinkResolver {
    /// Resolves `target` from `source` like `LinkIndex.resolve`, building a fresh index; use `LinkIndex` for many lookups.
    public static func resolve(_ target: String, from source: URL, files: [VaultFile], root: URL) -> URL? {
        LinkIndex(files: files, root: root).resolve(target, from: source)
    }
}

/// Everything needed to fix links after notes move, built once and applied to each note.
public struct LinkUpdatePlan: Sendable {
    /// New URL by old URL for every note that moved.
    public let moves: [URL: URL]
    /// The vault root.
    public let root: URL
    private let index: LinkIndex
    private let titleCounts: [String: Int]

    /// - Parameter files: the vault as it was before the move, used for resolution.
    public init(moves: [URL: URL], files: [VaultFile], root: URL) {
        self.moves = moves
        self.root = root
        index = LinkIndex(files: files, root: root)
        var counts: [String: Int] = [:]
        for file in files {
            let url = moves[file.url] ?? file.url
            counts[WikiLinks.key(url.deletingPathExtension().lastPathComponent), default: 0] += 1
        }
        titleCounts = counts
    }

    /// Rewrites links in `text`, the note formerly at `oldSource`, to follow moved notes; returns `text` unchanged when nothing applies.
    public func updatedText(_ text: String, oldSource: URL) -> String {
        let newSource = moves[oldSource] ?? oldSource
        return LinkRewriter.retarget(in: text) { target, kind in
            guard let resolved = index.resolve(target, from: oldSource) else { return nil }
            let destination = moves[resolved] ?? resolved
            switch kind {
            case .markdown:
                guard destination != resolved || newSource != oldSource else { return nil }
                let path = LinkRewriter.relativePath(from: newSource.deletingLastPathComponent(), to: destination)
                return path == target ? nil : path
            case .wiki:
                guard destination != resolved else { return nil }
                let title = destination.deletingPathExtension().lastPathComponent
                if !target.contains("/"), titleCounts[WikiLinks.key(title)] == 1 {
                    return WikiLinks.key(target) == WikiLinks.key(title) ? nil : title
                }
                let relative = FileService.relativePath(of: destination, in: root)
                return target.lowercased().hasSuffix(".md") ? relative
                    : String(relative.dropLast(destination.pathExtension.count + 1))
            }
        }
    }
}

extension LinkRewriter {
    /// Builds a `LinkUpdatePlan` and applies it to one note; build the plan once when updating many notes.
    public static func updatedText(_ text: String, oldSource: URL, moves: [URL: URL], files: [VaultFile], root: URL) -> String {
        LinkUpdatePlan(moves: moves, files: files, root: root).updatedText(text, oldSource: oldSource)
    }
}
