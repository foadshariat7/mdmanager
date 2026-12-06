import SwiftUI
import MarkVaultCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Optional on-device helpers: summary, tag suggestions, outline. Off by default (Settings).
/// Uses Apple's on-device language model when the Mac has it, otherwise the NaturalLanguage framework.
/// Nothing is sent off the Mac in either case.
@MainActor
enum SmartTools {
    enum Action: String, Identifiable, CaseIterable {
        case summarize, suggestTags, outline
        var id: Self { self }
        var title: String {
            switch self {
            case .summarize: String(localized: "Summarize")
            case .suggestTags: String(localized: "Suggest Tags")
            case .outline: String(localized: "Generate Outline")
            }
        }
    }

    struct Result: Identifiable {
        let id = UUID()
        let action: Action
        let text: String
        let tags: [String]
        let engine: String
    }

    static var modelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return SystemLanguageModel.default.availability == .available }
        #endif
        return false
    }

    static func run(_ action: Action, text: String, vaultTags: [String]) async -> Result {
        if action == .suggestTags {
            let tags = SmartText.suggestedTags(for: text, existing: vaultTags)
            return Result(action: action, text: tags.map { "#" + $0 }.joined(separator: " "), tags: tags, engine: "NaturalLanguage")
        }
        if let generated = await generate(action, text: text) {
            return Result(action: action, text: generated, tags: [], engine: String(localized: "On-device model"))
        }
        let fallback = action == .summarize
            ? SmartText.summary(of: text).map { "- " + $0 }.joined(separator: "\n")
            : SmartText.outline(of: text)
        return Result(action: action, text: fallback, tags: [], engine: "NaturalLanguage")
    }

    private static func generate(_ action: Action, text: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), SystemLanguageModel.default.availability == .available {
            let body = String(FrontMatter(text).body.prefix(12_000))
            let instructions = "You help a writer with their own note. Reply in the same language as the note, in Markdown, with no preamble."
            let prompt = action == .summarize
                ? "Summarize this note in 3 to 5 short bullet points:\n\n\(body)"
                : "Write a concise outline of this note as nested Markdown bullets:\n\n\(body)"
            do {
                let session = LanguageModelSession(instructions: instructions)
                return try await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}

struct SmartResultView: View {
    let result: SmartTools.Result
    let session: DocumentSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(result.action.title, systemImage: "sparkles").font(.title3.bold())
                Spacer()
                Text(result.engine).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                Text(result.text.isEmpty ? String(localized: "Nothing to suggest for this note yet. Try a longer note.") : result.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("Generated on this Mac. Nothing was sent anywhere.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.text, forType: .string)
                }.disabled(result.text.isEmpty)
                if result.action == .suggestTags {
                    Button("Add Tags to Note") {
                        let current = FrontMatter(session.text).tags
                        let merged = current + result.tags.filter { !current.contains($0) }
                        session.edit(FrontMatter.setting("tags", to: "[" + merged.joined(separator: ", ") + "]", in: session.text))
                        dismiss()
                    }.buttonStyle(.borderedProminent).disabled(result.tags.isEmpty)
                } else {
                    Button("Insert into Note") {
                        let heading = result.action == .summarize ? String(localized: "Summary") : String(localized: "Outline")
                        session.edit(session.text + (session.text.hasSuffix("\n") ? "" : "\n") + "\n## \(heading)\n\n" + result.text + "\n")
                        dismiss()
                    }.buttonStyle(.borderedProminent).disabled(result.text.isEmpty)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }
}
