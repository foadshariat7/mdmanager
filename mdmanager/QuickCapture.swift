import SwiftUI
import AppKit
import Carbon.HIToolbox
import MarkVaultCore

/// A small form that appends a thought or task to the active vault's Inbox note.
struct QuickCaptureView: View {
    @Bindable var store: LibraryStore
    var onDone: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var asTask = false
    @State private var saving = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(VaultStyle.accent)
                Text("Quick capture").font(.headline)
                Spacer()
                Picker("Type", selection: $asTask) {
                    Text("Note").tag(false)
                    Text("Task").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            TextField(asTask ? "Something to do…" : "What’s on your mind?", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: UIScale.shared.scaled(14)))
                .lineLimit(3...8)
                .padding(10)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                .focused($focused)
            HStack {
                Text(destination).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Cancel") { finish() }.keyboardShortcut(.cancelAction)
                Button("Add") { save() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving || store.activeVault == nil)
            }
        }
        .padding(16)
        .frame(width: 400)
        .defaultFocus($focused, true)
        .task {
            // The window becomes key a moment after the view appears; focusing earlier is ignored.
            try? await Task.sleep(for: .milliseconds(80))
            focused = true
        }
    }

    private var destination: String {
        guard let vault = store.activeVault else { return String(localized: "Open a vault first") }
        return String(localized: "Adds to Inbox in \(vault.name) · ⌘↩")
    }

    private func save() {
        saving = true
        let entry = text
        let task = asTask
        Task {
            if await store.capture(entry, asTask: task) {
                text = ""
                finish()
            }
            saving = false
        }
    }

    private func finish() {
        onDone()
        dismiss()
    }
}

/// A floating panel that can take typing without bringing the main window forward.
@MainActor
enum QuickCapturePanel {
    private static var panel: NSPanel?

    static func toggle(store: LibraryStore) {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        let panel = panel ?? makePanel()
        self.panel = panel
        // A fresh view each time, so the text field is empty and focused on every open.
        panel.contentView = NSHostingView(rootView: QuickCaptureView(store: store) { panel.orderOut(nil) })
        // Typing only reaches the panel reliably when MarkVault is the active app.
        NSApp.activate()
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    private static func makePanel() -> NSPanel {
        let panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 190),
                                 styleMask: [.titled, .closable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.becomesKeyOnlyIfNeeded = false
        panel.title = String(localized: "Quick capture")
        return panel
    }

    private final class KeyablePanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

/// System-wide shortcut (⌃⌥Space) registered with Carbon; works in the sandbox without extra permissions.
@MainActor
final class GlobalHotKey {
    static var action: (() -> Void)?
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var isRegistered = false

    init(keyCode: Int = kVK_Space, modifiers: Int = controlKey | optionKey) {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKey.action?() } }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x4D56_4C54), id: 1)  // "MVLT"
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &reference)
        isRegistered = status == noErr
    }
}
