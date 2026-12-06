import SwiftUI
import MarkVaultCore

struct CommandPalette: View {
    @Bindable var store: LibraryStore
    let filesOnly: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var focused: Bool

    /// A palette entry: title, SF Symbol, and what it does.
    private struct Command {
        let title: String
        let icon: String
        let run: () -> Void
        init(_ title: String, _ icon: String, _ run: @escaping () -> Void) { self.title = title; self.icon = icon; self.run = run }
    }

    private var commands: [Command] {
        let fixed: [Command] = [
            Command(String(localized: "New note"), "square.and.pencil", { store.promptForNote() }),
            Command(String(localized: "Open vault"), "folder.badge.plus", { store.chooseVault() }),
            Command(String(localized: "Save note"), "square.and.arrow.down", { Task { await store.session?.save() } }),
            Command(String(localized: "Copy as Markdown"), "doc.on.doc", { store.copy(.markdown) }),
            Command(String(localized: "Copy as Plain Text"), "text.alignleft", { store.copy(.plainText) }),
            Command(String(localized: "Copy as Rich Text"), "textformat", { store.copy(.richText) }),
            Command(String(localized: "Copy as HTML Source"), "chevron.left.forwardslash.chevron.right", { store.copy(.htmlSource) }),
            Command(String(localized: "New folder"), "folder.badge.plus", { store.newFolder(in: store.folderFilter) }),
            Command(String(localized: "Export PDF"), "doc.richtext", { store.exportPDF() }),
            Command(String(localized: "Export HTML"), "square.and.arrow.up", { store.exportHTML() }),
            Command(String(localized: "Export Word document"), "doc", { store.export(.word) }),
            Command(String(localized: "Export image"), "photo", { store.export(.image) }),
            Command(String(localized: "Print"), "printer", { store.printNote() }),
            Command(String(localized: "Show editor"), "square.and.pencil", { store.session?.mode = .editor }),
            Command(String(localized: "Show preview"), "doc.richtext", { store.session?.mode = .preview }),
            Command(String(localized: "Split editor and preview"), "rectangle.split.2x1", { store.session?.mode = .split }),
            Command(String(localized: "Quick capture"), "tray.and.arrow.down", { QuickCapturePanel.toggle(store: store) }),
            Command(String(localized: "Start presentation"), "play.rectangle", {
                if let session = store.session { PresentationController.present(session: session, theme: store.theme) }
            }),
            Command(String(localized: "Slides & Speaker Notes…"), "rectangle.and.pencil.and.ellipsis", { store.showSpeakerNotes = true }),
            Command(String(localized: "Show tasks"), "checkmark.circle",
                    { store.section = .tasks; store.folderFilter = nil; store.tagFilter = nil }),
            Command(String(localized: "Version history"), "clock.arrow.circlepath", { store.showHistory = true }),
            Command(String(localized: "Save version now"), "clock.badge.checkmark", { Task { await store.session?.saveVersion() } }),
            Command(String(localized: "Toggle outline"), "sidebar.right", { store.showInspector.toggle() }),
            Command(String(localized: "Writing direction: RTL"), "text.alignright", { store.session?.setDirection(.rtl) }),
            Command(String(localized: "Writing direction: LTR"), "text.alignleft", { store.session?.setDirection(.ltr) }),
            Command(String(localized: "Writing direction: Automatic"), "globe", { store.session?.setDirection(.auto) }),
            Command(String(localized: "Open today’s note"), "calendar", { store.openDailyNote() }),
            Command(String(localized: "Find & replace"), "text.magnifyingglass", { store.showFindReplace = true }),
            Command(String(localized: "Check links and files"), "stethoscope", { store.showDoctor = true }),
            Command(String(localized: "Properties table"), "tablecells", { store.showProperties = true }),
            Command(String(localized: "Show graph"), "point.3.connected.trianglepath.dotted", { store.showGraph = true }),
            Command(String(localized: "Focus mode"), "eye", { store.focusMode.toggle() }),
            Command(String(localized: "Keyboard shortcuts"), "keyboard", { store.showShortcuts = true })
        ]
        let builtIn: [Command] = BuiltInTemplate.allCases.map { template in
            Command(String(localized: "New \(template.title.lowercased()) note"), template.icon,
                    { store.promptForNote(template: template.text) })
        }
        let custom: [Command] = store.templates.map { file in
            Command(String(localized: "New from template: \(file.title)"), "doc.badge.plus", { store.newNote(fromTemplate: file) })
        }
        return fixed + builtIn + custom
    }
    private var matches: [Command] {
        // Fuzzy: "mtg nts" finds "Meeting notes"; paths count too, so "proj/plan" works.
        let notes = FuzzyMatcher.rank(query, store.files) { $0.title + " " + $0.relativePath }.prefix(200)
            .map { file in Command(file.title, "doc.text") { Task { await store.open(file.url) } } }
        let actions = filesOnly ? [] : FuzzyMatcher.rank(query, commands) { $0.title }
        return actions + notes
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: filesOnly ? "magnifyingglass" : "command").foregroundStyle(VaultStyle.accent)
                TextField(filesOnly ? "Find a note…" : "What would you like to do?", text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { runSelected() }
                Button("Esc") { dismiss() }.buttonStyle(.plain).font(.caption).foregroundStyle(.tertiary)
            }.padding(22)
            Divider()
            List(selection: $selection) {
                ForEach(Array(matches.enumerated()), id: \.offset) { index, item in
                    HStack {
                        Label(item.title, systemImage: item.icon)
                        Spacer()
                        if index == 0 { Text("↩").foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 5)
                    .tag(String(index))
                    .contentShape(Rectangle())
                    .onTapGesture { perform(item) }
                }
            }.listStyle(.plain)
            HStack {
                Text(filesOnly ? "YOUR NOTES, ONE KEYSTROKE AWAY" : "A SHORTCUT TO EVERYTHING")
                    .font(.system(size: UIScale.shared.scaled(9), weight: .medium)).tracking(1)
                Spacer()
                Text("↑ ↓ to navigate   ↩ to open").font(.system(size: UIScale.shared.scaled(10)))
            }.foregroundStyle(.tertiary).padding(15)
        }
        .frame(width: 550, height: 420)
        .onAppear { focused = true; selection = "0" }
        .onChange(of: query) { _, _ in selection = "0" }
        .onExitCommand { dismiss() }
    }

    private func runSelected() {
        let items = matches
        guard let index = Int(selection ?? "0"), items.indices.contains(index) else { return }
        perform(items[index])
    }

    /// Closes the palette, then runs the command once the palette sheet is gone, so commands that open
    /// a sheet of their own (Graph, Find & Replace, Properties…) are not dropped mid-dismissal.
    private func perform(_ command: Command) {
        dismiss()
        let run = command.run
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { run() }
    }
}
