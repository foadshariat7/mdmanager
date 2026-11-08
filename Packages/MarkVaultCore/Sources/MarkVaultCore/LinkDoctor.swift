import Foundation

/// Finds broken note links, missing images, and assets no note uses.
public enum LinkDoctor {
    /// A note link whose target does not resolve to any note.
    public struct BrokenLink: Sendable, Equatable, Identifiable {
        /// Source path, line, and target, unique within a report.
        public var id: String { "\(source.path):\(line):\(target)" }
        /// The note that contains the link.
        public let source: URL
        /// 1-based line of the link in the source note.
        public let line: Int
        /// The link target as written, without any `#heading` part.
        public let target: String
        /// The closest existing note title, if any is reasonably close.
        public let suggestion: String?
    }

    /// An image embed whose relative path points at no file in the vault.
    public struct MissingImage: Sendable, Equatable, Identifiable {
        /// Source path, line, and image path, unique within a report.
        public var id: String { "\(source.path):\(line):\(path)" }
        /// The note that embeds the image.
        public let source: URL
        /// 1-based line of the embed in the source note.
        public let line: Int
        /// The image path exactly as written in the note (possibly percent-encoded).
        public let path: String
        /// A file with the same name elsewhere in the vault, as a path relative to the note.
        public let replacement: String?
    }

    /// Results of a vault link check.
    public struct Report: Sendable, Equatable {
        /// Links to notes that do not exist.
        public var brokenLinks: [BrokenLink] = []
        /// Image embeds whose files do not exist.
        public var missingImages: [MissingImage] = []
        /// Vault-relative paths of image/PDF files that no note references.
        public var unusedAssets: [String] = []
        /// Whether the scan found no broken links, missing images, or unused assets.
        public var isClean: Bool { brokenLinks.isEmpty && missingImages.isEmpty && unusedAssets.isEmpty }
        /// Creates an empty report.
        public init() {}
    }

    private static let image = try? NSRegularExpression(pattern: "!\\[[^\\]]*\\]\\(<?([^)<>]+?)>?(?:\\s+\"[^\"]*\")?\\)")

    /// - Parameters:
    ///   - texts: note text by URL.
    ///   - assets: vault-relative paths of every non-note file (images, PDFs…).
    public static func scan(files: [VaultFile], texts: [URL: String], assets: [String], root: URL) -> Report {
        var report = Report()
        let index = LinkIndex(files: files, root: root)
        let titles = files.map(\.title)
        var scanner = AssetScanner(root: root, assets: assets)

        for file in files {
            guard let text = texts[file.url] else { continue }
            for link in WikiLinks.links(in: text) where index.resolve(link.target, from: file.url) == nil {
                let name = (WikiLinks.stripAnchor(link.target) as NSString).lastPathComponent
                let clean = name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
                let suggestion = closest(clean, in: titles)
                report.brokenLinks.append(BrokenLink(source: file.url, line: link.line, target: link.target, suggestion: suggestion))
            }
            scanner.scanImages(in: text, of: file)
            scanner.scanAssetLinks(in: text, of: file)
        }
        report.missingImages = scanner.missingImages
        report.unusedAssets = assets.filter { !scanner.referenced.contains($0) }.sorted()
        return report
    }

    /// Collects which assets notes reference, and image embeds whose files are missing.
    private struct AssetScanner {
        let root: URL
        let rootPath: String
        let assets: [String]
        let assetsByName: [String: [String]]
        var referenced = Set<String>()
        var missingImages: [MissingImage] = []

        init(root: URL, assets: [String]) {
            self.root = root
            self.rootPath = root.standardizedFileURL.path
            self.assets = assets
            self.assetsByName = Dictionary(grouping: assets) { ($0 as NSString).lastPathComponent.lowercased() }
        }

        /// Image embeds outside code fences: existing files count as used; others are reported as missing.
        mutating func scanImages(in text: String, of file: VaultFile) {
            let directory = file.url.deletingLastPathComponent()
            var fences = FenceTracker()
            for (offset, line) in ProseScanner.lines(of: text).enumerated() {
                if fences.consume(line) { continue }
                let string = String(line)
                for match in image?.matches(in: string, range: NSRange(location: 0, length: (string as NSString).length)) ?? [] {
                    let raw = (string as NSString).substring(with: match.range(at: 1))
                    guard URL(string: raw)?.scheme == nil, !raw.hasPrefix("/") else { continue }
                    let decoded = raw.removingPercentEncoding ?? raw
                    let target = directory.appendingPathComponent(decoded).standardizedFileURL
                    let relative = target.path.hasPrefix(rootPath + "/") ? String(target.path.dropFirst(rootPath.count + 1)) : decoded
                    if assets.contains(relative) {
                        referenced.insert(relative)
                    } else {
                        let candidates = assetsByName[(decoded as NSString).lastPathComponent.lowercased()] ?? []
                        let replacement = candidates.first.map { candidate in
                            LinkRewriter.relativePath(from: directory, to: root.appendingPathComponent(candidate))
                        }
                        missingImages.append(MissingImage(source: file.url, line: offset + 1, path: raw, replacement: replacement))
                    }
                }
            }
        }

        /// Markdown links to assets (e.g. PDFs) also count as uses.
        mutating func scanAssetLinks(in text: String, of file: VaultFile) {
            let directory = file.url.deletingLastPathComponent()
            for link in WikiLinks.links(in: text) {
                let target = directory.appendingPathComponent(link.target).standardizedFileURL.path
                if target.hasPrefix(rootPath + "/") { referenced.insert(String(target.dropFirst(rootPath.count + 1))) }
            }
            let pattern = "\\]\\(<?([^)<>]+?\\.(?:pdf|png|jpe?g|gif|webp|svg|heic))>?\\)"
            for match in (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?
                .matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) ?? [] {
                let raw = (text as NSString).substring(with: match.range(at: 1))
                let target = directory.appendingPathComponent(raw.removingPercentEncoding ?? raw).standardizedFileURL.path
                if target.hasPrefix(rootPath + "/") { referenced.insert(String(target.dropFirst(rootPath.count + 1))) }
            }
        }
    }

    /// The title with the smallest edit distance, if within about a quarter of the name's length (typos, not guesses).
    static func closest(_ name: String, in titles: [String]) -> String? {
        let needle = Array(SearchNormalizer.normalize(name))
        guard !needle.isEmpty else { return nil }
        let limit = max(2, needle.count / 4)
        var best: (title: String, distance: Int)?
        for title in titles {
            let candidate = Array(SearchNormalizer.normalize(title))
            guard abs(candidate.count - needle.count) <= limit else { continue }
            let distance = editDistance(needle, candidate)
            if distance <= limit, distance < (best?.distance ?? .max) { best = (title, distance) }
        }
        return best?.title
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for (j, y) in b.enumerated() {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (x == y ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// Replaces the link target on `line` (wiki or Markdown form), keeping labels and anchors.
    public static func relinking(_ broken: BrokenLink, to title: String, in text: String) -> String {
        var lines = ProseScanner.splitLines(text)
        guard lines.indices.contains(broken.line - 1) else { return text }
        let single = LinkRewriter.retarget(in: lines[broken.line - 1].content) { target, _ in
            target == broken.target || WikiLinks.stripAnchor(target) == WikiLinks.stripAnchor(broken.target) ? title : nil
        }
        lines[broken.line - 1].content = single
        return ProseScanner.join(lines)
    }

    /// Changes the image path on `line`, or removes the image when `replacement` is nil.
    public static func fixingImage(_ missing: MissingImage, replacement: String?, in text: String) -> String {
        var lines = ProseScanner.splitLines(text)
        guard lines.indices.contains(missing.line - 1) else { return text }
        let content = lines[missing.line - 1].content
        if let replacement {
            let encoded = replacement.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? replacement
            lines[missing.line - 1].content = content.replacingOccurrences(of: "](" + missing.path, with: "](" + encoded)
                .replacingOccurrences(of: "](<" + missing.path + ">", with: "](<" + replacement + ">")
        } else {
            let pattern = "!\\[[^\\]]*\\]\\(<?" + NSRegularExpression.escapedPattern(for: missing.path) + ">?(?:\\s+\"[^\"]*\")?\\)"
            lines[missing.line - 1].content = content.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return ProseScanner.join(lines)
    }
}
