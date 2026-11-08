import Foundation

/// Line-based three-way merge, used when a note changed on disk while it had unsaved edits.
///
/// Changes that touch different lines are combined. Where both sides changed the same lines differently,
/// both versions are kept between Git-style conflict markers so nothing is lost.
public enum ThreeWayMerge {
    /// Merged text and the number of conflicts in it.
    public struct Result: Sendable, Equatable {
        /// The merged text, with conflict markers around unresolved regions.
        public let text: String
        /// Number of regions where both sides changed the same lines differently.
        public let conflicts: Int
    }

    /// Matching line indexes in base, mine, and theirs.
    private struct Anchor {
        let base: Int
        let mine: Int
        let theirs: Int
    }

    /// Opens a conflict region; the local, unsaved lines follow.
    public static let mineMarker = "<<<<<<< Your version"
    /// Separates the local lines from the lines on disk in a conflict region.
    public static let separator = "======="
    /// Closes a conflict region after the lines from disk.
    public static let theirsMarker = ">>>>>>> Version on disk"

    /// Merges `mine` and `theirs`, both derived from `base`. Lines keep their own endings (CRLF stays CRLF).
    public static func merge(base: String, mine: String, theirs: String) -> Result {
        if mine == theirs || theirs == base { return Result(text: mine, conflicts: 0) }
        if mine == base { return Result(text: theirs, conflicts: 0) }
        let b = base.components(separatedBy: "\n")
        let m = mine.components(separatedBy: "\n")
        let t = theirs.components(separatedBy: "\n")
        let toMine = matches(b, m)
        let toTheirs = matches(b, t)
        let newline = mine.contains("\r\n") ? "\r" : ""

        var output: [String] = []
        var conflicts = 0
        var bi = 0, mi = 0, ti = 0
        // Walk the base lines both sides kept unchanged; resolve the chunks between them.
        var anchors: [Anchor] = []
        for index in b.indices {
            if let x = toMine[index], let y = toTheirs[index] { anchors.append(Anchor(base: index, mine: x, theirs: y)) }
        }
        anchors.append(Anchor(base: b.count, mine: m.count, theirs: t.count))
        for anchor in anchors {
            let anchorB = anchor.base, anchorM = anchor.mine, anchorT = anchor.theirs
            let baseChunk = Array(b[bi..<anchorB])
            let mineChunk = Array(m[mi..<anchorM])
            let theirsChunk = Array(t[ti..<anchorT])
            if mineChunk == baseChunk {
                output += theirsChunk
            } else if theirsChunk == baseChunk || theirsChunk == mineChunk {
                output += mineChunk
            } else {
                conflicts += 1
                output.append(mineMarker + newline)
                output += mineChunk
                output.append(separator + newline)
                output += theirsChunk
                output.append(theirsMarker + newline)
            }
            if anchorB < b.count { output.append(b[anchorB]) }
            bi = anchorB + 1; mi = anchorM + 1; ti = anchorT + 1
        }
        return Result(text: output.joined(separator: "\n"), conflicts: conflicts)
    }

    /// For each base line, the index of the same unchanged line in `other` (nil if removed or changed).
    private static func matches(_ base: [String], _ other: [String]) -> [Int?] {
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in other.difference(from: base) {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.insert(offset)
            }
        }
        var result = [Int?](repeating: nil, count: base.count)
        var j = 0
        for i in base.indices where !removed.contains(i) {
            while j < other.count, inserted.contains(j) { j += 1 }
            guard j < other.count else { break }
            result[i] = j
            j += 1
        }
        return result
    }
}
