import SwiftUI
import CoreSpotlight

struct ContentView: View {
    @Bindable var store: LibraryStore
    @State private var visibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            LibrarySidebar(store: store)
                .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 280)
                .toolbar(removing: .sidebarToggle)
        } content: {
            Group {
                if store.section == .tasks && store.folderFilter == nil && store.tagFilter == nil {
                    TaskHub(store: store)
                } else {
                    NoteBrowser(store: store)
                }
            }
            .navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 420)
        } detail: {
            if let session = store.session {
                if let second = store.secondarySession, !store.isDistractionFree {
                    HSplitView {
                        DocumentWorkspace(store: store, session: session).id(session.id).frame(minWidth: 380)
                        DocumentWorkspace(store: store, session: second, secondary: true).id("second-" + second.id.path).frame(minWidth: 380)
                    }
                } else {
                    DocumentWorkspace(store: store, session: session).id(session.id)
                }
            } else {
                ContentUnavailableView {
                    Label("Make room for a thought", systemImage: "square.and.pencil")
                } description: {
                    Text("Select a note, create a new one, or open a folder of Markdown files.")
                } actions: {
                    Button("New Note") { store.promptForNote() }.buttonStyle(.borderedProminent)
                    Button("Open Folder", action: store.chooseVault)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .tint(VaultStyle.accent)
        .frame(minWidth: 940, minHeight: 620)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    visibility = visibility == .all ? .detailOnly : .all
                } label: { Image(systemName: "sidebar.left") }.accessibilityLabel(Text("Toggle library sidebar"))
                    .help("Toggle library sidebar")
            }
            ToolbarItem(placement: .principal) {
                Text("MarkVault").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: store.chooseVault) { Label("Open Vault", systemImage: "folder.badge.plus") }
                    .help("Open a folder as a vault")
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                HStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(VaultStyle.accent)
                    Text(toast)
                    if store.canUndoTrash {
                        Button("Undo", action: store.restoreTrash).fontWeight(.semibold)
                    }
                    Button { store.toast = nil } label: { Image(systemName: "xmark").font(.caption) }.accessibilityLabel(Text("Dismiss"))
                        .buttonStyle(.plain)
                }
                .font(.callout).padding(.horizontal, 20).padding(.vertical, 13)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.08), radius: 15, y: 5)
                .padding(.bottom, 40)
            }
        }
        .alert("Something needs your attention", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .sheet(isPresented: $store.showPalette) { CommandPalette(store: store, filesOnly: false) }
        .sheet(isPresented: $store.quickOpen) { CommandPalette(store: store, filesOnly: true) }
        .sheet(isPresented: $store.showShortcuts) { ShortcutGuide() }
        .sheet(isPresented: $store.showFindReplace) { FindReplaceView(store: store) }
        .sheet(isPresented: $store.showGraph) { GraphView(store: store) }
        .sheet(isPresented: $store.showProperties) { PropertiesView(store: store) }
        .sheet(isPresented: $store.showDoctor) { LinkDoctorView(store: store) }
        .sheet(item: $store.smartResult) { result in
            if let session = store.session { SmartResultView(result: result, session: session) }
        }
        .sheet(isPresented: $store.showHistory) {
            if let session = store.session { HistoryView(session: session) }
        }
        .environment(\.layoutDirection, Self.layoutDirection)
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let path = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { store.openPath(path) }
        }
        .onContinueUserActivity("com.markvault.note") { activity in
            if let path = activity.userInfo?["path"] as? String { store.openPath(path) }
        }
        .task { await store.start() }
        .onChange(of: store.isDistractionFree) { _, hidden in
            withAnimation(.easeInOut(duration: 0.2)) { visibility = hidden ? .detailOnly : .all }
        }
    }
}

extension ContentView {
    /// Mirrors the interface when MarkVault runs in a right-to-left language (Persian, Arabic, Hebrew, Urdu),
    /// including Persian, which macOS itself does not offer as a system language.
    static var layoutDirection: LayoutDirection {
        if NSApp.userInterfaceLayoutDirection == .rightToLeft { return .rightToLeft }
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale.Language(identifier: language).characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }
}

#Preview("MarkVault workspace") {
    ContentView(store: LibraryStore()).frame(width: 1360, height: 850)
}

struct ShortcutGuide: View {
    @Environment(\.dismiss) private var dismiss
    private let shortcuts: [(LocalizedStringKey, String)] = [
        ("New note", "⌘N"), ("New folder", "⌘⇧N"), ("Open vault", "⌘O"), ("Save", "⌘S"),
        ("Quick Open", "⌘P"), ("Command palette", "⌘⇧P"),
        ("Bold", "⌘B"), ("Italic", "⌘I"), ("Inline code", "⌘⇧C"), ("Insert link", "⌘K"), ("Link to note", "⌘⇧K"), ("Insert block", "/"), ("Nest list item", "⇥ / ⇧⇥"),
        ("Find in editor", "⌘F"), ("Find & replace in vault", "⌥⌘F"), ("Graph", "⌥⌘G"), ("Cycle direction", "⌘⇧D"),
        ("Quick capture", "⌃⌥Space"), ("Today’s note", "⌘⇧T"), ("Focus mode", "⌥⌘↩"), ("Reader mode", "⌥⌘R"), ("Present", "⌥⌘P"), ("Export PDF", "⇧⌘E"), ("Print", "⌃⌘P"), ("Version history", "⌥⌘Y"), ("Save version", "⌥⌘S"), ("Copy Markdown", "⌥⇧⌘C"), ("Copy rich text", "⌃⇧⌘C"), ("Keyboard shortcuts", "⌘/")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Keep your hands on the keys", systemImage: "command").font(.title2.bold())
            Text("A few shortcuts for a quieter workflow.").foregroundStyle(.secondary)
            ForEach(shortcuts, id: \.1) { item in
                HStack { Text(item.0); Spacer(); Text(item.1).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary) }
            }
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(30).frame(width: 430)
    }
}
