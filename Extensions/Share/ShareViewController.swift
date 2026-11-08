import Cocoa
import UniformTypeIdentifiers

/// Share extension: "Share ▸ MarkVault" from Safari, Notes, Mail… Saves the shared text or link to a
/// queue in the App Group container; MarkVault adds it to the Inbox the next time it becomes active.
/// (Extensions cannot reach your vault folders directly, which is why a queue is used.)
final class ShareViewController: NSViewController {
    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        Task { await share() }
    }

    private func share() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var parts: [String] = []
        for item in items {
            if let text = item.attributedContentText?.string, !text.isEmpty { parts.append(text) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    parts.append(url.absoluteString)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    parts.append(text)
                }
            }
        }
        let entry = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !entry.isEmpty, let queue = ShareQueue.directory {
            try? FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
            try? Data(entry.utf8).write(to: queue.appendingPathComponent(UUID().uuidString + ".txt"), options: .atomic)
        }
        extensionContext?.completeRequest(returningItems: nil)
    }
}

/// Shared with the main app (add this file to both targets).
enum ShareQueue {
    /// The App Group from Info.plist key `MarkVaultAppGroup` (e.g. "TEAMID.markvault").
    static var directory: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MarkVaultAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return container.appendingPathComponent("ShareQueue", isDirectory: true)
    }
}
