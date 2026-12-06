import SwiftUI
import MarkVaultCore

struct DocumentInspector: View {
    @Bindable var store: LibraryStore
    @Bindable var session: DocumentSession
    @State private var tab = Tab.outline
    private enum Tab: CaseIterable { case outline, links, details }
    private var metadata: Bool { tab == .details }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Button { tab = .outline } label: { Text("Outline").foregroundStyle(tab == .outline ? .primary : .secondary) }
                Button { tab = .links } label: {
                    HStack(spacing: 3) {
                        Text("Links")
                        let count = store.backlinks[session.id]?.count ?? 0
                        if count > 0 { Text("\(count)").font(.system(size: UIScale.shared.scaled(9))).foregroundStyle(VaultStyle.accent) }
                    }.foregroundStyle(tab == .links ? .primary : .secondary)
                }
                Button { tab = .details } label: { Text("Details").foregroundStyle(tab == .details ? .primary : .secondary) }
                Spacer()
            }.font(.system(size: UIScale.shared.scaled(11), weight: .medium)).buttonStyle(.plain).padding(18)
            Divider().opacity(0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if tab == .links {
                        LinksPanel(store: store, session: session)
                    } else if metadata {
                        let matter = FrontMatter(session.text)
                        Text("FRONT MATTER").font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1)
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 12)
                        if matter.fields.isEmpty {
                            Text("No properties yet. Add one below; it is saved in a YAML block at the top of the note.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(matter.fields.keys.sorted().filter { $0 != "dir" }, id: \.self) { key in
                            PropertyRow(key: key, value: matter.fields[key] ?? "") { newValue in
                                session.edit(FrontMatter.setting(key, to: newValue, in: session.text))
                            } remove: {
                                session.edit(FrontMatter.removing(key, in: session.text))
                            }
                        }
                        NewPropertyRow { key, value in
                            session.edit(FrontMatter.setting(key, to: value, in: session.text))
                        }
                        Button("All Properties…") { store.showProperties = true }
                            .controlSize(.small).padding(.top, 4)
                            .help("A table of properties across every note")
                        Divider().padding(.vertical, 8)
                        Text("DIRECTION").font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1)
                            .foregroundStyle(.tertiary)
                        Picker("Direction", selection: Binding(get: { session.direction }, set: { session.setDirection($0) })) {
                            Text("Automatic").tag(TextDirection.auto)
                            Text("Left to right").tag(TextDirection.ltr)
                            Text("Right to left").tag(TextDirection.rtl)
                        }.labelsHidden().padding(.top, 7)
                        Text("Saved in your note’s front matter.").font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.tertiary)
                    } else {
                        Text("ON THIS PAGE").font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1)
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 12)
                        ForEach(session.rendered?.headings ?? []) { heading in
                            Button {
                                session.selectedHeading = heading.id
                                session.reveal(line: heading.line)
                            } label: {
                                HStack(alignment: .top, spacing: 7) {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(session.selectedHeading == heading.id ? VaultStyle.accent : .clear)
                                        .frame(width: 2, height: 12)
                                    Text(heading.title)
                                        .font(.system(size: heading.level == 1 ? 11 : 10,
                                                      weight: heading.level == 1 ? .medium : .regular))
                                        .foregroundStyle(session.selectedHeading == heading.id ? VaultStyle.accent : .secondary)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }.padding(.leading, CGFloat(max(0, heading.level - 2)) * 9).padding(.vertical, 7)
                            }.buttonStyle(.plain)
                        }
                        if session.rendered?.headings.isEmpty == true {
                            Text("Add a heading with # to give your note a little structure.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(16)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "leaf").font(.system(size: UIScale.shared.scaled(18))).foregroundStyle(VaultStyle.accent.opacity(0.6))
                Text("One thought at a time.").font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.tertiary)
            }.padding(22)
        }.background(.primary.opacity(0.015))
    }
}

private struct LinksPanel: View {
    @Bindable var store: LibraryStore
    let session: DocumentSession
    @State private var mentions: [(file: VaultFile, mention: MentionFinder.Mention)] = []
    @State private var searchedMentions = false

    private func loadMentions() async {
        mentions = await store.unlinkedMentions(of: session.id)
        searchedMentions = true
    }

    var body: some View {
        let backlinks = store.backlinks[session.id] ?? []
        let outgoing = WikiLinks.links(in: session.text)
        VStack(alignment: .leading, spacing: 4) {
            Text("LINKED FROM").font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1).foregroundStyle(.tertiary)
                .padding(.bottom, 8)
            if backlinks.isEmpty {
                Text("No other note links here yet. Link to this note with [[\(session.title)]].")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            ForEach(backlinks) { link in
                Button { Task { await store.open(link.source.url, line: link.line) } } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(link.source.title, systemImage: "arrow.turn.down.right")
                            .font(.system(size: UIScale.shared.scaled(11), weight: .medium)).foregroundStyle(VaultStyle.accent)
                        Text(link.context).font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary).lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open \(link.source.relativePath) at line \(link.line)")
            }
            Divider().padding(.vertical, 12)
            Text("UNLINKED MENTIONS").font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 8)
            if mentions.isEmpty {
                Text(searchedMentions ? "No other note mentions “\(session.title)” without linking it." : "Looking for mentions…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(mentions.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 6) {
                    Button { Task { await store.open(item.file.url, line: item.mention.line) } } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.file.title).font(.system(size: UIScale.shared.scaled(11), weight: .medium))
                            Text(item.mention.context).font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button("Link") {
                        Task {
                            await store.link(item.mention, in: item.file, to: session.title)
                            await loadMentions()
                        }
                    }.controlSize(.small).help("Turn this mention into [[\(session.title)]]")
                }.padding(.vertical, 4)
            }
            Divider().padding(.vertical, 12)
            Text("IN THIS NOTE").font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1).foregroundStyle(.tertiary)
                .padding(.bottom, 8)
            if outgoing.isEmpty {
                Text("Type [[ and a note name to link to it.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(outgoing.enumerated()), id: \.offset) { _, link in
                let destination = store.resolve(link.target, from: session.id)
                Button {
                    var components = URLComponents()
                    components.scheme = WikiLinks.scheme
                    components.path = link.target
                    if let url = components.url { store.followLink(url, from: session.id) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: destination == nil ? "questionmark.circle" : "doc.text")
                            .foregroundStyle(destination == nil ? .orange : VaultStyle.accent)
                        Text(link.alias ?? link.target).lineLimit(1)
                        Spacer(minLength: 0)
                    }.font(.system(size: UIScale.shared.scaled(11))).foregroundStyle(destination == nil ? .secondary : .primary)
                        .padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain).help(destination == nil ? "Not created yet. Click to create it." : "Open note")
            }
        }
        // Re-scan when the note or its backlinks change.
        .task(id: "\(session.id.path)#\(store.backlinks[session.id]?.count ?? 0)") { await loadMentions() }
    }
}

/// One editable front-matter property: edit the value and press Return, or remove it.
private struct PropertyRow: View {
    let key: String
    let value: String
    let commit: (String) -> Void
    let remove: () -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(key).font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                Spacer()
                Button(action: remove) { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).foregroundStyle(.tertiary)
                    .help("Remove \(key)").accessibilityLabel(Text("Remove \(key)"))
            }
            TextField(key, text: $draft)
                .textFieldStyle(.roundedBorder).font(.system(size: UIScale.shared.scaled(11)))
                .onSubmit { if draft != value { commit(draft) } }
                .accessibilityLabel(Text(key))
        }
        .padding(.bottom, 8)
        .onAppear { draft = value }
        .onChange(of: value) { _, newValue in draft = newValue }
    }
}

private struct NewPropertyRow: View {
    let add: (String, String) -> Void
    @State private var key = ""
    @State private var value = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ADD PROPERTY").font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).tracking(1).foregroundStyle(.tertiary)
            TextField("Name (e.g. status)", text: $key).textFieldStyle(.roundedBorder).font(.system(size: UIScale.shared.scaled(11)))
            TextField("Value", text: $value).textFieldStyle(.roundedBorder).font(.system(size: UIScale.shared.scaled(11)))
                .onSubmit(submit)
            Button("Add", action: submit).controlSize(.small).disabled(cleanKey.isEmpty)
        }.padding(.top, 4)
    }

    private var cleanKey: String {
        key.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-").filter { !":#[]{}".contains($0) }
    }

    private func submit() {
        guard !cleanKey.isEmpty else { return }
        add(cleanKey, value)
        key = ""
        value = ""
    }
}
