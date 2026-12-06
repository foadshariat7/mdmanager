import SwiftUI
import AppKit
import MarkVaultCore

/// The Settings window (⌘,): appearance, writing, privacy, capture, and integration options.
struct SettingsView: View {
    @Bindable var store: LibraryStore
    let hotKeyRegistered: Bool

    var body: some View {
        Form {
            Picker("Preview theme", selection: $store.theme) {
                ForEach(PreviewTheme.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Slider(value: $store.fontSize, in: 12...28, step: 1) { Text("Text size") }
            Picker("Interface text", selection: Binding(get: { UIScale.shared.size }, set: { UIScale.shared.size = $0 })) {
                ForEach(UIScale.Size.allCases) { Text($0.title).tag($0) }
            }
            Section("Keyboard shortcuts") { ShortcutSettings() }
            Section("Git") {
                TextField("Name for commits", text: $store.gitName)
                TextField("Email for commits", text: $store.gitEmail)
                Text("Used when the vault is a Git repository. MarkVault can’t read your ~/.gitconfig from its sandbox.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("On-device smart tools") {
                Toggle("Summaries, tag suggestions, and outlines", isOn: $store.smartToolsEnabled)
                Text(SmartTools.modelAvailable
                     ? "Uses Apple’s on-device language model. Nothing leaves your Mac."
                     : "Uses the on-device NaturalLanguage framework. Nothing leaves your Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Focus and goals") {
                Picker("In Focus mode, highlight", selection: $store.focusDimming) {
                    Text("Everything").tag(LibraryStore.FocusDimming.off)
                    Text("Current paragraph").tag(LibraryStore.FocusDimming.paragraph)
                    Text("Current sentence").tag(LibraryStore.FocusDimming.sentence)
                }
                Stepper("Daily goal: \(store.dailyWordGoal) words", value: $store.dailyWordGoal, in: 50...10_000, step: 50)
                Stepper(store.defaultNoteGoal == 0 ? "Note goal: none" : "Note goal: \(store.defaultNoteGoal) words",
                        value: $store.defaultNoteGoal, in: 0...100_000, step: 250)
                Text("A note can set its own goal with goal: 1000 in its front matter. Days that reach the daily goal build your streak.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Writing direction") {
                Picker("Notes without a direction", selection: $store.defaultDirection) {
                    Text("Automatic (first letter)").tag(TextDirection.auto)
                    Text("Right to left").tag(TextDirection.rtl)
                    Text("Left to right").tag(TextDirection.ltr)
                }
                Picker("Numbers in right-to-left text", selection: $store.digits) {
                    Text(verbatim: "123").tag(Bidi.Digits.western)
                    Text(verbatim: "۱۲۳ (Persian)").tag(Bidi.Digits.persian)
                    Text(verbatim: "١٢٣ (Arabic)").tag(Bidi.Digits.arabic)
                }
                Text("A note's own “dir:” setting always wins. End a paragraph with {dir=rtl} or {dir=ltr} to set just that paragraph.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Preview typography") {
                Picker("Typeface", selection: $store.previewFont) {
                    Text("System").tag(PreviewFont.system)
                    Text("Serif").tag(PreviewFont.serif)
                    Text("Naskh (Arabic script)").tag(PreviewFont.naskh)
                    Text("Rounded").tag(PreviewFont.rounded)
                }
                Slider(value: $store.lineHeight, in: 1.3...2.4, step: 0.05) {
                    Text("Line spacing")
                }
                Slider(value: $store.contentWidth, in: 560...1200, step: 20) { Text("Text width") }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Custom CSS")
                    TextEditor(text: $store.customCSS)
                        .font(.system(.caption, design: .monospaced))
                        .frame(height: 90)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary))
                        .accessibilityLabel(Text("Custom CSS"))
                    Text("Applied after the theme, e.g. article { font-size: 18px }. Remote files stay blocked.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Quick capture") {
                LabeledContent("Shortcut", value: hotKeyRegistered ? "⌃⌥Space, or the menu bar tray"
                                                             : "Menu bar tray (⌃⌥Space is used by another app)")
                Picker("Save to", selection: $store.captureVaultPath) {
                    Text("The vault that is open").tag("")
                    ForEach(store.vaults) { vault in Text(vault.name).tag(vault.url.path) }
                }
                Picker("Each capture", selection: $store.captureAsSeparateNotes) {
                    Text("Adds to one Inbox note").tag(false)
                    Text("Becomes a note in an Inbox folder").tag(true)
                }
                TextField(store.captureAsSeparateNotes ? "Inbox folder" : "Inbox note", text: $store.inboxName,
                        prompt: Text(verbatim: "Inbox"))
            }
            Section("Folders in each vault") {
                TextField("Daily notes", text: $store.dailyFolder, prompt: Text(verbatim: "Daily"))
                TextField("Templates", text: $store.templatesFolder, prompt: Text(verbatim: "Templates"))
                Text("Notes in the templates folder appear in New from Template. A template named “Daily” shapes daily notes. Placeholders: {{title}} {{date}} {{time}} {{weekday}} {{clipboard}}")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Privacy") {
                Toggle("Show images from the web in previews", isOn: $store.remoteImages)
                Text("Off by default. When on, https images in your notes are downloaded by the preview; nothing else ever leaves your Mac. Scripts and other remote content stay blocked.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.formStyle(.grouped).frame(width: 520, height: 680)
    }
}
