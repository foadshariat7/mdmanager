import SwiftUI
import MarkVaultCore

struct CommandPalette: View {
    @Bindable var store: LibraryStore
    let filesOnly: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var focused: Bool

    private typealias Command = (String, String, () -> Void)

    private var commands: [Command] {
        let fixed: [Command] = [
            (String(localized: "New note"), "square.and.pencil", { store.promptForNote() }),
            (String(localized: "Open vault"), "folder.badge.plus", { store.chooseVault() }),
            (String(localized: "Save note"), "square.and.arrow.down", { Task { await store.session?.save() } }),
            (String(localized: "Copy as Markdown"), "doc.on.doc", { store.copy(.markdown) }),
            (String(localized: "Copy as Plain Text"), "text.alignleft", { store.copy(.plainText) }),
            (String(localized: "Copy as Rich Text"), "textformat", { store.copy(.richText) }),
            (String(localized: "Copy as HTML Source"), "chevron.left.forwardslash.chevron.right", { store.copy(.htmlSource) }),
            (String(localized: "New folder"), "folder.badge.plus", { store.newFolder(in: store.folderFilter) }),
            (String(localized: "Export PDF"), "doc.richtext", { store.exportPDF() }),
            (String(localized: "Export HTML"), "square.and.arrow.up", { store.exportHTML() }),
            (String(localized: "Export Word document"), "doc", { store.export(.word) }),
            (String(localized: "Export image"), "photo", { store.export(.image) }),
            (String(localized: "Print"), "printer", { store.printNote() }),
            (String(localized: "Show editor"), "square.and.pencil", { store.session?.mode = .editor }),
            (String(localized: "Show preview"), "doc.richtext", { store.session?.mode = .preview }),
            (String(localized: "Split editor and preview"), "rectangle.split.2x1", { store.session?.mode = .split }),
            (String(localized: "Quick capture"), "tray.and.arrow.down", { QuickCapturePanel.toggle(store: store) }),
            (String(localized: "Start presentation"), "play.rectangle", {
                if let session = store.session { PresentationController.present(session: session, theme: store.theme) }
            }),
            (String(localized: "Show tasks"), "checkmark.circle", { store.section = .tasks; store.folderFilter = nil; store.tagFilter = nil }),
            (String(localized: "Version history"), "clock.arrow.circlepath", { store.showHistory = true }),
            (String(localized: "Save version now"), "clock.badge.checkmark", { Task { await store.session?.saveVersion() } }),
            (String(localized: "Toggle outline"), "sidebar.right", { store.showInspector.toggle() }),
            (String(localized: "Writing direction: RTL"), "text.alignright", { store.session?.setDirection(.rtl) }),
            (String(localized: "Writing direction: LTR"), "text.alignleft", { store.session?.setDirection(.ltr) }),
            (String(localized: "Writing direction: Automatic"), "globe", { store.session?.setDirection(.auto) }),
            (String(localized: "Open today’s note"), "calendar", { store.openDailyNote() }),
            (String(localized: "Find & replace"), "text.magnifyingglass", { store.showFindReplace = true }),
            (String(localized: "Check links and files"), "stethoscope", { store.showDoctor = true }),
            (String(localized: "Properties table"), "tablecells", { store.showProperties = true }),
            (String(localized: "Show graph"), "point.3.connected.trianglepath.dotted", { store.showGraph = true }),
            (String(localized: "Focus mode"), "eye", { store.focusMode.toggle() }),
            (String(localized: "Keyboard shortcuts"), "keyboard", { store.showShortcuts = true }),
        ]
        let builtIn: [Command] = BuiltInTemplate.allCases.map { template in
            (String(localized: "New \(template.title.lowercased()) note"), template.icon, { store.promptForNote(template: template.text) })
        }
        let custom: [Command] = store.templates.map { file in
            (String(localized: "New from template: \(file.title)"), "doc.badge.plus", { store.newNote(fromTemplate: file) })
        }
        return fixed + builtIn + custom
    }
    private var matches: [(String, String, () -> Void)] {
        // Fuzzy: "mtg nts" finds "Meeting notes"; paths count too, so "proj/plan" works.
        let notes = FuzzyMatcher.rank(query, store.files) { $0.title + " " + $0.relativePath }.prefix(200)
            .map { file in (file.title, "doc.text", { Task { await store.open(file.url) }; return () }) }
        let actions = filesOnly ? [] : FuzzyMatcher.rank(query, commands) { $0.0 }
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
                        Label(item.0, systemImage: item.1)
                        Spacer()
                        if index == 0 { Text("↩").foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 5)
                    .tag(String(index))
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss(); item.2() }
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
        dismiss()
        items[index].2()
    }
}
