import Foundation
import Testing
@testable import MarkVaultCore

private func makeVault(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mv-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func movesANoteToAnotherVaultWithItsImages() async throws {
    let source = try makeVault("a"), target = try makeVault("b")
    defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
    try FileManager.default.createDirectory(at: source.appendingPathComponent("notes/assets"), withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: source.appendingPathComponent("notes/assets/pic.png"))
    let note = source.appendingPathComponent("notes/Plan.md")
    try "# Plan\n![pic](assets/pic.png) ![web](https://x.y/a.png) ![up](../../escape.png)\n".write(to: note, atomically: true, encoding: .utf8)

    let moved = try await FileService().transfer(note, from: source, to: target, in: target, copy: false)
    #expect(moved.lastPathComponent == "Plan.md")
    #expect(!FileManager.default.fileExists(atPath: note.path))
    #expect(FileManager.default.fileExists(atPath: moved.path))
    #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent("assets/pic.png").path))
    // The source image stays (another note may use it); nothing escapes the destination vault.
    #expect(FileManager.default.fileExists(atPath: source.appendingPathComponent("notes/assets/pic.png").path))
}

@Test func copiesWithoutOverwritingAndNumbersNames() async throws {
    let source = try makeVault("a"), target = try makeVault("b")
    defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
    let note = source.appendingPathComponent("یادداشت.md")
    try "سلام".write(to: note, atomically: true, encoding: .utf8)
    try "existing".write(to: target.appendingPathComponent("یادداشت.md"), atomically: true, encoding: .utf8)

    let copied = try await FileService().transfer(note, from: source, to: target, in: target, copy: true)
    #expect(copied.lastPathComponent == "یادداشت 2.md")
    #expect(FileManager.default.fileExists(atPath: note.path))
    #expect(try String(contentsOf: target.appendingPathComponent("یادداشت.md"), encoding: .utf8) == "existing")
    #expect(try String(contentsOf: copied, encoding: .utf8) == "سلام")
}

@Test func refusesTransfersOutsideTheVaults() async throws {
    let source = try makeVault("a"), target = try makeVault("b"), elsewhere = try makeVault("c")
    defer { [source, target, elsewhere].forEach { try? FileManager.default.removeItem(at: $0) } }
    let note = source.appendingPathComponent("a.md")
    try "a".write(to: note, atomically: true, encoding: .utf8)
    await #expect(throws: VaultError.self) {
        _ = try await FileService().transfer(note, from: source, to: elsewhere, in: target, copy: true)
    }
    await #expect(throws: VaultError.self) {
        _ = try await FileService().transfer(elsewhere.appendingPathComponent("x.md"), from: source, to: target, in: target, copy: true)
    }
}

@Test func protectsSystemAndHomeFoldersFromVaultDeletion() {
    let home = URL(fileURLWithPath: "/Users/someone/Library/Containers/app.id/Data")
    for path in ["/", "/Users", "/Applications", "/System/Library", "/Users/someone", "/Users/someone/Documents",
                 "/Users/someone/Desktop", "/Users/someone/Library/Mobile Documents/com~apple~CloudDocs", "/Volumes/Backup"] {
        #expect(FileService.vaultDeletionRefusal(for: URL(fileURLWithPath: path), home: home) != nil, "\(path)")
    }
    for path in ["/Users/someone/Documents/Notes", "/Users/someone/Desktop/vault", "/Volumes/Backup/notes"] {
        #expect(FileService.vaultDeletionRefusal(for: URL(fileURLWithPath: path), home: home) == nil, "\(path)")
    }
}

@Test func findsLocalImagePaths() {
    let text = "![a](assets/a.png) ![b](<my pics/b c.jpg>) ![c](assets/a%20b.png \"t\") ![w](https://x/y.png) "
        + "![abs](/etc/x.png) <img src=\"img/d.gif\"> ![dup](assets/a.png) ![data](data:image/png;base64,AA)"
    #expect(MarkdownAssets.localImagePaths(in: text) == ["assets/a.png", "my pics/b c.jpg", "assets/a b.png", "img/d.gif"])
}

@Test func validatesNotYetExistingItemsUnderSymlinkedFolders() async throws {
    // /tmp and /var are symlinks into /private; a vault reached either way must accept new files inside it.
    let vault = URL(fileURLWithPath: "/tmp").appendingPathComponent("mv-sym-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: vault.appendingPathComponent("Folder"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: vault) }
    let viaPrivate = URL(fileURLWithPath: "/private" + vault.path)
    let service = FileService()
    for root in [vault, viaPrivate] {
        for item in [vault.appendingPathComponent("Folder/new.md"), viaPrivate.appendingPathComponent("Folder/new.md"),
                     viaPrivate.appendingPathComponent("Missing/Deeper/new.md")] {
            try await service.validate(item, root: root)
        }
        await #expect(throws: VaultError.self) { try await service.validate(vault.appendingPathComponent("../escape.md"), root: root) }
    }
    let note = vault.appendingPathComponent("a.md")
    try "a".write(to: note, atomically: true, encoding: .utf8)
    let moved = try await service.move(URL(fileURLWithPath: "/private" + note.path),
                                       to: vault.appendingPathComponent("Folder", isDirectory: true), root: viaPrivate)
    #expect(FileManager.default.fileExists(atPath: moved.path))
}
