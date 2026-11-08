import Foundation

/// Parses `git status --porcelain=v1 -z` into per-file states for badges.
public enum GitStatus {
    /// A file's Git state; raw values are the porcelain status letters.
    public enum State: String, Sendable, Equatable {
        /// Modified, added, deleted, renamed or copied, untracked, or with merge conflicts.
        case modified = "M", added = "A", deleted = "D", renamed = "R", untracked = "?", conflicted = "U"
    }

    /// Paths relative to the repository root, with their state (working tree wins over index).
    public static func parse(_ output: String) -> [String: State] {
        var result: [String: State] = [:]
        var entries = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)[...]
        while let entry = entries.popFirst() {
            guard entry.count > 3 else { continue }
            let x = entry[entry.startIndex], y = entry[entry.index(after: entry.startIndex)]
            let path = String(entry.dropFirst(3))
            // A rename or copy is followed by the original path as its own entry.
            if x == "R" || x == "C" { _ = entries.popFirst() }
            let state: State
            switch (x, y) {
            case ("?", "?"): state = .untracked
            case ("U", _), (_, "U"), ("A", "A"), ("D", "D"): state = .conflicted
            case ("R", _), ("C", _): state = .renamed
            case ("A", _): state = .added
            case ("D", _), (_, "D"): state = .deleted
            default: state = .modified
            }
            result[path] = state
        }
        return result
    }
}
