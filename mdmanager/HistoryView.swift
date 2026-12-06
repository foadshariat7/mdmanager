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
    @State private var mode = Mode.changes
    private enum Mode: Hashable { case changes, sideBySide, text }
    private var showChanges: Bool { mode != .text }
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
                    // Timeline: versions grouped by day, newest first.
                    ForEach(days, id: \.self) { day in
                        Section(day.formatted(date: .complete, time: .omitted)) {
                            ForEach(versions.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }) { version in
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(spacing: 0) {
                                        Circle()
                                            .fill(version.reason == "Saved version" ? Color.accentColor : VaultStyle.accent.opacity(0.7))
                                            .frame(width: 9, height: 9).padding(.top, 4)
                                        Rectangle().fill(.quaternary).frame(width: 1.5)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(version.date, format: .dateTime.hour().minute())
                                            .font(.system(size: UIScale.shared.scaled(12), weight: .medium))
                                        Text(version.reasonTitle).font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
                                        Text(version.size.formatted(.byteCount(style: .file)))
                                            .font(.system(size: UIScale.shared.scaled(9))).foregroundStyle(.tertiary)
                                    }
                                }.padding(.vertical, 2).tag(version.id)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .frame(minWidth: 210, idealWidth: 230, maxWidth: 300)

                VStack(spacing: 0) {
                    if let selected {
                        HStack {
                            Picker("Show", selection: $mode) {
                                Text("Changes since").tag(Mode.changes)
                                Text("Side by side").tag(Mode.sideBySide)
                                Text("Full text").tag(Mode.text)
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
                            if mode == .changes {
                                DiffList(lines: diff)
                            } else if mode == .sideBySide {
                                SideBySideDiff(rows: LineDiff.sideBySide(versionText, session.text))
                            } else {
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

    private var days: [Date] {
        Array(Set(versions.map { Calendar.current.startOfDay(for: $0.date) })).sorted(by: >)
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
        do {
            versionText = try await session.history.read(selected)
        } catch {
            loadError = error.localizedDescription
        }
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
                .font(.system(size: UIScale.shared.scaled(12), design: .monospaced))
                .padding(.horizontal, 14).padding(.vertical, 2)
                .background(line.kind == .added ? Color.green.opacity(0.10) : line.kind == .removed ? Color.red.opacity(0.10) : .clear)
            }
        }.padding(.vertical, 10)
    }
}

/// Two columns: this version on the left, the current text on the right, changed lines highlighted.
private struct SideBySideDiff: View {
    let rows: [LineDiff.Row]
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("This version").frame(maxWidth: .infinity, alignment: .leading)
                Text("Now").frame(maxWidth: .infinity, alignment: .leading)
            }.font(.caption.bold()).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 6)
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 1) {
                        cell(row.left, changed: row.left?.kind == .removed, color: .red)
                        cell(row.right, changed: row.right?.kind == .added, color: .green)
                    }
                }
            }
        }.padding(.vertical, 6)
    }

    private func cell(_ line: LineDiff.Line?, changed: Bool, color: Color) -> some View {
        Text(line.map { $0.text.isEmpty ? " " : $0.text } ?? " ")
            .font(.system(size: UIScale.shared.scaled(12), design: .monospaced))
            .foregroundStyle(changed ? .primary : .secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 2)
            .background(changed ? color.opacity(0.10) : line == nil ? Color.primary.opacity(0.03) : .clear)
            .textSelection(.enabled)
    }
}
