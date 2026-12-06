import SwiftUI
import MarkVaultCore

/// Broken links, missing images, and unused assets in the vault, each with a one-click fix.
struct LinkDoctorView: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var report: LinkDoctor.Report?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Link & Asset Doctor", systemImage: "stethoscope").font(.title3.bold())
                Spacer()
                Button("Scan Again") { Task { await scan() } }.disabled(working)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            if let report {
                if report.isClean {
                    ContentUnavailableView("Everything checks out", systemImage: "checkmark.seal",
                                           description: Text("No broken links, missing images, or unused files."))
                } else {
                    List {
                        if !report.brokenLinks.isEmpty {
                            Section("Broken links (\(report.brokenLinks.count))") {
                                ForEach(report.brokenLinks) { item in brokenRow(item) }
                            }
                        }
                        if !report.missingImages.isEmpty {
                            Section("Missing images (\(report.missingImages.count))") {
                                ForEach(report.missingImages) { item in imageRow(item) }
                            }
                        }
                        if !report.unusedAssets.isEmpty {
                            Section("Files no note uses (\(report.unusedAssets.count))") {
                                ForEach(report.unusedAssets, id: \.self) { path in
                                    HStack {
                                        Image(systemName: path.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "photo")
                                            .foregroundStyle(.secondary)
                                        Text(path).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Button("Move to Trash") { fix { await store.trashAsset(path) } }
                                    }
                                }
                            }
                        }
                    }.listStyle(.inset)
                }
            } else {
                ProgressView("Checking your vault…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 760, height: 540)
        .task { await scan() }
        .disabled(working)
    }

    private func title(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    private func brokenRow(_ item: LinkDoctor.BrokenLink) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("[[\(item.target)]]").font(.system(.body, design: .monospaced))
                Button("\(title(item.source)), line \(item.line)") { Task { await store.open(item.source, line: item.line) } }
                    .buttonStyle(.link).font(.caption)
            }
            Spacer()
            if let suggestion = item.suggestion {
                Button("Link to “\(suggestion)”") {
                    fix { await store.rewriteNote(item.source, reason: "Before link update") {
                        LinkDoctor.relinking(item, to: suggestion, in: $0)
                    } }
                }
            }
            Button("Create Note") { fix { await store.createNote(named: item.target, beside: item.source) } }
        }
    }

    private func imageRow(_ item: LinkDoctor.MissingImage) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.path).font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Button("\(title(item.source)), line \(item.line)") { Task { await store.open(item.source, line: item.line) } }
                    .buttonStyle(.link).font(.caption)
            }
            Spacer()
            if let replacement = item.replacement {
                Button("Use \(replacement)") {
                    fix { await store.rewriteNote(item.source, reason: "Before link update") {
                        LinkDoctor.fixingImage(item, replacement: replacement, in: $0)
                    } }
                }
            }
            Button("Remove Image") {
                fix { await store.rewriteNote(item.source, reason: "Before link update") {
                    LinkDoctor.fixingImage(item, replacement: nil, in: $0)
                } }
            }
        }
    }

    private func fix(_ action: @escaping () async -> Void) {
        Task {
            working = true
            await action()
            try? await Task.sleep(for: .milliseconds(600))   // let the library re-index
            await scan()
            working = false
        }
    }

    private func scan() async {
        report = await store.diagnose()
    }
}
