import SwiftUI
import AppKit
import MarkVaultCore

/// Lists saved versions of a note, shows what changed since each one, and restores it.
struct HistoryView: View {
    let session: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [HistoryVersion] = []
    @State private var selection: HistoryVersion.ID?
    @State private var versionText = ""
    @State private var showChanges = true
    @State private var loadError: String?

    private var selected: HistoryVersion? { versions.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Version history").font(.title3.bold())
                    Text(session.title).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Save Version Now") { Task { await session.saveVersion(); await load() } }
                    .help("Keep the current text as a version")
            }.padding(18)
            Divider()
            HSplitView {
                List(selection: $selection) {
                    if versions.isEmpty {
                        Text("No versions yet. MarkVault keeps the previous text every few minutes while you write.")
                            .font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
                    }
                    ForEach(versions) { version in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(version.date, format: .relative(presentation: .named)).font(.system(size: 12, weight: .medium))
                            HStack(spacing: 6) {
                                Text(version.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                                Text("·")
                                Text(version.reasonTitle)
                            }.font(.system(size: 10)).foregroundStyle(.secondary)
                            Text(version.size.formatted(.byteCount(style: .file))).font(.system(size: 9)).foregroundStyle(.tertiary)
                        }.padding(.vertical, 4).tag(version.id)
                    }
                }
                .listStyle(.sidebar)
                .frame(minWidth: 210, idealWidth: 230, maxWidth: 300)

                VStack(spacing: 0) {
                    if let selected {
                        HStack {
                            Picker("Show", selection: $showChanges) {
                                Text("Changes since").tag(true)
                                Text("Full text").tag(false)
                            }.pickerStyle(.segmented).labelsHidden().fixedSize()
                            Spacer()
                            if showChanges {
                                let counts = diffCounts
                                Text("+\(counts.added)").foregroundStyle(.green)
                                Text("−\(counts.removed)").foregroundStyle(.red)
                            }
                        }.font(.caption).padding(12)
                        Divider()
                        ScrollView {
                            if showChanges { DiffList(lines: diff) } else {
                                Text(versionText).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                            }
                        }
                        Divider()
                        HStack {
                            Text(showChanges ? "Red lines are in this version; green lines were added since."
                                 : "Saved \(selected.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Copy Text") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(versionText, forType: .string)
                            }
                            Button("Restore This Version") {
                                Task { await session.restore(versionText); dismiss() }
                            }.buttonStyle(.borderedProminent).disabled(versionText == session.text)
                        }.padding(12)
                    } else {
                        ContentUnavailableView("Choose a version", systemImage: "clock.arrow.circlepath",
                                               description: Text("Select a version to see what changed."))
                    }
                }.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
            if let loadError {
                Label(loadError, systemImage: "exclamationmark.triangle").font(.caption).padding(8)
                    .frame(maxWidth: .infinity).background(.orange.opacity(0.12))
            }
            Divider()
            HStack {
                Text("Versions are stored on this Mac, outside your vault.").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
        }
        .frame(width: 860, height: 600)
        .task { await load() }
        .onChange(of: selection) { _, _ in Task { await loadSelected() } }
    }

    private var diff: [LineDiff.Line] { LineDiff.compare(versionText, session.text) }
    private var diffCounts: (added: Int, removed: Int) {
        let lines = diff
        return (lines.filter { $0.kind == .added }.count, lines.filter { $0.kind == .removed }.count)
    }

    private func load() async {
        do {
            versions = try await session.history.versions(for: session.id)
            if selection == nil || !versions.contains(where: { $0.id == selection }) { selection = versions.first?.id }
            await loadSelected()
        } catch { loadError = error.localizedDescription }
    }

    private func loadSelected() async {
        guard let selected else { versionText = ""; return }
        do { versionText = try await session.history.read(selected) }
        catch { loadError = error.localizedDescription }
    }
}

private struct DiffList: View {
    let lines: [LineDiff.Line]
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 8) {
                    Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                        .foregroundStyle(line.kind == .added ? .green : line.kind == .removed ? .red : .secondary)
                        .frame(width: 10)
                    Text(line.text.isEmpty ? " " : line.text)
                        .foregroundStyle(line.kind == .same ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 14).padding(.vertical, 2)
                .background(line.kind == .added ? Color.green.opacity(0.10) : line.kind == .removed ? Color.red.opacity(0.10) : .clear)
            }
        }.padding(.vertical, 10)
    }
}
