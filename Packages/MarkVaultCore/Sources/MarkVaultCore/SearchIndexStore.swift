import Foundation
import SQLite3

/// A persistent full-text index of a vault (SQLite FTS5), stored outside the vault.
/// It remembers each note's text and modification date, so a large vault opens without re-reading
/// unchanged files, and free-text search narrows candidates without scanning every note.
/// Text is indexed after `SearchNormalizer` (Persian/Arabic letter variants, ZWNJ, diacritics, case).
public actor SearchIndexStore {
    /// Stored state of one note.
    public struct Row: Sendable {
        /// Modification date when the note was indexed.
        public let modified: Date
        /// File size in bytes when the note was indexed.
        public let size: Int
        /// The note's original, unnormalized text.
        public let text: String
    }

    /// A note to add or replace in the index.
    public struct Entry: Sendable {
        /// The note's file path; the index key.
        public let path: String
        /// The note's title, indexed for title matches.
        public let title: String
        /// Modification date of the indexed text.
        public let modified: Date
        /// File size in bytes of the indexed text.
        public let size: Int
        /// The note's original, unnormalized text.
        public let text: String

        /// Creates an entry for `upsert(_:)`.
        public init(path: String, title: String, modified: Date, size: Int, text: String) {
            self.path = path
            self.title = title
            self.modified = modified
            self.size = size
            self.text = text
        }
    }

    /// SQLite failures, carrying SQLite's error message.
    public enum IndexError: Error, LocalizedError {
        /// The database could not be opened, or a statement failed.
        case openFailed(String), statementFailed(String)
        /// A user-facing message that includes SQLite's error.
        public var errorDescription: String? {
            switch self {
            case .openFailed(let message): "The search index could not be opened: \(message)"
            case .statementFailed(let message): "The search index could not be updated: \(message)"
            }
        }
    }

    private var db: OpaquePointer?
    private static let schemaVersion: Int32 = 1
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Opens or creates the database at `url` (and its folder) in WAL mode; rebuilds the tables when the schema version changed.
    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(handle)
            throw IndexError.openFailed(message)
        }
        db = handle
        try Self.execute(handle, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
        var version: Int32 = 0
        try Self.query(handle, "PRAGMA user_version") { version = sqlite3_column_int($0, 0) }
        if version != Self.schemaVersion {
            try Self.execute(handle, """
                DROP TABLE IF EXISTS notes; DROP TABLE IF EXISTS notes_fts;
                CREATE TABLE notes(path TEXT PRIMARY KEY, modified REAL NOT NULL, size INTEGER NOT NULL, body TEXT NOT NULL);
                CREATE VIRTUAL TABLE notes_fts USING fts5(path UNINDEXED, title, body, tokenize='unicode61 remove_diacritics 2');
                PRAGMA user_version = \(Self.schemaVersion);
                """)
        }
    }

    deinit { sqlite3_close(db) }

    /// Every stored note, keyed by path.
    public func rows() throws -> [String: Row] {
        guard let db else { return [:] }
        var result: [String: Row] = [:]
        try Self.query(db, "SELECT path, modified, size, body FROM notes") { statement in
            let path = String(cString: sqlite3_column_text(statement, 0))
            result[path] = Row(modified: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                               size: Int(sqlite3_column_int64(statement, 2)),
                               text: String(cString: sqlite3_column_text(statement, 3)))
        }
        return result
    }

    /// Adds or replaces notes in one transaction.
    public func upsert(_ notes: [Entry]) throws {
        guard let db, !notes.isEmpty else { return }
        try Self.execute(db, "BEGIN")
        do {
            for note in notes {
                try Self.run(db, "DELETE FROM notes_fts WHERE path = ?", [note.path])
                try Self.run(db, "INSERT OR REPLACE INTO notes(path, modified, size, body) VALUES (?, ?, ?, ?)",
                             [note.path, note.modified.timeIntervalSince1970, note.size, note.text])
                try Self.run(db, "INSERT INTO notes_fts(path, title, body) VALUES (?, ?, ?)",
                             [note.path, SearchNormalizer.normalize(note.title), SearchNormalizer.normalize(note.text)])
            }
            try Self.execute(db, "COMMIT")
        } catch {
            try? Self.execute(db, "ROLLBACK")
            throw error
        }
    }

    /// Deletes notes by path in one transaction.
    public func remove(_ paths: [String]) throws {
        guard let db, !paths.isEmpty else { return }
        try Self.execute(db, "BEGIN")
        for path in paths {
            try Self.run(db, "DELETE FROM notes WHERE path = ?", [path])
            try Self.run(db, "DELETE FROM notes_fts WHERE path = ?", [path])
        }
        try Self.execute(db, "COMMIT")
    }

    /// Paths of notes containing every free-text term (prefix match) and phrase, best match first.
    /// Returns nil when the query has no free text (filters only), so the caller considers every note.
    public func candidates(for query: SearchQuery, limit: Int = 5_000) throws -> [String]? {
        guard let db else { return nil }
        var parts: [String] = []
        for term in query.terms {
            let normalized = SearchNormalizer.normalize(term).replacingOccurrences(of: "\"", with: "\"\"")
            guard normalized.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            parts.append("\"\(normalized)\"*")
        }
        for phrase in query.phrases {
            let normalized = SearchNormalizer.normalize(phrase).replacingOccurrences(of: "\"", with: "\"\"")
            if normalized.contains(where: { $0.isLetter || $0.isNumber }) { parts.append("\"\(normalized)\"") }
        }
        guard !parts.isEmpty else { return nil }
        var paths: [String] = []
        // Title matches weigh 5x body matches.
        try Self.query(db, "SELECT path FROM notes_fts WHERE notes_fts MATCH ? ORDER BY bm25(notes_fts, 0, 5.0, 1.0) LIMIT ?",
                       [parts.joined(separator: " AND "), limit]) { statement in
            paths.append(String(cString: sqlite3_column_text(statement, 0)))
        }
        return paths
    }

    // MARK: SQLite helpers

    private static func execute(_ db: OpaquePointer, _ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(error)
            throw IndexError.statementFailed(message)
        }
    }

    private static func run(_ db: OpaquePointer, _ sql: String, _ values: [Any]) throws {
        try query(db, sql, values) { _ in }
    }

    private static func query(_ db: OpaquePointer, _ sql: String, _ values: [Any] = [], row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw IndexError.statementFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, index, text, -1, transient)
            case let number as Double: sqlite3_bind_double(statement, index, number)
            case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
            default: sqlite3_bind_null(statement, index)
            }
        }
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW { row(statement); continue }
            guard result == SQLITE_DONE else { throw IndexError.statementFailed(String(cString: sqlite3_errmsg(db))) }
            break
        }
    }
}
