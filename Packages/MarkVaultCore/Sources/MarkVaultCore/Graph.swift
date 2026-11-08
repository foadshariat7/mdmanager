import Foundation

/// Force-directed layout for the knowledge graph: linked notes attract, all notes repel, and a weak pull
/// keeps the graph centred. Deterministic for a given input, so the graph does not jump between openings.
public struct ForceLayout: Sendable {
    /// A position in layout space, centered on the origin.
    public struct Point: Sendable, Equatable {
        /// Horizontal coordinate in layout units.
        public var x: Double
        /// Vertical coordinate in layout units.
        public var y: Double
        /// Creates a point at (`x`, `y`).
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// Current node positions, indexed like the nodes passed to `init`.
    public private(set) var positions: [Point]
    private var velocities: [Point]
    private let edges: [(Int, Int)]
    private let count: Int
    /// Ideal distance between linked notes.
    public var linkDistance = 70.0
    /// Strength of the push between every pair of notes.
    public var repulsion = 2_400.0
    /// Pull toward the origin that keeps unlinked notes from drifting away.
    public var gravity = 0.012
    /// Cools from 1 to 0 as the layout settles.
    public private(set) var alpha = 1.0

    /// Places `nodeCount` nodes on a sunflower spiral jittered by `seed`; drops self-loops and out-of-range edges.
    public init(nodeCount: Int, edges: [(Int, Int)], seed: UInt64 = 0x5EED) {
        count = nodeCount
        self.edges = edges.filter { $0.0 != $0.1 && $0.0 < nodeCount && $0.1 < nodeCount }
        // Sunflower spiral start: even spread, deterministic.
        var state = seed
        positions = (0..<nodeCount).map { index in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let jitter = Double(state >> 40) / Double(1 << 24) - 0.5
            let radius = 12 * Double(index).squareRoot() + jitter
            let angle = Double(index) * 2.399_963_229_7
            return Point(x: radius * cos(angle), y: radius * sin(angle))
        }
        velocities = Array(repeating: Point(x: 0, y: 0), count: nodeCount)
    }

    /// Whether the layout has cooled (`alpha` below 0.01), after which `step()` does nothing.
    public var isSettled: Bool { alpha < 0.01 }

    /// One simulation tick. Repulsion is exact up to 600 nodes and sampled beyond that to stay fast.
    public mutating func step() {
        guard count > 0, !isSettled else { return }
        var force = Array(repeating: Point(x: 0, y: 0), count: count)
        let stride = count > 600 ? count / 300 : 1
        for i in 0..<count {
            var j = (i + 1) % stride
            while j < count {
                if j != i {
                    let dx = positions[i].x - positions[j].x, dy = positions[i].y - positions[j].y
                    let distance2 = max(dx * dx + dy * dy, 25)
                    let strength = repulsion * Double(stride) / distance2
                    let distance = distance2.squareRoot()
                    force[i].x += dx / distance * strength
                    force[i].y += dy / distance * strength
                }
                j += stride
            }
        }
        for (a, b) in edges {
            let dx = positions[b].x - positions[a].x, dy = positions[b].y - positions[a].y
            let distance = max((dx * dx + dy * dy).squareRoot(), 1)
            let pull = (distance - linkDistance) * 0.06
            force[a].x += dx / distance * pull; force[a].y += dy / distance * pull
            force[b].x -= dx / distance * pull; force[b].y -= dy / distance * pull
        }
        for i in 0..<count {
            force[i].x -= positions[i].x * gravity
            force[i].y -= positions[i].y * gravity
            velocities[i].x = (velocities[i].x + force[i].x * alpha) * 0.6
            velocities[i].y = (velocities[i].y + force[i].y * alpha) * 0.6
            positions[i].x += max(-30, min(30, velocities[i].x))
            positions[i].y += max(-30, min(30, velocities[i].y))
        }
        alpha *= 0.985
    }

    /// Runs `steps` simulation ticks; ticks after the layout settles do nothing.
    public mutating func run(steps: Int) { for _ in 0..<steps { step() } }

    /// Pins a node where the user dragged it and reheats the layout a little.
    public mutating func move(_ index: Int, to point: Point) {
        guard positions.indices.contains(index) else { return }
        positions[index] = point
        velocities[index] = Point(x: 0, y: 0)
        alpha = max(alpha, 0.3)
    }
}

/// Places where a note's title appears as plain text in other notes, without a link.
public enum MentionFinder {
    /// An unlinked mention of a note title.
    public struct Mention: Sendable, Equatable {
        /// 1-based line number of the mention.
        public let line: Int
        /// The whole line, trimmed, for display.
        public let context: String
        /// UTF-16 range of the mention within the whole text.
        public let range: NSRange
    }

    /// Whole-word, case- and diacritic-insensitive occurrences of `title` in prose that is not already a link.
    public static func mentions(of title: String, in text: String) -> [Mention] {
        let cleanTitle = title.trimmingCharacters(in: .whitespaces)
        guard cleanTitle.count >= 3 else { return [] }
        let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: cleanTitle) + "(?![\\p{L}\\p{N}_])"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        var results: [Mention] = []
        let lines = ProseScanner.splitLines(text)
        var offset = 0
        var fences = FenceTracker()
        for (index, line) in lines.enumerated() {
            defer { offset += (line.content as NSString).length + (line.terminator as NSString).length }
            if fences.consume(line.content) { continue }
            let content = line.content as NSString
            for match in expression.matches(in: line.content, range: NSRange(location: 0, length: content.length)) {
                let before = content.substring(to: match.range.location)
                // Skip text inside [[…]], [label](…), and inline code.
                let opensWiki = before.components(separatedBy: "[[").count > before.components(separatedBy: "]]").count
                let opensLink = before.components(separatedBy: "[").count > before.components(separatedBy: "]").count
                let opensCode = before.filter { $0 == "`" }.count % 2 == 1
                guard !opensWiki, !opensLink, !opensCode else { continue }
                results.append(Mention(line: index + 1, context: line.content.trimmingCharacters(in: .whitespaces),
                                       range: NSRange(location: offset + match.range.location, length: match.range.length)))
            }
        }
        return results
    }

    /// Turns the mention at `range` into a wiki link to `title`, keeping the original wording as the alias if it differs.
    public static func linking(_ mention: Mention, to title: String, in text: String) -> String {
        let ns = text as NSString
        guard NSMaxRange(mention.range) <= ns.length else { return text }
        let original = ns.substring(with: mention.range)
        let link = original == title ? "[[\(title)]]" : "[[\(title)|\(original)]]"
        return ns.replacingCharacters(in: mention.range, with: link)
    }
}

extension LineDiff {
    /// Rows for a side-by-side view: unchanged lines on both sides, removed on the left, added on the right.
    public struct Row: Sendable, Equatable {
        /// The old line, or nil when the row only adds a line.
        public let left: Line?
        /// The new line, or nil when the row only removes a line.
        public let right: Line?
    }

    /// Pairs each run of removed lines with the added lines that follow it, for a two-column diff.
    public static func sideBySide(_ old: String, _ new: String) -> [Row] {
        let lines = compare(old, new)
        var rows: [Row] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            switch line.kind {
            case .same:
                rows.append(Row(left: line, right: line))
                index += 1
            case .removed, .added:
                // Pair a run of removals with the run of additions that follows it.
                var removed: [Line] = [], added: [Line] = []
                while index < lines.count, lines[index].kind == .removed { removed.append(lines[index]); index += 1 }
                while index < lines.count, lines[index].kind == .added { added.append(lines[index]); index += 1 }
                for pair in 0..<max(removed.count, added.count) {
                    rows.append(Row(left: pair < removed.count ? removed[pair] : nil, right: pair < added.count ? added[pair] : nil))
                }
            }
        }
        return rows
    }
}
