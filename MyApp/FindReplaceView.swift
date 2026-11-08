import SwiftUI
import MarkVaultCore

/// Find and replace with regular expressions, case, and whole-word options, in one note or the whole vault.
struct FindReplaceView: View {
    @Bindable var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("find.regex") private var regex = false
    @AppStorage("find.caseSensitive") private var caseSensitive = false
    @AppStorage("find.wholeWord") private var wholeWord = false
    @AppStorage("find.wholeVault") private var wholeVault = false
    @State private var query = ""
    @State private var replacement = ""
    @State private var results: [(file: VaultFile, matches: [FindMatch])] = []
    @State private var problem: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var confirmReplace = false
    @FocusState private var findFocused: Bool

    private var findQuery: FindQuery { FindQuery(query, regex: regex, caseSensitive: caseSensitive, wholeWord: wholeWord) }
    private var matchCount: Int { results.reduce(0) { $0 + $1.matches.count } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find & Replace").font(.title3.bold())
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Find").foregroundStyle(.secondary)
                    TextField("Text or pattern", text: $query).textFieldStyle(.roundedBorder).focused($findFocused)
                        .font(.system(.body, design: regex ? .monospaced : .default))
                }
                GridRow {
                    Text("Replace").foregroundStyle(.secondary)
                    TextField(regex ? "Replacement — use $1, $2 for groups" : "Replacement", text: $replacement)
                        .textFieldStyle(.roundedBorder)
                }
            }
            HStack(spacing: 14) {
                Toggle("Regular expression", isOn: $regex)
                Toggle("Match case", isOn: $caseSensitive)
                Toggle("Whole words", isOn: $wholeWord)
                Spacer()
                Picker("Search in", selection: $wholeVault) {
                    Text("This note").tag(false)
                    Text("All notes").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }.toggleStyle(.checkbox).font(.callout)

            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            List {
                ForEach(results, id: \.file.url) { group in
                    Section {
                        ForEach(group.matches) { match in
                            Button { Task { await store.open(group.file.url, line: match.line) } } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("\(match.line)").monospacedDigit().foregroundStyle(.tertiary)
                                        .frame(minWidth: 28, alignment: .trailing)
                                    Text(highlighted(match)).lineLimit(2)
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    } header: {
                        Text("\(group.file.title) — \(group.matches.count)")
                    }
                }
            }
            .listStyle(.inset)
            .overlay {
                if results.isEmpty && !query.isEmpty && problem == nil {
                    ContentUnavailableView("No matches", systemImage: "magnifyingglass")
                }
            }
            HStack {
                Text(matchCount == 0 ? "" : "\(matchCount) matches in \(results.count) notes")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Replace All…") { confirmReplace = true }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(matchCount == 0)
                    .help("Replace every match (⌘↩)")
            }
        }
        .padding(20)
        .frame(width: 720, height: 520)
        .onAppear { findFocused = true }
        .onChange(of: findQuery) { _, _ in search() }
        .onChange(of: wholeVault) { _, _ in search() }
        .confirmationDialog("Replace \(matchCount) matches in \(results.count) notes?", isPresented: $confirmReplace) {
            Button("Replace All", role: .destructive) {
                let query = findQuery, template = replacement, scope = wholeVault
                Task {
                    let result = await store.replaceAll(query, with: template, wholeVault: scope)
                    store.toast = String(localized: "Replaced \(result.replacements) in \(result.notes) notes")
                    search()
                }
            }
        } message: {
            Text("A version of each changed note is saved first, so you can restore it from Version History.")
        }
    }

    private func search() {
        searchTask?.cancel()
        let query = findQuery
        let targets = store.findTargets(wholeVault: wholeVault)
        guard !query.text.isEmpty else { results = []; problem = nil; return }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) { () -> Result<[(VaultFile, [FindMatch])], FindError> in
                var groups: [(VaultFile, [FindMatch])] = []
                for target in targets {
                    switch FindReplace.matches(in: target.text, query: query, limit: 500) {
                    case .success(let matches): if !matches.isEmpty { groups.append((target.file, matches)) }
                    case .failure(let error): return .failure(error)
                    }
                }
                return .success(groups)
            }.value
            guard !Task.isCancelled else { return }
            switch found {
            case .success(let groups):
                results = groups.map { (file: $0.0, matches: $0.1) }
                problem = nil
            case .failure(.invalidPattern(let message)):
                results = []
                problem = String(localized: "That pattern isn’t valid: \(message)")
            case .failure(.empty):
                results = []
            }
        }
    }

    private func highlighted(_ match: FindMatch) -> AttributedString {
        var text = AttributedString(match.lineText)
        let pieces = match.lineText.components(separatedBy: "\n")
        guard pieces.count == 1 else { return text }
        // Highlight the first occurrence of the matched text within its line.
        if case let .success(expression) = findQuery.expression(),
           let found = expression.firstMatch(in: match.lineText, range: NSRange(location: 0, length: (match.lineText as NSString).length)),
           let range = Range(found.range, in: match.lineText),
           let attributed = Range(range, in: text) {
            text[attributed].backgroundColor = .yellow.opacity(0.45)
            text[attributed].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}
