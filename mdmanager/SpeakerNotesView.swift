import SwiftUI
import MarkVaultCore

/// Every slide of the open note beside its speaker notes, for writing notes before presenting.
/// Notes are saved into the note itself, as a `Note:` block at the end of each slide.
struct SpeakerNotesView: View {
    @Bindable var store: LibraryStore
    let session: DocumentSession
    @State private var state: PresentationState
    @Environment(\.dismiss) private var dismiss

    init(store: LibraryStore, session: DocumentSession) {
        self.store = store
        self.session = session
        _state = State(initialValue: PresentationState(session: session, fallbackTheme: store.theme))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if state.deck.count <= 1 && state.notes(at: 0).isEmpty && !session.text.contains("\n---") {
                Label("Separate slides with a line containing only --- (with an empty line above it). Each part becomes a slide.",
                      systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 22).padding(.top, 14)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(state.deck.indices), id: \.self) { slide in
                        row(slide)
                    }
                }
                .padding(22)
            }
            Divider()
            footer
        }
        .frame(minWidth: 820, idealWidth: 920, minHeight: 560, idealHeight: 720)
        .onDisappear { state.saveNotes() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Slides & Speaker Notes").font(.title2.bold())
                Text("\(session.title) · \(state.count) slides").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                state.saveNotes()
                dismiss()
                PresentationController.present(session: session, theme: store.theme)
            } label: { Label("Present", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
                .help("Start the presentation (⌥⌘P)")
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
    }

    private func row(_ slide: Int) -> some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    state.saveNotes()
                    dismiss()
                    PresentationController.present(session: session, theme: store.theme, from: slide)
                } label: {
                    SlideWebView(html: state.html[min(slide, state.html.count - 1)], assets: state.assets, zoom: 0.3)
                        .frame(width: 320, height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                        .allowsHitTesting(false)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Present from this slide")
                .accessibilityLabel(Text("Slide \(slide + 1). Present from this slide"))
                Text("Slide \(slide + 1)").font(.caption.bold()).foregroundStyle(.secondary).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("SPEAKER NOTES").font(.caption.bold()).foregroundStyle(.secondary)
                SpeakerNotesEditor(text: Binding(get: { state.notes(at: slide) }, set: { state.setNotes($0, at: slide) }),
                                   editable: state.canEditNotes, fontSize: UIScale.shared.scaled(14))
                    .frame(minHeight: 200)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("Notes are saved in the note as a “Note:” line at the end of each slide, and show only in the presenter view.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Done") { state.saveNotes(); dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
    }
}

/// Editable speaker notes with a hint when empty. Used in the presenter window and the Speaker Notes editor.
struct SpeakerNotesEditor: View {
    @Binding var text: String
    var editable = true
    var fontSize: CGFloat = 14

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: fontSize))
                .scrollContentBackground(.hidden)
                .disabled(!editable)
            if text.isEmpty {
                Text(editable ? "Type speaker notes for this slide. Only you see them, in the presenter view."
                              : "This note can’t be edited, so its speaker notes are read-only.")
                    .font(.system(size: fontSize))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5).padding(.top, 1)
                    .allowsHitTesting(false)
            }
        }
        .padding(8)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        .accessibilityLabel(Text("Speaker notes"))
    }
}
