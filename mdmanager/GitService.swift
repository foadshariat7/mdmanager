import Foundation
import MarkVaultCore

/// Runs the `git` command-line tool for status badges and simple commits.
/// Works when Git (Xcode or Command Line Tools) is installed; otherwise every call reports that clearly.
enum GitService {
    enum GitError: LocalizedError {
        case notInstalled, failed(String), noIdentity
        var errorDescription: String? {
            switch self {
            case .notInstalled: String(localized: "Git isn’t installed. Install Xcode or the Command Line Tools to use Git features.")
            case .failed(let message): message.isEmpty ? String(localized: "Git reported an error.") : message
            case .noIdentity: String(localized: "Set your name and email for commits in Settings ▸ Git.")
            }
        }
    }

    /// Real Git binaries (not the /usr/bin shim, which may prompt to install tools).
    static var executable: URL? {
        ["/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
                "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .map(URL.init(fileURLWithPath:)).first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    @discardableResult
    static func run(_ arguments: [String], in directory: URL) async throws -> String {
        guard let executable else { throw GitError.notInstalled }
        return try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = executable
            process.arguments = ["-C", directory.path] + arguments
            process.environment = ["GIT_TERMINAL_PROMPT": "0", "LC_ALL": "en_US.UTF-8", "PATH": "/usr/bin:/bin"]
            let output = Pipe(), errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let errorData = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if message.contains("Please tell me who you are") || message.contains("user.email") { throw GitError.noIdentity }
                throw GitError.failed(message)
            }
            return String(data: data, encoding: .utf8) ?? ""
        }.value
    }

    /// Whether the vault is inside a Git work tree MarkVault can read.
    static func isRepository(_ vault: URL) async -> Bool {
        guard executable != nil else { return false }
        return (try? await run(["rev-parse", "--is-inside-work-tree"], in: vault))?.hasPrefix("true") == true
    }

    /// States keyed by path relative to the vault.
    static func status(_ vault: URL) async throws -> [String: GitStatus.State] {
        let prefix = try await run(["rev-parse", "--show-prefix"], in: vault).trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = try await run(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--", "."], in: vault)
        var result: [String: GitStatus.State] = [:]
        for (path, state) in GitStatus.parse(raw) where path.hasPrefix(prefix) {
            result[String(path.dropFirst(prefix.count))] = state
        }
        return result
    }

    /// Stages everything in the vault folder and commits it.
    static func commit(_ vault: URL, message: String, name: String, email: String) async throws {
        try await run(["add", "-A", "--", "."], in: vault)
        var identity: [String] = []
        if !name.isEmpty { identity += ["-c", "user.name=\(name)"] }
        if !email.isEmpty { identity += ["-c", "user.email=\(email)"] }
        try await run(identity + ["commit", "-m", message, "--", "."], in: vault)
    }
}
