import SwiftUI
import AppKit
import MarkVaultCore

@main
struct MarkVaultApp: App {
    @NSApplicationDelegateAdaptor(MarkVaultDelegate.self) private var delegate
    @State private var store = LibraryStore()

    var body: some Scene {
        Window("MarkVault", id: "workspace") {
            ContentView(store: store)
                .onAppear {
                    delegate.store = store
                    IntentBridge.store = store
                    delegate.services.store = store
                }
        }
        .defaultSize(width: 1360, height: 850)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Note") { store.promptForNote() }.keyboardShortcut(Shortcuts.shared.shortcut(.newNote))
                Menu("New from Template") {
                    ForEach(BuiltInTemplate.allCases) { template in
                        Button(template.title) { store.promptForNote(template: template.text) }
                    }
                    if !store.templates.isEmpty { Divider() }
                    ForEach(store.templates) { file in
                        Button(file.title) { store.newNote(fromTemplate: file) }
                    }
                    if store.templates.isEmpty {
                        Divider()
                        Button("Create “\(store.templatesFolder)” Folder") { store.createTemplatesFolder() }
                    }
                }.disabled(store.activeVault == nil)
                Button("Today’s Note") { store.openDailyNote() }.keyboardShortcut(Shortcuts.shared.shortcut(.todaysNote))
                    .disabled(store.activeVault == nil)
                Button("New Folder") { store.newFolder(in: store.folderFilter) }.keyboardShortcut(Shortcuts.shared.shortcut(.newFolder))
                Button("Open Vault…", action: store.chooseVault).keyboardShortcut(Shortcuts.shared.shortcut(.openVault))
                Divider()
                Button("Save") { Task { await store.session?.save() } }.keyboardShortcut("s")
                Menu("Export") {
                    Button("PDF…", action: store.exportPDF).keyboardShortcut(Shortcuts.shared.shortcut(.exportPDF))
                    Button("Web Page (HTML)…", action: store.exportHTML)
                    Button("Word Document…") { store.export(.word) }
                    Button("Rich Text (RTF)…") { store.export(.rtf) }
                    Button("Image (PNG)…") { store.export(.image) }
                    Button("Markdown…") { store.export(.markdown) }
                    Divider()
                    Menu("Export All Notes in Vault") {
                        ForEach(LibraryStore.ExportFormat.allCases) { format in
                            Button(format.title) { store.exportFolder(nil, as: format) }
                        }
                    }
                }.disabled(store.session == nil || store.isExporting)
                Button("Print…", action: store.printNote).keyboardShortcut(Shortcuts.shared.shortcut(.print))
                    .disabled(store.session == nil)
                Divider()
                Button("Save Version") { Task { await store.session?.saveVersion(); store.toast = String(localized: "Version saved") } }
                    .keyboardShortcut(Shortcuts.shared.shortcut(.saveVersion))
                Button("Version History…") { store.showHistory = true }.keyboardShortcut(Shortcuts.shared.shortcut(.versionHistory))
                Button("Close Note") {
                    guard let session = store.session else { return }
                    if store.pinnedTabs.contains(session.id.path) { store.toast = String(localized: "Unpin this tab to close it"); return }
                    Task { await store.close(session) }
                }.keyboardShortcut("w", modifiers: [.command, .shift])
            }
            CommandMenu("Note") {
                Button("Quick Open") { store.quickOpen = true }.keyboardShortcut(Shortcuts.shared.shortcut(.quickOpen))
                Button("Find & Replace…") { store.showFindReplace = true }.keyboardShortcut(Shortcuts.shared.shortcut(.findReplace))
                    .disabled(store.activeVault == nil)
                Button("Command Palette") { store.showPalette = true }.keyboardShortcut(Shortcuts.shared.shortcut(.commandPalette))
                Divider()
                Button("Cycle Writing Direction") {
                    guard let session = store.session else { return }
                    session.setDirection(session.direction.next)
                }.keyboardShortcut(Shortcuts.shared.shortcut(.cycleDirection))
                Button("Favorite") {
                    if let session = store.session { store.toggleFavorite(session.id) }
                }.keyboardShortcut(Shortcuts.shared.shortcut(.favorite))
                Menu("Copy As") {
                    Button("Markdown") { store.copy(.markdown) }.keyboardShortcut("c", modifiers: [.command, .shift, .option])
                    Button("Plain Text") { store.copy(.plainText) }
                    Button("Rich Text") { store.copy(.richText) }.keyboardShortcut("c", modifiers: [.command, .shift, .control])
                    Button("HTML Source") { store.copy(.htmlSource) }
                    Divider()
                    Button("Slack") { store.copy(.slack) }
                    Button("Notion") { store.copy(.notion) }
                    Button("Jira") { store.copy(.jira) }
                    Button("LinkedIn") { store.copy(.linkedIn) }
                }
            }
            CommandMenu("Format") {
                Button("Bold") { run(.bold) }.keyboardShortcut(Shortcuts.shared.shortcut(.bold))
                Button("Italic") { run(.italic) }.keyboardShortcut(Shortcuts.shared.shortcut(.italic))
                Button("Strikethrough") { run(.strikethrough) }.keyboardShortcut(Shortcuts.shared.shortcut(.strikethrough))
                Button("Inline Code") { run(.inlineCode) }.keyboardShortcut(Shortcuts.shared.shortcut(.inlineCode))
                Button("Highlight") { run(.highlight) }.keyboardShortcut(Shortcuts.shared.shortcut(.highlight))
                Button("Insert Link") { run(.link) }.keyboardShortcut(Shortcuts.shared.shortcut(.link))
                Button("Link to Note…") { run(.linkToNote) }.keyboardShortcut(Shortcuts.shared.shortcut(.linkToNote))
                Divider()
                Button("Heading 1") { run(.prefix(.heading1)) }.keyboardShortcut("1", modifiers: [.command, .control])
                Button("Heading 2") { run(.prefix(.heading2)) }.keyboardShortcut("2", modifiers: [.command, .control])
                Button("Heading 3") { run(.prefix(.heading3)) }.keyboardShortcut("3", modifiers: [.command, .control])
                Button("Bulleted List") { run(.prefix(.bullet)) }.keyboardShortcut("8", modifiers: [.command, .shift])
                Button("Numbered List") { run(.prefix(.numbered)) }.keyboardShortcut("7", modifiers: [.command, .shift])
                Button("Task") { run(.prefix(.task)) }.keyboardShortcut("9", modifiers: [.command, .shift])
                Button("Quote") { run(.prefix(.quote)) }.keyboardShortcut("'", modifiers: [.command])
                Menu("Paragraph Direction") {
                    Button("Right to Left") { run(.paragraphDirection(.rtl)) }
                    Button("Left to Right") { run(.paragraphDirection(.ltr)) }
                    Button("Automatic") { run(.paragraphDirection(.auto)) }
                    Divider()
                    Button("Use Note Direction") { run(.paragraphDirection(nil)) }
                }
                Button("Indent List Item") { run(.indent) }.keyboardShortcut("]")
                Button("Outdent List Item") { run(.outdent) }.keyboardShortcut("[")
                Divider()
                Menu("Insert") {
                    ForEach([SlashCommand.codeBlock, .table, .callout, .math, .diagram, .image, .divider, .footnote, .date, .time],
                            id: \.self) { item in
                        Button(item.title) { run(item.editorCommand) }
                    }
                }
                Menu("Table") {
                    Button("Format Table") { run(.table(.format)) }.keyboardShortcut("t", modifiers: [.command, .option, .shift])
                    Button("Add Row Below") { run(.table(.addRowBelow)) }
                    Button("Add Column After") { run(.table(.addColumnAfter)) }
                    Divider()
                    Button("Delete Row") { run(.table(.deleteRow)) }
                    Button("Delete Column") { run(.table(.deleteColumn)) }
                }
            }
            CommandGroup(after: .sidebar) {
                Button("Toggle Outline") { store.showInspector.toggle() }
                Button("Pin Tab") { if let session = store.session { store.togglePin(session) } }
                    .disabled(store.session == nil)
                Button("Close Second Pane") { store.secondaryURL = nil }.disabled(store.secondaryURL == nil)
                Button("Editor") { store.session?.mode = .editor }.keyboardShortcut("1", modifiers: [.command, .option])
                Button("Split") { store.session?.mode = .split }.keyboardShortcut("2", modifiers: [.command, .option])
                Button("Preview") { store.session?.mode = .preview }.keyboardShortcut("3", modifiers: [.command, .option])
                Button("Live") { store.session?.mode = .live }.keyboardShortcut("4", modifiers: [.command, .option])
                Divider()
                Button("Commit Changes…") { store.commitChanges() }
                    .disabled(!store.isGitRepository || store.gitChangeCount == 0)
                Menu("Smart Tools") {
                    ForEach(SmartTools.Action.allCases) { action in
                        Button(action.title) { store.runSmartTool(action) }
                    }
                }.disabled(!store.smartToolsEnabled || store.session == nil)
                Button("Link & Asset Doctor…") { store.showDoctor = true }.disabled(store.activeVault == nil)
                Button("Properties Table") { store.showProperties = true }.keyboardShortcut(Shortcuts.shared.shortcut(.properties))
                    .disabled(store.activeVault == nil)
                Button("Graph") { store.showGraph = true }.keyboardShortcut(Shortcuts.shared.shortcut(.graph))
                    .disabled(store.activeVault == nil)
                Toggle("Focus Mode", isOn: $store.focusMode).keyboardShortcut(Shortcuts.shared.shortcut(.focusMode))
                    .disabled(store.session == nil)
                Toggle("Reader Mode", isOn: $store.readerMode).keyboardShortcut(Shortcuts.shared.shortcut(.readerMode))
                    .disabled(store.session == nil)
                Button("Quick Capture (⌃⌥Space)") { QuickCapturePanel.toggle(store: store) }
                Button("Start Presentation") {
                    if let session = store.session { PresentationController.present(session: session, theme: store.theme) }
                }.keyboardShortcut(Shortcuts.shared.shortcut(.presentation)).disabled(store.session == nil)
                Button("Slides & Speaker Notes…") { store.showSpeakerNotes = true }.disabled(store.session == nil)
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { store.showShortcuts = true }.keyboardShortcut("/")
                Button("Show Getting Started Vault") { store.showGuideVault() }.disabled(!store.isGuideHidden)
            }
        }
        MenuBarExtra("Quick Capture", systemImage: "tray.and.arrow.down") {
            QuickCaptureView(store: store)
        }
        .menuBarExtraStyle(.window)
        Settings {
            SettingsView(store: store, hotKeyRegistered: delegate.hotKeyRegistered)
        }
    }

    /// Sends a formatting command to the focused editor (or the open note's editor).
    private func run(_ command: EditorCommand) {
        let editor = (NSApp.keyWindow?.firstResponder as? VaultTextView) ?? store.session?.nativeEditor
        editor?.window?.makeFirstResponder(editor)
        editor?.perform(command)
    }
}

@MainActor
final class MarkVaultDelegate: NSObject, NSApplicationDelegate {
    weak var store: LibraryStore?
    private var quitting = false
    private var hotKey: GlobalHotKey?
    var hotKeyRegistered: Bool { hotKey?.isRegistered ?? false }

    let services = ServicesProvider()

    func applicationDidBecomeActive(_ notification: Notification) {
        guard let store else { return }
        Task { await store.importShareQueue() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        hotKey = GlobalHotKey()
        GlobalHotKey.action = { [weak self] in
            guard let store = self?.store else { return }
            QuickCapturePanel.toggle(store: store)
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitting, let store else { return .terminateNow }
        quitting = true
        Task {
            let blocked = await store.flushAll()
            guard !blocked.isEmpty else { sender.reply(toApplicationShouldTerminate: true); return }
            // Keep the unsaved text in recovery so quitting can never lose it.
            var preserved = true
            for session in blocked where !(await session.preserveForRecovery()) { preserved = false }
            let alert = NSAlert()
            alert.alertStyle = preserved ? .warning : .critical
            alert.messageText = blocked.count == 1
                ? String(localized: "“\(blocked[0].title)” couldn’t be saved")
                : String(localized: "\(blocked.count) notes couldn’t be saved")
            let reasons = blocked.prefix(5).map { "• \($0.title): \($0.saveProblem)" }.joined(separator: "\n")
            alert.informativeText = reasons + "\n\n" + (preserved
                ? String(localized: "Your latest text is kept safely and will be restored the next time you open MarkVault.")
                : String(localized: "Your latest text could not be backed up. Review these notes before quitting."))
            alert.addButton(withTitle: String(localized: "Review Notes"))
            let quitButton = alert.addButton(withTitle: String(localized: "Quit Anyway"))
            quitButton.hasDestructiveAction = !preserved
            let quit = alert.runModal() == .alertSecondButtonReturn
            if !quit {
                quitting = false
                if let first = blocked.first { store.selectedURL = first.id }
            }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let store else { return }
        Task {
            for url in urls {
                if url.hasDirectoryPath {
                    await store.addVault(url)
                } else if store.vaults.contains(where: { url.path.hasPrefix($0.url.path + "/") }) {
                    await store.open(url)
                } else {
                    store.errorMessage = String(localized: "Open this note’s containing folder as a vault to grant access.")
                    store.chooseVault()
                }
            }
        }
    }
}
