import SwiftUI
import MarkVaultCore

/// A database-style table of front-matter properties across the vault. Click a header to sort,
/// edit a cell and press Return to save it to that note, click a title to open the note.
struct PropertiesView: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [(file: VaultFile, fields: [String: String])] = []
    @State private var columns: [String] = []
    @State private var sortKey: String?
    @State private var ascending = true
    @State private var filter = ""
    @State private var onlyWithProperties = true

    private static let maxColumns = 10

    private var visibleRows: [(file: VaultFile, fields: [String: String])] {
        var result = rows.filter { !onlyWithProperties || !$0.fields.isEmpty }
        if !filter.isEmpty {
            let needle = SearchNormalizer.normalize(filter)
            result = result.filter { row in
                SearchNormalizer.normalize(row.file.title).contains(needle)
                    || row.fields.values.contains { SearchNormalizer.normalize($0).contains(needle) }
            }
        }
        guard let sortKey else { return result }
        return result.sorted { a, b in
            let left = sortKey == "" ? a.file.title : a.fields[sortKey] ?? ""
            let right = sortKey == "" ? b.file.title : b.fields[sortKey] ?? ""
            let order = left.localizedStandardCompare(right)
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Properties").font(.title3.bold())
                TextField("Filter", text: $filter).textFieldStyle(.roundedBorder).frame(width: 200)
                Toggle("Only notes with properties", isOn: $onlyWithProperties).toggleStyle(.checkbox)
                Spacer()
                Text("\(visibleRows.count) notes").font(.caption).foregroundStyle(.secondary)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(14)
            Divider()
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        ForEach(visibleRows, id: \.file.url) { row in
                            HStack(spacing: 0) {
                                Button { Task { await store.open(row.file.url) }; dismiss() } label: {
                                    Text(row.file.title).lineLimit(1).frame(width: 220, alignment: .leading)
                                }.buttonStyle(.plain).foregroundStyle(VaultStyle.accent).padding(.horizontal, 8)
                                ForEach(columns, id: \.self) { key in
                                    PropertyCell(value: row.fields[key] ?? "") { newValue in
                                        Task {
                                            await store.setProperty(key, to: newValue, in: row.file)
                                            reload()
                                        }
                                    }
                                    .frame(width: 160)
                                    .accessibilityLabel(Text("\(row.file.title), \(key)"))
                                }
                            }
                            .padding(.vertical, 3)
                            Divider().opacity(0.4)
                        }
                    } header: {
                        HStack(spacing: 0) {
                            header("Note", key: "", width: 220)
                            ForEach(columns, id: \.self) { header($0, key: $0, width: 160) }
                        }
                        .padding(.vertical, 6)
                        .background(.bar)
                    }
                }
            }
            if columns.isEmpty {
                ContentUnavailableView("No properties yet", systemImage: "tablecells",
                                       description: Text("Add properties such as status or date in a note’s Details tab."))
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .onAppear(perform: reload)
    }

    private func header(_ title: String, key: String, width: CGFloat) -> some View {
        Button {
            if sortKey == key { ascending.toggle() } else { sortKey = key; ascending = true }
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.caption.bold())
                if sortKey == key { Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: UIScale.shared.scaled(8), weight: .bold)) }
            }.frame(width: width - 16, alignment: .leading)
        }
        .buttonStyle(.plain).padding(.horizontal, 8)
        .help("Sort by \(title)")
    }

    /// Columns: the most-used property names (direction is shown in Details, not here).
    private func reload() {
        rows = store.properties()
        var counts: [String: Int] = [:]
        for row in rows { for key in row.fields.keys where key != "dir" { counts[key, default: 0] += 1 } }
        columns = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(Self.maxColumns).map(\.key)
    }
}

private struct PropertyCell: View {
    let value: String
    let commit: (String) -> Void
    @State private var draft = ""

    var body: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .font(.system(size: UIScale.shared.scaled(12)))
            .padding(.horizontal, 8)
            .onSubmit { if draft != value { commit(draft) } }
            .onAppear { draft = value }
            .onChange(of: value) { _, newValue in draft = newValue }
    }
}
