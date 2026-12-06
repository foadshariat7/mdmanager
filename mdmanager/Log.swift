import os

/// Shared loggers. Failures that are deliberately non-fatal (best-effort work) are still recorded here,
/// so nothing fails silently; read them with Console.app or `log stream --predicate 'subsystem == "MarkVault"'`.
enum Log {
    static let editor = Logger(subsystem: "MarkVault", category: "Editor")
    static let library = Logger(subsystem: "MarkVault", category: "Library")
    static let git = Logger(subsystem: "MarkVault", category: "Git")
    static let files = Logger(subsystem: "MarkVault", category: "Files")
    static let preview = Logger(subsystem: "MarkVault", category: "Preview")
}
