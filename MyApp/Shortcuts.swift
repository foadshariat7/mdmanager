import SwiftUI
import AppKit
import Observation

/// User-customizable keyboard shortcuts for the main commands (Settings ▸ Keyboard Shortcuts).
@MainActor @Observable
final class Shortcuts {
    static let shared = Shortcuts()

    enum Command: String, CaseIterable, Identifiable {
        case newNote, newFolder, openVault, todaysNote, quickOpen, commandPalette, findReplace, graph, properties,
             focusMode, readerMode, presentation, exportPDF, print, versionHistory, saveVersion, cycleDirection, favorite,
             bold, italic, strikethrough, inlineCode, highlight, link, linkToNote
        var id: Self { self }

        var title: String {
            switch self {
            case .newNote: String(localized: "New Note")
            case .newFolder: String(localized: "New Folder")
            case .openVault: String(localized: "Open Vault…")
            case .todaysNote: String(localized: "Today’s Note")
            case .quickOpen: String(localized: "Quick Open")
            case .commandPalette: String(localized: "Command Palette")
            case .findReplace: String(localized: "Find & Replace…")
            case .graph: String(localized: "Graph")
            case .properties: String(localized: "Properties Table")
            case .focusMode: String(localized: "Focus Mode")
            case .readerMode: String(localized: "Reader Mode")
            case .presentation: String(localized: "Start Presentation")
            case .exportPDF: String(localized: "Export PDF")
            case .print: String(localized: "Print…")
            case .versionHistory: String(localized: "Version History…")
            case .saveVersion: String(localized: "Save Version")
            case .cycleDirection: String(localized: "Cycle Writing Direction")
            case .favorite: String(localized: "Favorite")
            case .bold: String(localized: "Bold")
            case .italic: String(localized: "Italic")
            case .strikethrough: String(localized: "Strikethrough")
            case .inlineCode: String(localized: "Inline Code")
            case .highlight: String(localized: "Highlight")
            case .link: String(localized: "Insert Link")
            case .linkToNote: String(localized: "Link to Note…")
            }
        }

        /// Default as "cmd+shift+k" style text.
        var defaultValue: String {
            switch self {
            case .newNote: "cmd+n"
            case .newFolder: "cmd+shift+n"
            case .openVault: "cmd+o"
            case .todaysNote: "cmd+shift+t"
            case .quickOpen: "cmd+p"
            case .commandPalette: "cmd+shift+p"
            case .findReplace: "cmd+opt+f"
            case .graph: "cmd+opt+g"
            case .properties: "cmd+opt+i"
            case .focusMode: "cmd+opt+return"
            case .readerMode: "cmd+opt+r"
            case .presentation: "cmd+opt+p"
            case .exportPDF: "cmd+shift+e"
            case .print: "cmd+ctrl+p"
            case .versionHistory: "cmd+opt+y"
            case .saveVersion: "cmd+opt+s"
            case .cycleDirection: "cmd+shift+d"
            case .favorite: "cmd+shift+l"
            case .bold: "cmd+b"
            case .italic: "cmd+i"
            case .strikethrough: "cmd+shift+x"
            case .inlineCode: "cmd+shift+c"
            case .highlight: "cmd+shift+h"
            case .link: "cmd+k"
            case .linkToNote: "cmd+shift+k"
            }
        }
    }

    private(set) var overrides: [String: String] = UserDefaults.standard.dictionary(forKey: "customShortcuts") as? [String: String] ?? [:]

    func value(_ command: Command) -> String { overrides[command.rawValue] ?? command.defaultValue }

    func set(_ value: String?, for command: Command) {
        overrides[command.rawValue] = value == command.defaultValue ? nil : value
        UserDefaults.standard.set(overrides, forKey: "customShortcuts")
    }

    /// The command already using `value`, if any (to warn about conflicts).
    func command(using value: String, except: Command) -> Command? {
        Command.allCases.first { $0 != except && self.value($0) == value }
    }

    /// For `.keyboardShortcut(_:)`; nil (no shortcut) when cleared.
    func shortcut(_ command: Command) -> KeyboardShortcut? { Self.parse(value(command)) }

    static func parse(_ value: String) -> KeyboardShortcut? {
        let parts = value.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.last, !key.isEmpty else { return nil }
        var modifiers: EventModifiers = []
        for part in parts.dropLast() {
            switch part {
            case "cmd": modifiers.insert(.command)
            case "shift": modifiers.insert(.shift)
            case "opt": modifiers.insert(.option)
            case "ctrl": modifiers.insert(.control)
            default: break
            }
        }
        let equivalent: KeyEquivalent
        switch key {
        case "return": equivalent = .return
        case "space": equivalent = .space
        case "tab": equivalent = .tab
        case "delete": equivalent = .delete
        case "up": equivalent = .upArrow
        case "down": equivalent = .downArrow
        case "left": equivalent = .leftArrow
        case "right": equivalent = .rightArrow
        default:
            guard key.count == 1, let character = key.first else { return nil }
            equivalent = KeyEquivalent(character)
        }
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }

    /// Readable form: "⇧⌘K".
    static func display(_ value: String) -> String {
        let parts = value.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.last else { return "" }
        let symbols = ["ctrl": "⌃", "opt": "⌥", "shift": "⇧", "cmd": "⌘"]
        let modifiers = ["ctrl", "opt", "shift", "cmd"].filter { parts.dropLast().contains($0) }.compactMap { symbols[$0] }.joined()
        let keys = ["return": "↩", "space": "Space", "tab": "⇥", "delete": "⌫", "up": "↑", "down": "↓", "left": "←", "right": "→"]
        return modifiers + (keys[key] ?? key.uppercased())
    }

    /// Text for a key event, or nil if it has no command/control/option modifier (plain typing is not a shortcut).
    static func value(from event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else { return nil }
        var parts: [String] = []
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.option) { parts.append("opt") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.command) { parts.append("cmd") }
        let key: String
        switch event.keyCode {
        case 36: key = "return"
        case 49: key = "space"
        case 48: key = "tab"
        case 51: key = "delete"
        case 126: key = "up"
        case 125: key = "down"
        case 123: key = "left"
        case 124: key = "right"
        default:
            guard let characters = event.charactersIgnoringModifiers?.lowercased(), characters.count == 1 else { return nil }
            key = characters
        }
        return (parts + [key]).joined(separator: "+")
    }
}

/// Settings list: click a shortcut, press new keys; Delete clears it; Reset restores the default.
struct ShortcutSettings: View {
    @State private var recording: Shortcuts.Command?
    @State private var monitor: Any?
    @State private var warning: String?
    private var shortcuts: Shortcuts { Shortcuts.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Shortcuts.Command.allCases) { command in
                HStack {
                    Text(command.title)
                    Spacer()
                    Button {
                        startRecording(command)
                    } label: {
                        Text(recording == command ? String(localized: "Press keys…") : Shortcuts.display(shortcuts.value(command)))
                            .monospaced().frame(minWidth: 90)
                    }
                    .accessibilityLabel(Text("\(command.title) shortcut"))
                    .accessibilityValue(Text(Shortcuts.display(shortcuts.value(command))))
                    if shortcuts.value(command) != command.defaultValue {
                        Button("Reset") { shortcuts.set(nil, for: command) }.controlSize(.small)
                    }
                }
            }
            if let warning { Text(warning).font(.caption).foregroundStyle(.orange) }
            Text("Shortcuts need ⌘, ⌥, or ⌃. Press Delete while recording to remove one. macOS can also change menu shortcuts in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ App Shortcuts.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear(perform: stopRecording)
    }

    private func startRecording(_ command: Shortcuts.Command) {
        stopRecording()
        recording = command
        warning = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Read what we need from the event here; only plain values cross into the main actor.
            let keyCode = event.keyCode
            let plain = event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
            let value = Shortcuts.value(from: event)
            let consumed = MainActor.assumeIsolated { record(keyCode: keyCode, plain: plain, value: value) }
            return consumed ? nil : event
        }
    }

    /// Handles one key press while recording. Returns true when the key was used (and should not reach the app).
    private func record(keyCode: UInt16, plain: Bool, value: String?) -> Bool {
        guard let command = recording else { return false }
        if keyCode == 53 { stopRecording(); return true }                              // Esc cancels
        if keyCode == 51, plain { shortcuts.set("", for: command); stopRecording(); return true }  // Delete clears
        guard let value else { NSSound.beep(); return true }
        if let other = shortcuts.command(using: value, except: command) {
            warning = String(localized: "\(Shortcuts.display(value)) was used by “\(other.title)”; that command now has no shortcut.")
            shortcuts.set("", for: other)
        }
        shortcuts.set(value, for: command)
        stopRecording()
        return true
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }
}
