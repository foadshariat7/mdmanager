import Foundation
import Testing
@testable import MarkVaultCore

// MARK: Built-in patterns

@Test func allBuiltInPatternsCompile() {
    for regex in [TagExtractor.pattern, WikiLinks.pattern, WikiLinks.markdownLink,
                  TaskParser.taskLine, TaskParser.duePattern, TaskParser.priorityPattern] {
        #expect(regex.isValid)
    }
}

// MARK: Robustness (bulletproof requirements)

@Test func rejectsInvalidUTF8WithoutTouchingTheFile() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("latin1.md")
    let bytes = Data([0x48, 0xE9, 0x6C, 0x6C, 0x6F, 0xFF, 0xFE])
    try bytes.write(to: url)
    await #expect(throws: VaultError.self) { _ = try await FileService().read(url, root: root) }
    #expect(try Data(contentsOf: url) == bytes)
}

@Test func keepsBOMAndLineEndingsOnSave() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("bom.md")
    try (Data([0xEF, 0xBB, 0xBF]) + Data("a\r\nb\r\n".utf8)).write(to: url)
    let service = FileService()
    let snapshot = try await service.read(url, root: root)
    #expect(snapshot.hadBOM && snapshot.text == "a\r\nb\r\n")
    let toggled = TaskParser.toggle(snapshot.text + "- [ ] c\r\n", line: 3) ?? ""
    _ = try await service.save(toggled, at: url, root: root, expected: snapshot.data, hadBOM: true)
    let written = try Data(contentsOf: url)
    #expect(written.starts(with: [0xEF, 0xBB, 0xBF]))
    #expect(String(data: written.dropFirst(3), encoding: .utf8) == "a\r\nb\r\n- [x] c\r\n")
}

@Test func survivesHostileInputs() {
    let inputs = [
        "",                                                           // empty
        String(repeating: "x", count: 1_000_000),                     // one huge line
        String(repeating: "- a\n", count: 1) + (1...300).map { String(repeating: "  ", count: $0) + "- level \($0)" }.joined(separator: "\n"),
        String(repeating: ">", count: 200) + " deep quote",           // deeply nested quotes
        "| a | b |\n|---|\n| 1 | 2 | 3 | 4 |\n|x\n",                   // malformed table
        "![missing](nope.png) ![remote](https://example.com/x.png) [[unclosed\n```\nunclosed fence",
        "$$\nunclosed math\n\n[^dangling]: note without reference\n> [!UNKNOWNTYPE]",
        "\u{0}\u{1}\u{7F} control \u{202E}override\u{202C} \u{FEFF}bom-in-middle",
        "---\nunclosed: front matter\n# Heading",
    ]
    for input in inputs {
        let rendered = MarkdownRenderer.render(input, direction: .auto)
        #expect(rendered.html.hasPrefix("<!doctype html>"))
        _ = TagExtractor.tags(in: input)
        _ = WikiLinks.links(in: input)
        _ = TaskParser.tasks(in: input, url: URL(fileURLWithPath: "/v/n.md"))
        _ = Presentation.deck(from: input)
        _ = LinkRewriter.retarget(in: input) { _, _ in "X" }
        _ = DocxWriter.document(from: input, direction: .auto)
    }
}

// MARK: RTL and mixed-text corpus

private let corpus: [(name: String, text: String)] = [
    ("Persian", """
    ---
    dir: rtl
    ---
    # یادداشت‌های پروژه

    این یک پاراگراف فارسی با کلمه‌ی English و نشانی https://example.com و عدد ۱۲۳ و 456 است.

    - مورد اول با `code()` درون متن
    - [ ] کار انجام‌نشده 📅 2026-11-20
    - [x] کار انجام‌شده

    | ستون | Column |
    |:--|--:|
    | یک | 2 |

    ```swift
    let x = "متن"
    ```

    > [!NOTE] یادداشت
    > نقل‌قول فارسی

    فرمول $a^2+b^2$ درون متن.[^۱]

    [^۱]: پانویس فارسی
    """),
    ("Arabic", """
    # ملاحظات الاجتماع

    هذه فقرة عربية تحتوي على كلمة Swift ورقم 2026.

    1. البند الأول
    2. البند الثاني

    > اقتباس عربي
    """),
    ("Hebrew", """
    # הערות פגישה

    זוהי פסקה בעברית עם המילה Markdown ומספר 42.

    - פריט ראשון
    - [ ] משימה
    """),
    ("Mixed", """
    English heading line

    پاراگراف فارسی {dir=rtl}

    An English paragraph with فارسی inside and עברית too.

    | English | فارسی | עברית |
    |---|---|---|
    | one | یک | אחת |
    """),
]

@Test func corpusRendersWithCorrectDirectionsAndLTRCode() {
    for document in corpus {
        let html = MarkdownRenderer.render(document.text, direction: FrontMatter(document.text).direction).bodyHTML
        #expect(!html.isEmpty, "\(document.name)")
        // Code, inline code, and math always stay left to right.
        for marker in ["<pre ", "<code "] where html.contains(marker) {
            #expect(!html.contains(marker + "dir=\"rtl\""), "\(document.name)")
        }
        #expect(!html.contains("class=\"math math-inline\" dir=\"rtl\""))
    }
    let persian = MarkdownRenderer.render(corpus[0].text, direction: .rtl).bodyHTML
    #expect(persian.contains("<h1 id=\"heading-0\" dir=\"rtl\""))
    #expect(persian.contains("class=\"callout callout-note\" dir=\"rtl\""))
    #expect(persian.contains("<td dir=\"rtl\" class=\"align-end\">2</td>"))
    let mixed = MarkdownRenderer.render(corpus[3].text, direction: .auto).bodyHTML
    #expect(mixed.contains("<p dir=\"rtl\" data-line=\"3\">پاراگراف فارسی</p>"))
    #expect(mixed.contains("<p dir=\"auto\" data-line=\"5\">An English paragraph"))
}

@Test func corpusTasksTagsAndSearchWork() {
    let url = URL(fileURLWithPath: "/v/fa.md")
    let tasks = TaskParser.tasks(in: corpus[0].text, url: url)
    #expect(tasks.map(\.done) == [false, true])
    #expect(tasks[0].due != nil)
    let docs = corpus.map { SearchDocument(url: URL(fileURLWithPath: "/v/\($0.name).md"), title: $0.name, relativePath: "\($0.name).md", text: $0.text) }
    #expect(SearchEngine.search("یادداشت", in: docs).first?.url.lastPathComponent == "Persian.md")
    #expect(SearchEngine.search("ملاحظات", in: docs).first?.url.lastPathComponent == "Arabic.md")
    #expect(SearchEngine.search("פגישה", in: docs).first?.url.lastPathComponent == "Hebrew.md")
    // ي/ی and ك/ک variants find the same note.
    #expect(SearchEngine.search("يادداشت", in: docs).first?.url.lastPathComponent == "Persian.md")
}

// MARK: Performance targets (generous bounds; timings are printed)

@Test func performanceOfLargeDocumentsAndVaults() async throws {
    let clock = ContinuousClock()
    // A ~5 MB note renders without hanging.
    let paragraph = "A paragraph with **bold**, a [[link]], #tag, and فارسی text. "
    let big = (0..<3_800).map { "## Section \($0)\n\n" + String(repeating: paragraph, count: 20) }.joined(separator: "\n\n")
    #expect(big.utf8.count > 5_000_000)
    let renderTime = clock.measure { _ = MarkdownRenderer.render(big, direction: .auto) }
    print("Render 5 MB:", renderTime)
    #expect(renderTime < .seconds(30))

    // Facts for 10,000 notes, and indexing them.
    let texts = (0..<10_000).map { "# Note \($0)\n\nSee [[Note \($0 + 1)]] #topic\($0 % 50)\n- [ ] task \($0)\n" + paragraph }
    let factsTime = clock.measure {
        for (index, text) in texts.enumerated() {
            _ = TagExtractor.tags(in: text)
            _ = WikiLinks.links(in: text)
            _ = TaskParser.tasks(in: text, url: URL(fileURLWithPath: "/v/\(index).md"))
        }
    }
    print("Parse 10,000 notes:", factsTime)
    #expect(factsTime < .seconds(60))

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let index = try SearchIndexStore(url: directory.appendingPathComponent("perf.sqlite"))
    let rows = texts.enumerated().map { (path: "/v/\($0.offset).md", title: "Note \($0.offset)", modified: Date(), size: $0.element.utf8.count, text: $0.element) }
    let start = clock.now
    try await index.upsert(rows)
    let candidates = try await index.candidates(for: SearchQuery.parse("topic7"))
    let indexTime = clock.now - start
    print("Index + query 10,000 notes:", indexTime)
    #expect(candidates?.count == 200)
    #expect(indexTime < .seconds(60))

    let files = (0..<10_000).map { VaultFile(url: URL(fileURLWithPath: "/v/Note \($0).md"), title: "Note \($0)", relativePath: "Note \($0).md", modified: .now, size: 1) }
    let linkTime = clock.measure {
        let links = LinkIndex(files: files, root: URL(fileURLWithPath: "/v"))
        for i in 0..<10_000 { _ = links.resolve("Note \(i + 1)", from: files[i].url) }
    }
    print("Resolve 10,000 links:", linkTime)
    #expect(linkTime < .seconds(10))
}

@Test func deepNestingIsCappedAndSafe() {
    let list = (1...300).map { String(repeating: "  ", count: $0) + "- level \($0)" }.joined(separator: "\n")
    let quote = String(repeating: ">", count: 200) + " deep quote"
    for input in [list, quote] {
        #expect(MarkdownRenderer.render(input).bodyHTML.contains("level 300") || input == quote)
        #expect(!DocxWriter.document(from: input, direction: .auto).isEmpty)
        #expect(!FormatConverter.convert(input, to: .slack).isEmpty)
    }
    #expect(MarkdownRenderer.render(quote).bodyHTML.contains("deep quote"))
    #expect(NestingGuard.limit("> normal\n- list") == "> normal\n- list")
}
