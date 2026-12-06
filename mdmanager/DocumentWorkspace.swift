import SwiftUI
import AppKit
import MarkVaultCore

struct DocumentWorkspace: View {
    @Bindable var store: LibraryStore
    @Bindable var session: DocumentSession
    /// The second pane: no tab bar, with a button to close the pane.
    var secondary = false
    @State private var lineNumbers = false
    @State private var softWrap = true

    var body: some View {
        VStack(spacing: 0) {
            if !store.isDistractionFree {
            if secondary {
                HStack {
                    Image(systemName: "rectangle.split.2x1").foregroundStyle(.tertiary)
                    Text("Second pane").font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                    Spacer()
                    Button { store.secondaryURL = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Close the second pane").accessibilityLabel(Text("Close the second pane"))
                }.padding(.horizontal, 16).padding(.vertical, 12).background(.primary.opacity(0.025))
            } else {
                WorkspaceTabs(store: store)
            }
            HStack(spacing: 9) {
                Image(systemName: "folder").foregroundStyle(.tertiary)
                Text(session.id.deletingLastPathComponent().lastPathComponent).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: UIScale.shared.scaled(8))).foregroundStyle(.tertiary)
                Text(session.title).lineLimit(1)
                Spacer()
                Image(systemName: session.isDirty ? "circle.dotted" : "checkmark.circle")
                    .foregroundStyle(session.isDirty ? .orange : VaultStyle.accent)
                Text(session.isSaving ? "Saving…" : session.isDirty ? "Unsaved changes" : "Saved")
                    .foregroundStyle(.secondary)
            }.font(.system(size: UIScale.shared.scaled(10))).padding(.horizontal, 24).padding(.vertical, 14)

            HStack(spacing: 12) {
                Picker("Display mode", selection: $session.mode) {
                    ForEach(WorkspaceMode.allCases, id: \.self) { mode in
                        Label(mode.title, systemImage: mode.icon).tag(mode)
                    }
                }.pickerStyle(.segmented).fixedSize()  // label and segments always on one line
                Spacer()
                Menu {
                    Picker("Writing direction", selection: Binding(get: { session.direction },
                                                                   set: { session.setDirection($0) })) {
                        ForEach(TextDirection.allCases, id: \.self) { direction in
                            Label(direction.title, systemImage: direction.icon).tag(direction)
                        }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    Label(session.direction.rawValue.uppercased(), systemImage: session.direction.icon)
                        .font(.system(size: UIScale.shared.scaled(10), weight: .medium))
                        .accessibilityLabel(Text("Writing direction"))
                        .accessibilityValue(Text(session.direction.title))
                }.menuStyle(.borderlessButton).fixedSize().help("Writing direction (⌘⇧D cycles)")
                Menu {
                    ForEach(PreviewTheme.allCases, id: \.self) { theme in
                        Button(theme.title) { store.theme = theme }
                    }
                    Divider()
                    Button("Larger Text") { store.fontSize = min(28, store.fontSize + 1) }
                    Button("Smaller Text") { store.fontSize = max(12, store.fontSize - 1) }
                    Divider()
                    Toggle("Line Numbers", isOn: $lineNumbers)
                    Toggle("Soft Wrap", isOn: $softWrap)
                } label: { Image(systemName: "textformat.size").accessibilityLabel(Text("Appearance")) }
                    .menuStyle(.borderlessButton).fixedSize().help("Appearance")
                Button { store.toggleFavorite(session.id) } label: {
                    Image(systemName: store.favorites.contains(session.id.path) ? "star.fill" : "star")
                }.buttonStyle(.plain).help("Favorite note").accessibilityLabel(Text("Favorite note"))
                .accessibilityAddTraits(store.favorites.contains(session.id.path) ? .isSelected : [])
                Menu {
                    ForEach(CopyFormat.allCases) { format in
                        Button { store.copy(format) } label: { Label(format.title, systemImage: format.icon) }
                    }
                    Divider()
                    Menu("Export") {
                        ForEach(LibraryStore.ExportFormat.allCases) { format in
                            Button(format.title + "…") { store.export(format) }
                        }
                    }.disabled(store.isExporting)
                    Button("Print…") { store.printNote() }
                    ShareLink(item: session.id) { Label("Share…", systemImage: "square.and.arrow.up") }
                } label: { Image(systemName: "square.on.square").accessibilityLabel(Text("Copy as")) }
                    .menuStyle(.borderlessButton).fixedSize().help("Copy as")
                Button { PresentationController.present(session: session, theme: store.theme) } label: {
                    Image(systemName: "play.rectangle")
                }.buttonStyle(.plain).accessibilityLabel(Text("Start presentation"))
                .help("Present as slides (⌥⌘P). Separate slides with --- on its own line.")
                .contextMenu { Button("Slides & Speaker Notes…") { store.showSpeakerNotes = true } }
                Button { store.showSpeakerNotes = true } label: { Image(systemName: "rectangle.and.pencil.and.ellipsis") }
                    .buttonStyle(.plain).accessibilityLabel(Text("Slides & Speaker Notes"))
                    .help("See every slide and write speaker notes for each one")
                Button { store.showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel(Text("Version history"))
                    .buttonStyle(.plain).help("Version history (⌥⌘Y)")
                Button { store.showInspector.toggle() } label: { Image(systemName: "sidebar.right") }
                    .accessibilityLabel(Text("Toggle outline"))
                    .buttonStyle(.plain).help("Toggle outline")
            }
            .foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 15)
            Divider().opacity(0.6)
            }

            if session.conflict != nil {
                ConflictBanner(session: session)
            }
            if session.mergeOverlaps > 0 {
                HStack {
                    Label("Merged. \(session.mergeOverlaps) overlapping edits are marked with <<<<<<< — keep the text you want and delete the markers.",
                          systemImage: "arrow.triangle.merge").font(.caption)
                    Spacer()
                    Button("Done") { session.mergeOverlaps = 0 }
                }.padding(10).background(.orange.opacity(0.1))
            }
            if session.isWriteProtected {
                HStack {
                    Label("This file is read-only, so it can’t be edited here.", systemImage: "lock")
                        .font(.caption)
                    Spacer()
                    Button("Duplicate to Edit") { store.duplicate(session.id) }
                }.padding(10).background(.secondary.opacity(0.1))
            }
            if session.recovered {
                Label("Recovered unsaved writing. Review it, then save.", systemImage: "arrow.counterclockwise")
                    .font(.callout).padding(10).frame(maxWidth: .infinity).background(.orange.opacity(0.1))
            }
            if let error = session.errorMessage {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption)
                    Spacer()
                    Button("Retry Save") { session.errorMessage = nil; Task { await session.save() } }
                }.padding(10).background(.orange.opacity(0.12))
            }

            HStack(spacing: 0) {
                HSplitView {
                    if (session.mode != .preview || store.focusMode) && !store.readerMode {
                        VStack(spacing: 0) {
                            if !store.isDistractionFree { FormattingBar(session: session) }
                            MarkdownEditor(session: session, fontSize: store.focusMode ? store.fontSize + 1 : store.fontSize,
                                           showLineNumbers: lineNumbers, softWrap: softWrap,
                                           noteTitles: store.files.map(\.title), typewriter: store.focusMode,
                                           live: session.mode == .live,
                                           dimming: store.focusMode ? store.focusDimming : .off)
                        }
                        .frame(minWidth: 220)
                    }
                    if ((session.mode == .split || session.mode == .preview) && !store.focusMode) || store.readerMode {
                        MarkdownPreview(session: session) { store.followLink($0, from: session.id) }.frame(minWidth: 260)
                    }
                }
                if store.showInspector && !store.isDistractionFree {
                    Divider().opacity(0.5)
                    DocumentInspector(store: store, session: session)
                        .frame(width: 220)
                }
            }
            if !store.isDistractionFree { DocumentStatusBar(store: store, session: session) }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: session.mode) { _, _ in store.persistWorkspace() }
        // Handoff and system search: the note being read or edited.
        .userActivity("com.markvault.note", isActive: !secondary) { activity in
            activity.title = session.title
            activity.userInfo = ["path": session.id.path]
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch = false
        }
        .overlay(alignment: .topTrailing) {
            if store.isDistractionFree {
                HStack(spacing: 10) {
                    if store.focusMode {
                        Text(session.goal.map { "\(session.words) / \($0) words" } ?? "\(session.words) words").monospacedDigit()
                        Button("Exit Focus") { store.focusMode = false }.help("Exit focus mode (⌥⌘↩)")
                    } else {
                        Text("\(session.readingMinutes) min read").monospacedDigit()
                        Button("Exit Reader") { store.readerMode = false }.help("Exit reader mode (⌥⌘R)")
                    }
                }
                .font(.system(size: UIScale.shared.scaled(11))).foregroundStyle(.tertiary).buttonStyle(.plain)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.regularMaterial.opacity(0.6), in: Capsule())
                .padding(14)
            }
        }
    }
}

private struct WorkspaceTabs: View {
    @Bindable var store: LibraryStore
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(store.orderedSessions) { session in
                    let pinned = store.pinnedTabs.contains(session.id.path)
                    HStack(spacing: 7) {
                        Button { store.selectedURL = session.id } label: {
                            HStack(spacing: 7) {
                                Image(systemName: pinned ? "pin.fill" : "doc.text").foregroundStyle(VaultStyle.accent)
                                    .accessibilityLabel(pinned ? Text("Pinned") : Text(""))
                                Text(session.title).lineLimit(1)
                                if session.isDirty { Circle().fill(.orange).frame(width: 5, height: 5) }
                            }.padding(.leading, 15).padding(.vertical, 13)
                        }.buttonStyle(.plain)
                        if !pinned {
                            Button { Task { await store.close(session) } } label: {
                                Image(systemName: "xmark").font(.system(size: UIScale.shared.scaled(8))).foregroundStyle(.tertiary)
                            }.buttonStyle(.plain).padding(.trailing, 14).help("Close tab").accessibilityLabel(Text("Close tab"))
                        } else {
                            Spacer().frame(width: 8)
                        }
                    }
                    .contextMenu {
                        Button(pinned ? "Unpin Tab" : "Pin Tab") { store.togglePin(session) }
                        Button("Open in Second Pane") { store.openInSecondPane(session.id) }
                            .disabled(session.id == store.selectedURL)
                        Divider()
                        Button("Close Other Tabs") { store.closeOtherTabs(keeping: session) }
                        if !pinned { Button("Close Tab") { Task { await store.close(session) } } }
                    }
                    .font(.system(size: UIScale.shared.scaled(10), weight: store.selectedURL == session.id ? .medium : .regular))
                    .frame(maxWidth: 230)
                    // Backgrounds must not extend into the toolbar above (SwiftUI's default for colours).
                    .background(store.selectedURL == session.id ? Color(nsColor: .textBackgroundColor) : .clear,
                                ignoresSafeAreaEdges: [])
                    .overlay(alignment: .bottom) {
                        if store.selectedURL == session.id { Rectangle().fill(VaultStyle.accent).frame(height: 2) }
                    }
                    Divider().frame(height: 16)
                }
            }
        }.background(.primary.opacity(0.025), ignoresSafeAreaEdges: [])
    }
}

private struct DocumentStatusBar: View {
    let store: LibraryStore
    let session: DocumentSession
    var body: some View {
        HStack(spacing: 16) {
            if let goal = session.goal {
                HStack(spacing: 5) {
                    Gauge(value: Double(min(session.words, goal)), in: 0...Double(goal)) { EmptyView() }
                        .gaugeStyle(.accessoryCircularCapacity).scaleEffect(0.35).frame(width: 14, height: 14)
                        .tint(session.words >= goal ? .green : VaultStyle.accent)
                    Text("\(session.words) / \(goal) words").monospacedDigit()
                }.help("Word goal for this note (set goal: in front matter or a default in Settings)")
            } else {
                Text("\(session.words) words")
            }
            Text("\(session.text.count) characters")
            Text("\(session.readingMinutes) min read")
            Spacer()
            Text("\(store.wordsToday) today").monospacedDigit().help("Words written today")
            if store.streak > 0 {
                Label("\(store.streak)-day streak", systemImage: "flame").foregroundStyle(.orange)
                    .help("Days in a row with at least \(store.dailyWordGoal) words written")
            }
            Text("Markdown")
            Text("UTF-8")
            Label(session.direction.title, systemImage: session.direction.icon)
        }
        .font(.system(size: UIScale.shared.scaled(9))).foregroundStyle(.secondary)
        .padding(.horizontal, 22).padding(.vertical, 11)
        .background(.bar)
    }
}

private struct ConflictBanner: View {
    let session: DocumentSession
    @State private var showComparison = false
    var body: some View {
        HStack {
            Label("This note changed on disk. Your writing is safe in recovery.",
                    systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.caption)
            Spacer()
            Button("Compare") { showComparison = true }
            Button("Merge") { Task { session.mergeOverlaps = await session.mergeConflict() } }
                .help("Combine both versions; overlapping edits are marked for you to choose")
            Button("Keep Mine") { Task { await session.resolveConflict(keepMine: true) } }
            Button("Use Disk Version") { Task { await session.resolveConflict(keepMine: false) } }
        }.padding(12).background(.orange.opacity(0.12))
            .sheet(isPresented: $showComparison) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Resolve changes").font(.title2.bold())
                    HSplitView {
                        VStack {
                            Text("Your writing").bold()
                            ScrollView {
                                Text(session.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        VStack {
                            Text("On disk").bold()
                            ScrollView {
                                Text(session.conflict?.text ?? "").textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    Button("Done") { showComparison = false }.keyboardShortcut(.cancelAction)
                }.padding(24).frame(width: 800, height: 520)
            }
    }
}

/// Formatting buttons above the editor; each mirrors a Format menu command.
private struct FormattingBar: View {
    let session: DocumentSession

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                Button("Heading 1") { run(.prefix(.heading1)) }
                Button("Heading 2") { run(.prefix(.heading2)) }
                Button("Heading 3") { run(.prefix(.heading3)) }
            } label: { Image(systemName: "textformat.size").accessibilityLabel(Text("Heading")) }
                .menuStyle(.borderlessButton).fixedSize().help("Heading")
            item("bold", "Bold (⌘B)", .bold)
            item("italic", "Italic (⌘I)", .italic)
            item("strikethrough", "Strikethrough (⇧⌘X)", .strikethrough)
            item("chevron.left.forwardslash.chevron.right", "Inline Code (⇧⌘C)", .inlineCode)
            item("link", "Insert Link (⌘K)", .link)
            Divider().frame(height: 14).padding(.horizontal, 4)
            item("list.bullet", "Bulleted List", .prefix(.bullet))
            item("list.number", "Numbered List", .prefix(.numbered))
            item("checkmark.square", "Task", .prefix(.task))
            item("text.quote", "Quote", .prefix(.quote))
            Divider().frame(height: 14).padding(.horizontal, 4)
            item("tablecells", "Table", .snippet(.table))
            item("curlybraces", "Code Block", .snippet(.codeBlock))
            item("photo", "Image", .snippet(.image))
            Menu {
                ForEach([SlashCommand.callout, .math, .diagram, .divider, .footnote, .linkToNote, .date, .time], id: \.self) { command in
                    Button { run(command.editorCommand) } label: { Label(command.title, systemImage: command.icon) }
                }
                Divider()
                Button("Format Table") { run(.table(.format)) }
                Button("Add Row Below") { run(.table(.addRowBelow)) }
                Button("Add Column After") { run(.table(.addColumnAfter)) }
            } label: { Image(systemName: "plus").accessibilityLabel(Text("Insert")) }
                .menuStyle(.borderlessButton).fixedSize().help("Insert")
            Spacer()
        }
        .font(.system(size: UIScale.shared.scaled(12)))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(.bar.opacity(0.5))
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    private func item(_ symbol: String, _ title: LocalizedStringKey, _ command: EditorCommand) -> some View {
        Button { run(command) } label: { Image(systemName: symbol).frame(width: 24, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(title).accessibilityLabel(Text(title))
    }

    private func run(_ command: EditorCommand) {
        guard let editor = session.nativeEditor else { return }
        editor.window?.makeFirstResponder(editor)
        editor.perform(command)
    }
}
