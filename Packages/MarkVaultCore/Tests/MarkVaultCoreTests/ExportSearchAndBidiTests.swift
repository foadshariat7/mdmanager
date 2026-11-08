// Persian text needs the zero-width non-joiner (U+200C) to be spelled correctly.
// swiftlint:disable invisible_character
import Foundation
import Testing
@testable import MarkVaultCore

// MARK: Word export

@Test func writesAValidWordDocument() throws {
    let source = "# عنوان سند\n\nEnglish with **bold**, *italic*, `code`, and [a link](https://example.com).\n\n"
        + "متن فارسی با **تاکید**.\n\n1. first\n2. second\n    - nested\n\nBreak\n\n3. again\n\n- [x] done task\n\n> quoted\n\n"
        + "```swift\nlet x = 1 < 2\n```\n\n| A | ب |\n|---|---|\n| 1 | ۲ |\n\n![pic](assets/p.png)"
    // 1×1 PNG.
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    let data = DocxWriter.document(from: source, direction: .auto) { $0 == "assets/p.png" ? png : nil }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("test.docx")
    try data.write(to: file)

    // The archive is valid and every XML part parses.
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    unzip.arguments = ["-q", "-o", file.path, "-d", directory.appendingPathComponent("x").path]
    try unzip.run(); unzip.waitUntilExit()
    #expect(unzip.terminationStatus == 0)
    let parts = ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "word/styles.xml", "word/numbering.xml",
                 "word/_rels/document.xml.rels"]
    for part in parts {
        let url = directory.appendingPathComponent("x/" + part)
        #expect(throws: Never.self) { _ = try XMLDocument(contentsOf: url, options: []) }
    }
    #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("x/word/media/image1.png").path))
    let xml = try String(contentsOf: directory.appendingPathComponent("x/word/document.xml"), encoding: .utf8)
    #expect(xml.contains("<w:pStyle w:val=\"Heading1\"/><w:bidi/>"))    // RTL heading
    #expect(xml.contains("let x = 1 &lt; 2"))
    #expect(xml.contains("<w:numId w:val=\"3\"/>"))                     // third list restarts numbering
    #expect(xml.contains("☑ "))

    // macOS can read it back as text, in order.
    let textutil = Process()
    textutil.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
    textutil.arguments = ["-convert", "txt", "-stdout", file.path]
    let pipe = Pipe()
    textutil.standardOutput = pipe
    try textutil.run(); textutil.waitUntilExit()
    let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    #expect(text.contains("عنوان سند"))
    #expect(text.contains("English with bold, italic, code, and a link."))
    #expect(text.contains("متن فارسی با تاکید."))
}

@Test func wordExportHandlesMathFootnotesAndCallouts() throws {
    let data = DocxWriter.document(from: "> [!TIP] Remember\n> this\n\nEnergy $E=mc^2$ here.[^n]\n\n[^n]: The note.", direction: .ltr)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("t.docx")
    try data.write(to: file)
    let textutil = Process()
    textutil.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
    textutil.arguments = ["-convert", "txt", "-stdout", file.path]
    let pipe = Pipe()
    textutil.standardOutput = pipe
    try textutil.run(); textutil.waitUntilExit()
    let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    #expect(text.contains("Remember"))
    #expect(!text.contains("[!TIP]"))
    #expect(text.contains("Energy E=mc^2 here.1"))
    #expect(text.contains("1. The note."))
    #expect(!text.contains("[^n]"))
}

@Test func crc32MatchesKnownValue() {
    #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
}

// MARK: Search filters, fuzzy matching, persistent index

@Test func parsesSearchSyntax() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_794_000_000)
    let query = SearchQuery.parse("budget \"next quarter\" -draft tag:work #team path:projects modified:7d has:task title:plan 10:30",
                                  now: now, calendar: calendar)
    #expect(query.terms == ["budget", "10:30"])
    #expect(query.phrases == ["next quarter"])
    #expect(query.excluded == ["draft"])
    #expect(query.tags == ["work", "team"])
    #expect(query.paths == ["projects"])
    #expect(query.titles == ["plan"])
    #expect(query.has == ["task"])
    #expect(query.modifiedAfter == calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)))
    #expect(SearchQuery.parse("modified:>2026-01-01").modifiedAfter != nil)
}

@Test func filtersSearchResults() {
    let now = Date()
    let old = now.addingTimeInterval(-90 * 86_400)
    let docs = [
        SearchDocument(url: URL(fileURLWithPath: "/v/projects/a.md"), title: "Plan", relativePath: "projects/a.md",
                       text: "Budget plan\n- [ ] call", tags: ["work/q1"], modified: now),
        SearchDocument(url: URL(fileURLWithPath: "/v/b.md"), title: "Budget draft", relativePath: "b.md",
                       text: "budget draft", tags: ["work"], modified: old),
        SearchDocument(url: URL(fileURLWithPath: "/v/c.md"), title: "کتاب", relativePath: "c.md",
                       text: "يك budget", tags: [], modified: now)
    ]
    func names(_ q: String) -> [String] { SearchEngine.search(SearchQuery.parse(q), in: docs).map(\.url.lastPathComponent) }
    #expect(names("budget tag:work") == ["b.md", "a.md"])      // title match ranks first
    #expect(names("budget -draft").sorted() == ["a.md", "c.md"])
    #expect(names("has:task") == ["a.md"])
    #expect(names("budget path:projects") == ["a.md"])
    #expect(names("tag:work modified:30d") == ["a.md"])
    #expect(names("\"budget plan\"") == ["a.md"])
    #expect(names("یک budget") == ["c.md"])
}

@Test func fuzzyMatchesPreferWordStartsAndRuns() {
    let titles = ["Meeting notes 2026", "Machine learning", "Marketing plan", "mn"]
    let ranked = FuzzyMatcher.rank("mtnts", titles) { $0 }
    #expect(ranked.first == "Meeting notes 2026")
    #expect(FuzzyMatcher.score("xyz", in: "Meeting") == nil)
    #expect(FuzzyMatcher.rank("mpl", titles) { $0 }.first == "Marketing plan")
    #expect(FuzzyMatcher.score("کتب", in: "كتاب خوب") != nil)
}

@Test func persistentIndexStoresSearchesAndRemoves() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("index.sqlite")
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    do {
        let index = try SearchIndexStore(url: url)
        try await index.upsert([
            SearchIndexStore.Entry(path: "/v/a.md", title: "Garden plan", modified: date, size: 10, text: "Tomatoes and basil"),
            SearchIndexStore.Entry(path: "/v/b.md", title: "کتاب‌ها", modified: date, size: 20,
                                   text: "يك کتاب خوب درباره‌ی باغ"),
            SearchIndexStore.Entry(path: "/v/c.md", title: "Recipes", modified: date, size: 30, text: "Basil pesto \"quoted\"")
        ])
    }
    let reopened = try SearchIndexStore(url: url)
    let rows = try await reopened.rows()
    #expect(rows.count == 3)
    #expect(rows["/v/a.md"]?.text == "Tomatoes and basil")
    #expect(rows["/v/a.md"]?.modified == date)
    #expect(try await reopened.candidates(for: SearchQuery.parse("basil"))?.sorted() == ["/v/a.md", "/v/c.md"])
    #expect(try await reopened.candidates(for: SearchQuery.parse("tom"))?.sorted() == ["/v/a.md"])     // prefix
    #expect(try await reopened.candidates(for: SearchQuery.parse("garden"))?.first == "/v/a.md")
    #expect(try await reopened.candidates(for: SearchQuery.parse("یک کتاب")) == ["/v/b.md"])          // normalized
    #expect(try await reopened.candidates(for: SearchQuery.parse("\"basil pesto\"")) == ["/v/c.md"])
    #expect(try await reopened.candidates(for: SearchQuery.parse("tag:x")) == nil)                    // filters only
    #expect(try await reopened.candidates(for: SearchQuery.parse("\"\"\" ***")) == nil)
    try await reopened.remove(["/v/a.md"])
    #expect(try await reopened.candidates(for: SearchQuery.parse("basil")) == ["/v/c.md"])
    #expect(try await reopened.rows().count == 2)
}

// MARK: RTL and bidi

@Test func detectsFirstStrongDirection() {
    #expect(Bidi.firstStrong(in: "123 — سلام world") == .rtl)
    #expect(Bidi.firstStrong(in: "(Hello) سلام") == .ltr)
    #expect(Bidi.firstStrong(in: "שלום") == .rtl)
    #expect(Bidi.firstStrong(in: "123 !?") == nil)
}

@Test func perParagraphDirectionMarkers() {
    let source = "English paragraph.\n\nپاراگراف فارسی {dir=rtl}\n\n## Heading {dir=\"ltr\"}\n\n- item {.rtl}\n\nNot a marker {dir=up}"
    let html = MarkdownRenderer.render(source, direction: .auto).bodyHTML
    #expect(html.contains("<p dir=\"rtl\" data-line=\"3\">پاراگراف فارسی</p>"))
    #expect(html.contains("dir=\"ltr\" data-line=\"5\">Heading<a class"))
    #expect(html.contains("<li dir=\"rtl\" data-line=\"7\"><p dir=\"rtl\" data-line=\"7\">item</p></li>"))
    #expect(html.contains("Not a marker {dir=up}"))
}

@Test func setsAndClearsParagraphDirection() {
    let text = "line one\nline two\n\nother"
    let set = Bidi.settingBlockDirection(.rtl, in: text, at: 2)
    let applied = (text as NSString).replacingCharacters(in: set.range, with: set.replacement)
    #expect(applied == "line one\nline two {dir=rtl}\n\nother")
    let cleared = Bidi.settingBlockDirection(nil, in: applied, at: 2)
    #expect((applied as NSString).replacingCharacters(in: cleared.range, with: cleared.replacement) == text)
}

@Test func localizesDigitsOnlyInRightToLeftText() {
    var options = RenderOptions()
    options.digits = .persian
    let html = MarkdownRenderer.render("سال 2026 و `code 42`\n\nEnglish 2026", direction: .auto, options: options).bodyHTML
    #expect(html.contains("سال ۲۰۲۶ و"))
    #expect(html.contains("<code dir=\"ltr\">code 42</code>"))
    #expect(html.contains("English 2026"))
    #expect(Bidi.localizeDigits("10:30", .arabic) == "١٠:٣٠")
}

// MARK: Graph, mentions, side-by-side diff

@Test func forceLayoutPullsLinkedNotesTogether() {
    var layout = ForceLayout(nodeCount: 6, edges: [(0, 1), (1, 2), (3, 4)])
    layout.run(steps: 400)
    func distance(_ a: Int, _ b: Int) -> Double {
        let p = layout.positions[a], q = layout.positions[b]
        return ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)).squareRoot()
    }
    // Linked notes settle near the link distance; two hops away is farther than one.
    #expect(abs(distance(0, 1) - layout.linkDistance) < layout.linkDistance * 0.35)
    #expect(abs(distance(3, 4) - layout.linkDistance) < layout.linkDistance * 0.35)
    #expect(distance(0, 2) > distance(0, 1))
    #expect(layout.isSettled)
    #expect(layout.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    let again = { var l = ForceLayout(nodeCount: 6, edges: [(0, 1), (1, 2), (3, 4)]); l.run(steps: 400); return l.positions }()
    #expect(again == layout.positions)   // deterministic
}

@Test func findsUnlinkedMentions() {
    let text = "I read Garden Plan today.\nSee [[Garden Plan]] and [garden plan](x.md).\n`Garden Plan`\n"
        + "GardenPlanning is different. garden plan!"
    let mentions = MentionFinder.mentions(of: "Garden Plan", in: text)
    #expect(mentions.map(\.line) == [1, 4])
    let linked = MentionFinder.linking(mentions[1], to: "Garden Plan", in: text)
    #expect(linked.hasSuffix("GardenPlanning is different. [[Garden Plan|garden plan]]!"))
    #expect(MentionFinder.mentions(of: "باغ", in: "این باغ زیباست و باغبان").count == 1)
}

@Test func pairsDiffLinesSideBySide() {
    let rows = LineDiff.sideBySide("a\nb\nc", "a\nB\nc\nd")
    #expect(rows.count == 4)
    #expect(rows[1].left?.text == "b" && rows[1].right?.text == "B")
    #expect(rows[3].left == nil && rows[3].right?.text == "d")
}

@Test func filtersByCodeLanguage() {
    let docs = [
        SearchDocument(url: URL(fileURLWithPath: "/v/a.md"), title: "A", relativePath: "a.md", text: "```swift\nlet a = 1\n```"),
        SearchDocument(url: URL(fileURLWithPath: "/v/b.md"), title: "B", relativePath: "b.md", text: "```swiftui\nx\n```\nswift"),
        SearchDocument(url: URL(fileURLWithPath: "/v/c.md"), title: "C", relativePath: "c.md", text: "~~~ Python\nprint(1)\n~~~")
    ]
    #expect(SearchEngine.search(SearchQuery.parse("lang:swift"), in: docs).map(\.url.lastPathComponent) == ["a.md"])
    #expect(SearchEngine.search(SearchQuery.parse("code:python"), in: docs).map(\.url.lastPathComponent) == ["c.md"])
}

@Test func splitsSpeakerNotesFromSlides() {
    let source = "---\ntheme: dark\n---\n# One\nPoint\n\nNote: Say hello\nand smile\n\n---\n\n## Two\n```\nNote: not a note\n```\n???\n"
        + "Secret"
    let deck = Presentation.deck(from: source)
    #expect(deck.count == 2)
    #expect(deck[0] == Presentation.Slide(content: "# One\nPoint", notes: "Say hello\nand smile"))
    #expect(deck[1].content == "## Two\n```\nNote: not a note\n```")
    #expect(deck[1].notes == "Secret")
    #expect(Presentation.theme(in: source) == .midnight)
}

@Test func countsWordsGoalsAndStreaks() {
    #expect(WritingStats.words(in: "---\ngoal: 500\n---\n# Title here\n\n- one, two\n| a | b |\nسلام دنیا") == 8)
    #expect(WritingStats.goal(in: "---\ngoal: 1,000 words\n---\n") == 1000)
    #expect(WritingStats.goal(in: "no goal") == nil)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let today = Date(timeIntervalSince1970: 1_794_000_000) // 2026-11-06
    let log = ["2026-11-06": 300, "2026-11-05": 260, "2026-11-04": 250, "2026-11-03": 10, "2026-11-02": 900]
    #expect(WritingStats.streak(log: log, today: today, threshold: 250, calendar: calendar) == 3)
    // Today not reached yet: the streak through yesterday still counts.
    let partial = ["2026-11-06": 20, "2026-11-05": 260, "2026-11-04": 250]
    #expect(WritingStats.streak(log: partial, today: today, threshold: 250, calendar: calendar) == 2)
    #expect(WritingStats.streak(log: [:], today: today, threshold: 250, calendar: calendar) == 0)
}

@Test func editsFrontMatterFieldsSafely() {
    let source = "---\r\ntitle: Old\r\ntags:\r\n  - a\r\n  - b\r\nkeep: me\r\n---\r\nBody\r\n"
    let retitled = FrontMatter.setting("title", to: "New: version", in: source)
    #expect(retitled == "---\r\ntitle: \"New: version\"\r\ntags:\r\n  - a\r\n  - b\r\nkeep: me\r\n---\r\nBody\r\n")
    let tagged = FrontMatter.setting("tags", to: "[x, y]", in: source)
    #expect(tagged == "---\r\ntitle: Old\r\ntags: [x, y]\r\nkeep: me\r\n---\r\nBody\r\n")
    #expect(FrontMatter(tagged).tags == ["x", "y"])
    let removed = FrontMatter.removing("tags", in: source)
    #expect(removed == "---\r\ntitle: Old\r\nkeep: me\r\n---\r\nBody\r\n")
    #expect(FrontMatter.setting("status", to: "done", in: "Text") == "---\nstatus: done\n---\nText")
    #expect(FrontMatter.setting("flag", to: "yes", in: "---\n---\n").contains("flag: \"yes\""))
    #expect(FrontMatter.removing("missing", in: source) == source)
}

@Test func linkDoctorFindsAndFixesProblems() {
    let root = URL(fileURLWithPath: "/vault")
    let files = [vaultFile(root, "Home.md"), vaultFile(root, "notes/Garden Plan.md")]
    let home = root.appendingPathComponent("Home.md")
    let text = "See [[Garden Plann]] and [[Nothing Like It At All]].\n![a](assets/ok.png) ![b](missing.png) ![c](old/photo.jpg)\n```\n"
        + "![x](in-code.png)\n```\n[doc](files/report.pdf)"
    let report = LinkDoctor.scan(files: files, texts: [home: text],
                                 assets: ["assets/ok.png", "pics/photo.jpg", "files/report.pdf", "assets/unused.png"], root: root)
    #expect(report.brokenLinks.map(\.target) == ["Garden Plann", "Nothing Like It At All"])
    #expect(report.brokenLinks[0].suggestion == "Garden Plan")
    #expect(report.brokenLinks[1].suggestion == nil)
    #expect(report.missingImages.map(\.path) == ["missing.png", "old/photo.jpg"])
    #expect(report.missingImages[1].replacement == "pics/photo.jpg")
    #expect(report.unusedAssets == ["assets/unused.png", "pics/photo.jpg"])
    let relinked = LinkDoctor.relinking(report.brokenLinks[0], to: "Garden Plan", in: text)
    #expect(relinked.hasPrefix("See [[Garden Plan]] and"))
    let fixed = LinkDoctor.fixingImage(report.missingImages[1], replacement: "pics/photo.jpg", in: text)
    #expect(fixed.contains("![c](pics/photo.jpg)"))
    let removed = LinkDoctor.fixingImage(report.missingImages[0], replacement: nil, in: text)
    #expect(!removed.contains("missing.png") && removed.contains("![a](assets/ok.png)"))
}

@Test func smartTextSummarizesSuggestsAndOutlines() {
    let source = """
    # Garden plan

    The garden needs tomatoes, basil, and more tomatoes this spring. Weather was mild last week.
    Tomatoes grow best with full sun and steady water. Basil pairs well with tomatoes in the garden.
    My cat sleeps on the porch all afternoon. The garden fence also needs paint before summer.

    ```
    tomatoes tomatoes tomatoes
    ```
    """
    let summary = SmartText.summary(of: source, sentences: 2)
    #expect(summary.count == 2)
    #expect(summary.allSatisfy { $0.lowercased().contains("tomato") || $0.lowercased().contains("garden") })
    let tags = SmartText.suggestedTags(for: source, existing: ["gardening", "garden", "cooking"])
    #expect(tags.first == "garden")
    #expect(tags.contains { $0.hasPrefix("tomato") })
    #expect(!tags.contains("cooking"))
    #expect(SmartText.outline(of: "# A\n## B\ntext\n### C").contains("    - B"))
}

@Test func parsesGitPorcelainStatus() {
    let output = " M notes/a.md\0?? new note.md\0R  b2.md\0b.md\0A  added.md\0UU clash.md\0 D gone.md\0MM both.md\0"
    let states = GitStatus.parse(output)
    #expect(states["notes/a.md"] == .modified)
    #expect(states["new note.md"] == .untracked)
    #expect(states["b2.md"] == .renamed)
    #expect(states["b.md"] == nil)
    #expect(states["added.md"] == .added)
    #expect(states["clash.md"] == .conflicted)
    #expect(states["gone.md"] == .deleted)
    #expect(states["both.md"] == .modified)
}
// swiftlint:enable invisible_character
