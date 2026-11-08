import Foundation
import NaturalLanguage

/// On-device text helpers built on the NaturalLanguage framework (no network, no model download):
/// extractive summaries, tag suggestions, and outlines. The app may use Apple's on-device language
/// model instead when it is available; these are the always-available fallback.
public enum SmartText {
    /// Common words skipped when scoring (English, Persian, Arabic, Hebrew).
    private static let stopwords: Set<String> = [
        "the", "and", "for", "that", "with", "this", "from", "are", "was", "were", "have", "has", "had", "but", "not",
        "you", "your", "they", "them", "their", "will", "would", "can", "could", "about", "into", "than", "then", "there",
        "what", "when", "which", "who", "how", "all", "also", "just", "more", "some", "such", "only", "very", "its", "our",
        "است", "این", "که", "را", "با", "در", "به", "از", "برای", "یک", "هم", "آن", "می", "شود", "کرد", "بود", "ها", "های",
        "في", "من", "على", "إلى", "عن", "هذا", "هذه", "التي", "الذي", "كان", "مع",
        "של", "את", "על", "זה", "עם", "הוא", "היא", "לא", "גם"
    ]

    private static func plainBody(_ source: String) -> String {
        // Drop front matter, code blocks, and Markdown syntax characters.
        var fences = FenceTracker()
        return ProseScanner.lines(of: FrontMatter(source).body).compactMap { line -> String? in
            if fences.consume(line) { return nil }
            return line.replacingOccurrences(of: "[#>*_`|\\[\\]()!-]+", with: " ", options: .regularExpression)
        }.joined(separator: "\n")
    }

    private static func words(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { SearchNormalizer.normalize(String(text[$0])) }
            .filter { $0.count >= 3 && !stopwords.contains($0) && $0.contains(where: \.isLetter) }
    }

    /// The most representative sentences, in their original order.
    public static func summary(of source: String, sentences count: Int = 3) -> [String] {
        let text = plainBody(source)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        let sentences = tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map {
                text[$0].trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            }
            .filter { $0.split(separator: " ").count >= 4 }
        guard sentences.count > count else { return sentences }
        var frequency: [String: Double] = [:]
        for word in words(text) { frequency[word, default: 0] += 1 }
        let scored = sentences.enumerated().map { index, sentence -> (Int, Double) in
            let terms = words(sentence)
            guard !terms.isEmpty else { return (index, 0) }
            // Average term weight, with a small boost for early sentences.
            let score = terms.reduce(0) { $0 + (frequency[$1] ?? 0) } / Double(terms.count) + (index == 0 ? 0.5 : 0)
            return (index, score)
        }
        let chosen = scored.sorted { $0.1 > $1.1 }.prefix(count).map(\.0).sorted()
        return chosen.map { sentences[$0] }
    }

    /// Tags to suggest: existing vault tags the note mentions first, then frequent nouns.
    public static func suggestedTags(for source: String, existing vaultTags: [String], limit: Int = 6) -> [String] {
        let text = plainBody(source)
        let current = Set(TagExtractor.tags(in: source).map(SearchNormalizer.normalize))
        let normalized = SearchNormalizer.normalize(text)
        var suggestions = vaultTags.filter { tag in
            let key = SearchNormalizer.normalize(tag)
            return !current.contains(key) && normalized.contains(SearchNormalizer.normalize(tag.replacingOccurrences(of: "-", with: " ")))
        }
        // Nouns (where the language model knows them), else frequent words.
        var counts: [String: Int] = [:]
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .omitOther, .joinNames]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: options) { tag, range in
            let word = String(text[range])
            let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? word
            let key = SearchNormalizer.normalize(lemma)
            let isNoun = tag == .noun || tag == .personalName || tag == .placeName || tag == .organizationName
            if key.count >= 3, !stopwords.contains(key), isNoun || tag == nil { counts[key, default: 0] += isNoun ? 2 : 1 }
            return true
        }
        let frequent = counts.filter { $0.value >= 2 && !current.contains($0.key) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { $0.key.replacingOccurrences(of: " ", with: "-") }
        for word in frequent where !suggestions.contains(where: { SearchNormalizer.normalize($0) == word }) {
            suggestions.append(word)
        }
        return Array(suggestions.prefix(limit))
    }

    /// An outline as Markdown bullets: the note's headings if it has them, otherwise one key sentence per paragraph.
    public static func outline(of source: String) -> String {
        let body = FrontMatter(source).body
        var fences = FenceTracker()
        var headings: [String] = []
        for line in ProseScanner.lines(of: body) {
            if fences.consume(line) { continue }
            if let match = line.range(of: "^#{1,6} ", options: .regularExpression) {
                let level = line[match].count - 1   // "## " → 2
                headings.append(String(repeating: "    ", count: max(0, level - 1)) + "- " + line[match.upperBound...])
            }
        }
        if headings.count >= 2 { return headings.joined(separator: "\n") }
        let paragraphs = plainBody(source).components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.split(separator: " ").count >= 6 }
        return paragraphs.compactMap { summary(of: $0, sentences: 1).first.map { "- " + $0 } }.joined(separator: "\n")
    }
}
