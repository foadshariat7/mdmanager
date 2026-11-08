import Foundation
import Testing
@testable import MarkVaultCore

@Test func normalizesPersianWithoutChangingSource() {
    #expect(SearchNormalizer.normalize("كِتاب يک") == SearchNormalizer.normalize("کتاب یک"))
}

@Test func frontMatterDoesNotConsumeUnclosedDelimiter() {
    let text = "---\ntitle: Draft\nBody"
    #expect(FrontMatter(text).body == text)
}

@Test func extractsDirectionAndPreservesBody() {
    let matter = FrontMatter("---\ntitle: Hello\ndir: rtl\ntags: [writing, research]\n---\n# سلام\n")
    #expect(matter.direction == .rtl)
    #expect(matter.body == "# سلام\n")
    #expect(matter.tags == ["writing", "research"])
}

@Test func rendererEscapesScriptsAndKeepsCodeLTR() {
    let result = MarkdownRenderer.render("# سلام\n\n<script>alert(1)</script>\n\n```swift\nlet x = 1\n```", direction: .rtl)
    #expect(!result.html.contains("<script>alert"))
    #expect(result.html.contains("dir=\"ltr\""))
    #expect(result.headings.count == 1)
}

@Test func rendererSupportsGFMTableAndTasks() {
    let result = MarkdownRenderer.render("| A | B |\n| --- | --- |\n| یک | 2 |\n\n- [ ] Write\n- [x] Read", direction: .auto)
    #expect(result.html.contains("<table>"))
    #expect(result.html.contains("href=\"vault-task:5-\(TaskParser.lineHash("- [ ] Write"))\" role=\"checkbox\" aria-checked=\"false\""))
    #expect(result.html.contains("href=\"vault-task:6-\(TaskParser.lineHash("- [x] Read"))\" role=\"checkbox\" aria-checked=\"true\""))
}

@Test func rejectsWritesAfterExternalEdit() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("note.md")
    try Data("original".utf8).write(to: url)
    let service = FileService()
    let original = try await service.read(url, root: root)
    try Data("external".utf8).write(to: url)
    await #expect(throws: VaultError.self) {
        _ = try await service.save("mine", at: url, root: root, expected: original.data)
    }
    #expect(try String(contentsOf: url, encoding: .utf8) == "external")
}

@Test func managesFoldersAndNotesInsideThem() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let service = FileService()
    let folder = try await service.createFolder("پروژه‌ها", in: root, root: root)
    let note = try await service.create("یادداشت", text: "# سلام", in: folder, root: root)
    #expect(try await service.folders(root) == ["پروژه‌ها"])
    #expect(try await service.list(root).map(\.relativePath) == ["پروژه‌ها/یادداشت.md"])
    let renamed = try await service.renameFolder(folder, to: "Archive", root: root)
    #expect(FileManager.default.fileExists(atPath: renamed.appendingPathComponent(note.lastPathComponent).path))
    await #expect(throws: VaultError.self) { _ = try await service.createFolder("../escape", in: root, root: root) }
    await #expect(throws: VaultError.self) { _ = try await service.create("  ", text: "", in: root) }
}

@Test func renameKeepsMarkdownExtension() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("old.markdown")
    try Data("x".utf8).write(to: url)
    let renamed = try await FileService().rename(url, to: " New name ", root: root)
    #expect(renamed.lastPathComponent == "New name.markdown")
}

@Test func rejectsSymlinkOutsideVault() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let link = root.appendingPathComponent("escape.md")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
    await #expect(throws: VaultError.self) { _ = try await FileService().read(link, root: root) }
}

@Test func rendererMarksSourceLinesAfterFrontMatter() {
    let source = "---\ndir: rtl\n---\n# عنوان\n\nParagraph\n\n- one\n- دو"
    let html = MarkdownRenderer.render(source, direction: .auto).bodyHTML
    #expect(FrontMatter(source).bodyLineOffset == 3)
    #expect(html.contains("<h1 id=\"heading-0\" dir=\"auto\" data-line=\"4\">"))
    #expect(html.contains("data-line=\"6\""))
    #expect(html.contains("<li dir=\"auto\" data-line=\"9\">"))
}

@Test func extractsTagsOutsideCode() {
    let source = "---\ntags: [work]\n---\nPlan #idea and #پروژه‌ها/مهم, not #123.\n\n```css\ncolor: #fff;\n```\nInline `#code` and [link](#anchor). Heading\n# Title"
    #expect(TagExtractor.tags(in: source) == ["idea", "work", "پروژه‌ها/مهم"].sorted { $0.localizedStandardCompare($1) == .orderedAscending })
}

@Test func findsWikiAndMarkdownLinks() {
    let source = "See [[Reading list|my list]] and [[Ideas#Next]].\n`[[not a link]]`\n[Plan](projects/Plan%20B.md)"
    let links = WikiLinks.links(in: source)
    #expect(links.map(\.target) == ["Reading list", "Ideas", "projects/Plan B.md"])
    #expect(links[0].alias == "my list")
    #expect(links[2].line == 3)
}

@Test func rendersWikiLinksAndMarksMissingNotes() {
    let html = MarkdownRenderer.render("[[Ideas]] and [[Gone|old]]\n\n`[[code]]`", noteKeys: [WikiLinks.key("ideas")]).bodyHTML
    #expect(html.contains("<a class=\"note-link\" href=\"vault-note:Ideas\""))
    #expect(html.contains("class=\"note-link missing\""))
    #expect(html.contains(">old</bdi>"))
    #expect(html.contains("<code dir=\"ltr\">[[code]]</code>"))
}

@Test func searchRanksTitlesAndReturnsSnippets() {
    let docs = [
        SearchDocument(url: URL(fileURLWithPath: "/v/a.md"), title: "Notes", relativePath: "a.md", text: "intro\nThe garden plan is here.\ngarden again"),
        SearchDocument(url: URL(fileURLWithPath: "/v/b.md"), title: "Garden", relativePath: "b.md", text: "nothing"),
        SearchDocument(url: URL(fileURLWithPath: "/v/c.md"), title: "کتاب", relativePath: "c.md", text: "يك كتاب خوب"),
    ]
    let hits = SearchEngine.search("garden", in: docs)
    #expect(hits.map(\.url.lastPathComponent) == ["b.md", "a.md"])
    #expect(hits[1].snippet == "The garden plan is here.")
    #expect(hits[1].line == 2)
    #expect(hits[1].count == 2)
    #expect(SearchEngine.search("یک کتاب", in: docs).first?.url.lastPathComponent == "c.md")
}

@Test func rendersTagsAsFilterLinks() {
    let html = MarkdownRenderer.render("Plan #سفر and #idea, `#code`").bodyHTML
    #expect(html.contains("href=\"vault-tag:idea\"><bdi>#idea</bdi></a>,"))
    #expect(html.contains("<bdi>#سفر</bdi>"))
    #expect(html.contains("<code dir=\"ltr\">#code</code>"))
}

@Test func historyThrottlesDeduplicatesAndFollowsRenames() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let history = HistoryService(directory: base, limit: 3)
    let note = URL(fileURLWithPath: "/vault/note.md")
    let start = Date(timeIntervalSince1970: 1_000_000)
    #expect(try await history.snapshot("one", for: note, now: start))
    #expect(try await !history.snapshot("one", for: note, now: start.addingTimeInterval(1000)))       // duplicate
    #expect(try await !history.snapshot("two", for: note, minimumInterval: 300, now: start.addingTimeInterval(10))) // too soon
    #expect(try await history.snapshot("two", for: note, reason: "Before restore", now: start.addingTimeInterval(20)))
    for i in 3...5 { try await history.snapshot("v\(i)", for: note, now: start.addingTimeInterval(Double(100 * i))) }
    let versions = try await history.versions(for: note)
    #expect(versions.count == 3)
    #expect(try await history.read(versions[0]) == "v5")
    let renamed = URL(fileURLWithPath: "/vault/renamed.md")
    try await history.move(from: note, to: renamed)
    #expect(try await history.versions(for: renamed).count == 3)
    #expect(try await history.versions(for: note).isEmpty)
}

@Test func lineDiffMarksChanges() {
    let diff = LineDiff.compare("a\nb\nc", "a\nB\nc\nd")
    #expect(diff.map(\.kind) == [.same, .removed, .added, .same, .added])
}

@Test func retargetsLinksButNotCodeOrFrontMatter() {
    let source = "---\nsee: [[Old]]\n---\nRead [[Old]], [[old|the plan]] and [[Old#Steps]].\n`[[Old]]`\n```\n[[Old]]\n```\n[file](Old.md) [b](<Old.md#x>)\n"
    let result = LinkRewriter.retarget(in: source) { target, kind in
        switch kind {
        case .wiki: WikiLinks.key(target) == WikiLinks.key("Old") ? "New name" : nil
        case .markdown: target == "Old.md" ? "sub/New name.md" : nil
        }
    }
    #expect(result == "---\nsee: [[Old]]\n---\nRead [[New name]], [[New name|the plan]] and [[New name#Steps]].\n`[[Old]]`\n```\n[[Old]]\n```\n[file](sub/New%20name.md) [b](<sub/New name.md#x>)\n")
}

@Test func computesRelativeLinkPaths() {
    #expect(LinkRewriter.relativePath(from: URL(fileURLWithPath: "/v/a"), to: URL(fileURLWithPath: "/v/b/c.md")) == "../b/c.md")
    #expect(LinkRewriter.relativePath(from: URL(fileURLWithPath: "/v"), to: URL(fileURLWithPath: "/v/c.md")) == "c.md")
}

private func vaultFile(_ root: URL, _ relative: String) -> VaultFile {
    let url = root.appendingPathComponent(relative)
    return VaultFile(url: url, title: url.deletingPathExtension().lastPathComponent, relativePath: relative, modified: .now, size: 0)
}

@Test func renameUpdatesTitleAndPathLinks() {
    let root = URL(fileURLWithPath: "/vault")
    let files = [vaultFile(root, "Index.md"), vaultFile(root, "projects/Plan.md"), vaultFile(root, "Other.md")]
    let moves = [root.appendingPathComponent("projects/Plan.md"): root.appendingPathComponent("projects/برنامه.md")]
    let text = "[[Plan]] [[plan#Goals|goals]] [[projects/Plan]] [doc](projects/Plan.md) [[Other]] [[Missing]]"
    let result = LinkRewriter.updatedText(text, oldSource: root.appendingPathComponent("Index.md"), moves: moves, files: files, root: root)
    #expect(result == "[[برنامه]] [[برنامه#Goals|goals]] [[projects/برنامه]] [doc](projects/%D8%A8%D8%B1%D9%86%D8%A7%D9%85%D9%87.md) [[Other]] [[Missing]]")
}

@Test func moveFixesRelativeLinksInsideMovedNoteAndKeepsTitleLinks() {
    let root = URL(fileURLWithPath: "/vault")
    let files = [vaultFile(root, "a/Note.md"), vaultFile(root, "a/Sibling.md"), vaultFile(root, "b/Target.md")]
    let note = root.appendingPathComponent("a/Note.md")
    let moves = [note: root.appendingPathComponent("b/Note.md")]
    let text = "[s](Sibling.md) [t](../b/Target.md) [[Sibling]]"
    let result = LinkRewriter.updatedText(text, oldSource: note, moves: moves, files: files, root: root)
    #expect(result == "[s](../a/Sibling.md) [t](Target.md) [[Sibling]]")
    // A note linking to the moved one by title needs no change.
    let other = LinkRewriter.updatedText("[[Note]]", oldSource: root.appendingPathComponent("a/Sibling.md"), moves: moves, files: files, root: root)
    #expect(other == "[[Note]]")
}

@Test func duplicateTitleFallsBackToPath() {
    let root = URL(fileURLWithPath: "/vault")
    let files = [vaultFile(root, "Home.md"), vaultFile(root, "x/Old.md"), vaultFile(root, "y/New.md")]
    let moves = [root.appendingPathComponent("x/Old.md"): root.appendingPathComponent("x/New.md")]
    let result = LinkRewriter.updatedText("[[Old]]", oldSource: root.appendingPathComponent("Home.md"), moves: moves, files: files, root: root)
    #expect(result == "[[x/New]]")
}

@Test func parsesTasksWithDatesAndPriority() {
    let url = URL(fileURLWithPath: "/v/n.md")
    let source = "---\ntitle: x\n---\n- [ ] Call Sara 📅 2026-11-10 !!\n  - [x] خرید نان due:2026-11-08\n```\n- [ ] not a task\n```\n* [ ] email @2026-12-01 to team@example.com\n- [] nope"
    let tasks = TaskParser.tasks(in: source, url: url, calendar: Calendar(identifier: .gregorian))
    #expect(tasks.map(\.line) == [4, 5, 9])
    #expect(tasks[0].text == "Call Sara")
    #expect(tasks[0].highPriority)
    #expect(tasks[1].done && tasks[1].indent == 2 && tasks[1].text == "خرید نان")
    #expect(tasks[2].text == "email to team@example.com")
    let components = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: tasks[2].due!)
    #expect(components.month == 12 && components.day == 1)
}

@Test func togglesOnlyTaskLines() {
    let source = "a\n- [ ] one\n- [x] two\n"
    #expect(TaskParser.toggle(source, line: 2) == "a\n- [x] one\n- [x] two\n")
    #expect(TaskParser.toggle(source, line: 3) == "a\n- [ ] one\n- [ ] two\n")
    #expect(TaskParser.toggle(source, line: 1) == nil)
}

@Test func splitsSlidesOnSeparatorsAndHeadings() {
    let withSeparators = "---\ndir: rtl\n---\n# سلام\nIntro\nSetext\n---\n\n---\n\n## Two\n```\n\n---\n```\n"
    #expect(Presentation.slides(from: withSeparators) == ["# سلام\nIntro\nSetext\n---", "## Two\n```\n\n---\n```"])
    #expect(Presentation.slides(from: "Lead\n# One\na\n## Two\nb") == ["Lead", "# One\na", "## Two\nb"])
    #expect(Presentation.slides(from: "Just text") == ["Just text"])
}

@Test func inboxGroupsEntriesByDay() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let day1 = Date(timeIntervalSince1970: 1_794_000_000)  // 2026-11-06 21:20 UTC
    let first = Inbox.appending("Buy milk", asTask: true, to: nil, date: day1, calendar: calendar)
    #expect(first == "# Inbox\n\n## 2026-11-06\n\n- [ ] Buy milk\n")
    let second = Inbox.appending("ایده\nsecond line", asTask: false, to: first, date: day1, calendar: calendar)
    #expect(second == first + "- 21:20 ایده\n  second line\n")
    let third = Inbox.appending("Tomorrow", asTask: true, to: second, date: day1.addingTimeInterval(86_400), calendar: calendar)
    #expect(third == second + "\n## 2026-11-07\n\n- [ ] Tomorrow\n")
}

@Test func expandsTemplatePlaceholders() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let date = Date(timeIntervalSince1970: 1_794_000_000)  // Friday 2026-11-06 21:20 UTC
    let text = TemplateEngine.expand("# {{title}}\n{{date}} {{ time }} {{weekday}}\n{{clipboard}}", title: "جلسه",
                                     date: date, clipboard: "pasted", calendar: calendar, locale: Locale(identifier: "en_US"))
    #expect(text == "# جلسه\n2026-11-06 21:20 Friday\npasted")
}

@Test func dailyNamesUseGregorianEvenInPersianCalendar() {
    var persian = Calendar(identifier: .persian)
    persian.timeZone = TimeZone(identifier: "UTC")!
    #expect(DailyNote.name(for: Date(timeIntervalSince1970: 1_794_000_000), calendar: persian) == "2026-11-06")
}

@Test func completesNoteTitlesPrefixFirst() {
    let titles = ["Reading list", "Garden plan", "Plan B", "پلن سفر", "Plan B"]
    #expect(NoteCompletion.matches("pla", titles: titles) == ["Plan B", "Garden plan"])
    #expect(NoteCompletion.matches("پلن", titles: titles) == ["پلن سفر"])
    #expect(NoteCompletion.matches("", titles: titles).count == 4)
}

// MARK: Regression tests for the data-safety review

@Test func retargetDoesNotCrashOnFrontMatterOnlyNotes() {
    for source in ["---\ntags: [a]\n---\n", "---\ntags: [a]\n---", "---\r\ntags: [a]\r\n---\r\nSee [[Old]]\r\n", ""] {
        let result = LinkRewriter.retarget(in: source) { target, _ in target == "Old" ? "New" : nil }
        #expect(result == source.replacingOccurrences(of: "[[Old]]", with: "[[New]]"))
    }
}

@Test func crlfNotesKeepTheirLineEndings() {
    let url = URL(fileURLWithPath: "/v/n.md")
    let source = "---\r\ndir: rtl\r\n---\r\n- [ ] one\r\n- [x] two\r\n"
    let tasks = TaskParser.tasks(in: source, url: url)
    #expect(tasks.map(\.line) == [4, 5])
    #expect(TaskParser.toggle(source, line: 4) == "---\r\ndir: rtl\r\n---\r\n- [x] one\r\n- [x] two\r\n")
    #expect(LinkRewriter.retarget(in: "a\r\n[[Old]]\r\nb") { _, _ in "New" } == "a\r\n[[New]]\r\nb")
    #expect(FrontMatter.settingDirection(.ltr, in: source) == "---\r\ndir: ltr\r\n---\r\n- [ ] one\r\n- [x] two\r\n")
    #expect(FrontMatter.settingDirection(.rtl, in: "Hi\r\n") == "---\r\ndir: rtl\r\n---\r\nHi\r\n")
}

@Test func mixedLineEndingsDoNotDuplicateFrontMatter() {
    let source = "---\ntitle: a\n---\nBody\r\nMore\r\n"
    #expect(FrontMatter.settingDirection(.rtl, in: source) == "---\ntitle: a\ndir: rtl\n---\nBody\r\nMore\r\n")
    #expect(TaskParser.toggle("x\n- [ ] a\r\n", line: 2) == "x\n- [x] a\r\n")
}

@Test func crlfInboxGetsOneHeadingPerDay() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let date = Date(timeIntervalSince1970: 1_794_000_000)
    let existing = "# Inbox\r\n\r\n## 2026-11-06\r\n\r\n- 10:00 x\r\n"
    let result = Inbox.appending("y", asTask: false, to: existing, date: date, calendar: calendar)
    #expect(result == existing + "- 21:20 y\r\n")
}

@Test func longFencesAreNotClosedByShorterOnes() {
    let source = "````md\n```\n- [ ] inside example\n```\n````\n- [ ] real"
    #expect(TaskParser.tasks(in: source, url: URL(fileURLWithPath: "/v/n.md")).map(\.text) == ["real"])
    #expect(TagExtractor.tags(in: "````\n```\n#notatag\n````\n#tag") == ["tag"])
}

@Test func toggleRefusesWhenTheLineChanged() {
    let source = "- [ ] buy milk\n- [ ] call Sam\n"
    let hash = TaskParser.lineHash("- [ ] buy milk")
    #expect(TaskParser.toggle(source, line: 1, expectedHash: hash) == "- [x] buy milk\n- [ ] call Sam\n")
    #expect(TaskParser.toggle("- [ ] new line\n" + source, line: 1, expectedHash: hash) == nil)
}

@Test func linesHandleEveryTerminator() {
    #expect(ProseScanner.lines(of: "") == [])
    #expect(ProseScanner.lines(of: "a\r\nb\rc\nd").map(String.init) == ["a", "b", "c", "d"])
    #expect(ProseScanner.join(ProseScanner.splitLines("a\r\nb\rc\n")) == "a\r\nb\rc\n")
}

// MARK: Viewing extensions

@Test func rendersInlineAndDisplayMathWithoutMarkdownInterference() {
    let html = MarkdownRenderer.render("Euler: $e^{i\\pi}+1=0$ and $a_1 * b_2 * c$.\n\n$$\n\\int_0^1 x^2 dx\n$$\n\nAfter").bodyHTML
    #expect(html.contains("<span class=\"math math-inline\" dir=\"ltr\">e^{i\\pi}+1=0</span>"))
    #expect(html.contains("<span class=\"math math-inline\" dir=\"ltr\">a_1 * b_2 * c</span>"))
    #expect(html.contains("<div class=\"math math-display\" dir=\"ltr\">\\int_0^1 x^2 dx</div>"))
    #expect(!html.contains("<em>"))
    #expect(html.contains("data-line=\"7\">After"))
}

@Test func currencyAndCodeAreNotMath() {
    let html = MarkdownRenderer.render("It costs $5 and $10 today. `$x$` stays code.\n\n```\n$y$\n```").bodyHTML
    #expect(!html.contains("math"))
    #expect(html.contains("<code dir=\"ltr\">$x$</code>"))
}

@Test func rendersFootnotesInReferenceOrder() {
    let source = "Second[^b] then first[^a]. Unknown[^zzz].\n\n[^a]: Alpha note.\n[^b]: Beta **bold**\n    continued."
    let html = MarkdownRenderer.render(source).bodyHTML
    #expect(html.contains("Second<sup class=\"footnote-ref\" id=\"fnref-1\"><a href=\"#fn-1\">1</a></sup>"))
    #expect(html.contains("first<sup class=\"footnote-ref\" id=\"fnref-2\"><a href=\"#fn-2\">2</a></sup>"))
    #expect(html.contains("Unknown[^zzz]"))
    #expect(html.contains("<li id=\"fn-1\"><p dir=\"auto\" data-line=\"1\">Beta <strong>bold</strong>\ncontinued.</p>"))
    #expect(html.contains("<li id=\"fn-2\"><p dir=\"auto\" data-line=\"1\">Alpha note.</p>"))
    #expect(!html.contains("Alpha note.</p>\n<p")) // definitions are not rendered inline
}

@Test func rendersCalloutsInEveryDirection() {
    let html = MarkdownRenderer.render("> [!WARNING] Careful now\n> The *stove* is hot.\n\n> [!tip]\n> نکته", direction: .auto).bodyHTML
    #expect(html.contains("<div class=\"callout callout-warning\" dir=\"auto\" data-line=\"1\"><div class=\"callout-title\"><span class=\"callout-icon\" aria-hidden=\"true\">⚠️</span> Careful now</div>"))
    #expect(html.contains("The <em>stove</em> is hot."))
    #expect(html.contains("callout callout-tip"))
    #expect(html.contains("> Tip</div>") || html.contains("</span> Tip</div>"))
    #expect(html.contains("نکته"))
}

@Test func replacesEmojiShortcodesOutsideCode() {
    let html = MarkdownRenderer.render("Ship it :rocket: :+1: at 10:30:45 `:rocket:` :not_an_emoji:").bodyHTML
    #expect(html.contains("Ship it 🚀 👍 at 10:30:45"))
    #expect(html.contains("<code dir=\"ltr\">:rocket:</code>"))
    #expect(html.contains(":not_an_emoji:"))
    #expect(EmojiShortcodes.replace(in: ":grinning_face:") == "😀")
}

@Test func rendersDiagramsCodeLanguagesAndTableAlignment() {
    let source = "```mermaid\ngraph TD; A-->B\n```\n\n```Swift\nlet a = 1\n```\n\n| L | C | R |\n|:--|:-:|--:|\n| 1 | 2 | 3 |"
    let result = MarkdownRenderer.render(source)
    #expect(result.bodyHTML.contains("<div class=\"mermaid\" dir=\"ltr\" data-line=\"1\">graph TD; A--&gt;B</div>"))
    #expect(result.bodyHTML.contains("<code class=\"language-swift\">let a = 1</code>"))
    #expect(result.bodyHTML.contains("<td dir=\"auto\" class=\"align-center\">2</td>"))
    #expect(result.bodyHTML.contains("<td dir=\"auto\" class=\"align-end\">3</td>"))
}

@Test func scriptsLoadOnlyFromTheBundleAndOnlyWhenNeeded() {
    var options = RenderOptions()
    options.scripts = true
    let plain = MarkdownRenderer.render("Just text", options: options).html
    #expect(plain.contains("script-src mv-asset://local/;"))
    #expect(!plain.contains("katex") && !plain.contains("mermaid.min.js") && !plain.contains("mv-highlight"))
    let rich = MarkdownRenderer.render("$x$\n\n```js\n1\n```\n\n```mermaid\nA\n```", options: options).html
    #expect(rich.contains("katex.min.js") && rich.contains("mermaid.min.js") && rich.contains("mv-highlight.min.js"))
    #expect(!MarkdownRenderer.render("$x$").html.contains("script-src"))
    #expect(MarkdownRenderer.render("<script>alert(1)</script>", options: options).bodyHTML.contains("&lt;script&gt;"))
}

@Test func customCSSCannotCloseTheStyleTag() {
    var options = RenderOptions()
    options.customCSS = "body{color:red}</style><script>alert(1)</script>"
    let html = MarkdownRenderer.render("x", options: options).html
    #expect(!html.contains("</style><script>"))
}

@Test func outlineHeadingLinesIncludeFrontMatter() {
    let result = MarkdownRenderer.render("---\ndir: rtl\n---\n# Title\n\n## Part")
    #expect(result.headings.map(\.line) == [4, 6])
}

// MARK: Editing commands

private func apply(_ edit: TextEdit, to text: String) -> String {
    (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
}

@Test func togglesWrappingBothWays() {
    let wrapped = EditorCommands.toggleWrap("make bold now", selection: NSRange(location: 5, length: 4), prefix: "**", suffix: "**")
    #expect(apply(wrapped, to: "make bold now") == "make **bold** now")
    #expect(wrapped.selection == NSRange(location: 7, length: 4))
    let unwrapped = EditorCommands.toggleWrap("make **bold** now", selection: wrapped.selection, prefix: "**", suffix: "**")
    #expect(apply(unwrapped, to: "make **bold** now") == "make bold now")
}

@Test func smartPairsRespectWordsAndStepOver() {
    let open = EditorCommands.smartType("call ", selection: NSRange(location: 5, length: 0), character: "(")
    #expect(open.map { apply($0, to: "call ") } == "call ()")
    #expect(open?.selection == NSRange(location: 6, length: 0))
    #expect(EditorCommands.smartType("call()", selection: NSRange(location: 5, length: 0), character: ")")?.selection == NSRange(location: 6, length: 0))
    #expect(EditorCommands.smartType("don", selection: NSRange(location: 3, length: 0), character: "'") == nil)   // apostrophe
    #expect(EditorCommands.smartType("word", selection: NSRange(location: 0, length: 0), character: "(") == nil)  // before a word
    #expect(EditorCommands.smartType("a b", selection: NSRange(location: 0, length: 0), character: "*") == nil)
    let wrapStar = EditorCommands.smartType("a b", selection: NSRange(location: 2, length: 1), character: "*")
    #expect(wrapStar.map { apply($0, to: "a b") } == "a *b*")
    let delete = EditorCommands.smartDelete("x()", selection: NSRange(location: 2, length: 0))
    #expect(delete.map { apply($0, to: "x()") } == "x")
}

@Test func tabNestsListItemsOnly() {
    let text = "- one\n- two\nplain"
    let indent = EditorCommands.shiftListItems(text, selection: NSRange(location: 8, length: 0), outdent: false)
    #expect(indent.map { apply($0, to: text) } == "- one\n    - two\nplain")
    #expect(indent?.selection == NSRange(location: 12, length: 0))
    let outdent = EditorCommands.shiftListItems("- one\n    - two\n", selection: NSRange(location: 12, length: 0), outdent: true)
    #expect(outdent.map { apply($0, to: "- one\n    - two\n") } == "- one\n- two\n")
    #expect(EditorCommands.shiftListItems(text, selection: NSRange(location: 14, length: 0), outdent: false) == nil)
    let both = EditorCommands.shiftListItems("1. a\n2. b\n- [ ] c", selection: NSRange(location: 0, length: 16), outdent: false)
    #expect(both.map { apply($0, to: "1. a\n2. b\n- [ ] c") } == "    1. a\n    2. b\n    - [ ] c")
}

@Test func togglesLinePrefixes() {
    let text = "Title\n"
    let heading = EditorCommands.toggleLinePrefix(text, selection: NSRange(location: 2, length: 0), prefix: .heading2)
    #expect(apply(heading, to: text) == "## Title\n")
    let swapped = EditorCommands.toggleLinePrefix("## Title\n", selection: NSRange(location: 4, length: 0), prefix: .heading1)
    #expect(apply(swapped, to: "## Title\n") == "# Title\n")
    let removed = EditorCommands.toggleLinePrefix("> quote", selection: NSRange(location: 3, length: 0), prefix: .quote)
    #expect(apply(removed, to: "> quote") == "quote")
}

@Test func snippetsPlaceTheCaret() {
    let edit = EditorCommands.insertSnippet("text", selection: NSRange(location: 4, length: 0), snippet: "```\n{|}\n```\n")
    #expect(apply(edit, to: "text") == "text\n```\n\n```\n")
    #expect(edit.selection == NSRange(location: 9, length: 0))
}

@Test func formatsAndEditsTables() {
    let table = "| Name | سن |\n|:-|-:|\n| Ali | 30 |\n| Sara Long | 5 |"
    let formatted = TableEditor.apply(.format, to: table, at: 3)
    #expect(formatted.map { apply($0, to: table) } ==
        "| Name      | سن  |\n| :-------- | --: |\n| Ali       | 30  |\n| Sara Long | 5   |")
    let caretInAli = (table as NSString).range(of: "Ali").location
    let added = TableEditor.apply(.addRowBelow, to: table, at: caretInAli)
    #expect(added.map { apply($0, to: table) }?.components(separatedBy: "\n").count == 5)
    let column = TableEditor.apply(.addColumnAfter, to: table, at: 3)
    #expect(column.map { apply($0, to: table) }?.hasPrefix("| Name | ") == false)
    #expect(TableEditor.parse(column.map { apply($0, to: table) } ?? "")?.header.count == 3)
    let deleted = TableEditor.apply(.deleteRow, to: table, at: caretInAli)
    #expect(deleted.map { apply($0, to: table) }?.contains("Ali") == false)
    #expect(TableEditor.apply(.format, to: "no table here", at: 2) == nil)
}

@Test func snippetPlaceholdersAreSelected() {
    let edit = EditorCommands.insertSnippet("", selection: NSRange(location: 0, length: 0), snippet: "| {|Column|} | B |")
    #expect(edit.replacement == "| Column | B |")
    #expect(edit.selection == NSRange(location: 2, length: 6))
    let plain = EditorCommands.insertSnippet("ab", selection: NSRange(location: 1, length: 0), snippet: "X{|}Y")
    #expect(plain.replacement == "XY" && plain.selection == NSRange(location: 2, length: 0))
}

// MARK: Paste, assets, find & replace

@Test func convertsPastedHTMLToMarkdown() {
    let html = """
    <h2>Plan</h2><p>Some <b>bold</b>, <i>italic</i> and <a href="https://example.com">a link</a>.<br>Next line</p>
    <ul><li>One</li><li>Two<ul><li>Nested</li></ul></li></ul>
    <ol start="3"><li>Three</li></ol>
    <blockquote><p>Quoted</p></blockquote>
    <pre><code class="language-swift">let x = 1</code></pre>
    <table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2|3</td></tr></table>
    <p>متن <strong>فارسی</strong></p><script>alert(1)</script><a href="javascript:evil()">bad</a>
    """
    let markdown = HTMLToMarkdown.convert(html)
    #expect(markdown.contains("## Plan"))
    #expect(markdown.contains("Some **bold**, *italic* and [a link](https://example.com).  \nNext line"))
    #expect(markdown.contains("- One\n- Two\n    - Nested"))
    #expect(markdown.contains("3. Three"))
    #expect(markdown.contains("> Quoted"))
    #expect(markdown.contains("```swift\nlet x = 1\n```"))
    #expect(markdown.contains("| A | B |\n| --- | --- |\n| 1 | 2\\|3 |"))
    #expect(markdown.contains("متن **فارسی**"))
    #expect(!markdown.contains("alert") && !markdown.contains("javascript"))
}

@Test func savesAssetsBesideTheNoteWithoutOverwriting() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let note = root.appendingPathComponent("My Note.md")
    let service = FileService()
    let first = try await service.saveAsset(Data([1]), name: "My Note pasted", fileExtension: "PNG", beside: note, root: root)
    let second = try await service.saveAsset(Data([2]), name: "My Note pasted", fileExtension: "png", beside: note, root: root)
    #expect(first == "assets/my-note-pasted.png")
    #expect(second == "assets/my-note-pasted-2.png")
    #expect(try Data(contentsOf: root.appendingPathComponent("assets/my-note-pasted.png")) == Data([1]))
    await #expect(throws: VaultError.self) {
        _ = try await service.saveAsset(Data(), name: "x", fileExtension: "png", beside: URL(fileURLWithPath: "/tmp/elsewhere/n.md"), root: root)
    }
}

@Test func findsAndReplacesWithOptions() throws {
    let text = "Cat cat category\nکتاب cat"
    let plain = try FindReplace.matches(in: text, query: FindQuery("cat")).get()
    #expect(plain.count == 4)
    #expect(plain.last?.line == 2)
    #expect(try FindReplace.matches(in: text, query: FindQuery("cat", caseSensitive: true)).get().count == 3)
    #expect(try FindReplace.matches(in: text, query: FindQuery("cat", wholeWord: true)).get().count == 3)
    #expect(try FindReplace.matches(in: text, query: FindQuery("کتاب", wholeWord: true)).get().count == 1)
    let regex = try FindReplace.replaceAll(in: "2026-11-08", query: FindQuery("(\\d+)-(\\d+)-(\\d+)", regex: true), with: "$3/$2/$1").get()
    #expect(regex.text == "08/11/2026" && regex.count == 1)
    let literal = try FindReplace.replaceAll(in: "a.b", query: FindQuery("."), with: "$1").get()
    #expect(literal.text == "a$1b")
    #expect(FindReplace.matches(in: text, query: FindQuery("(", regex: true)).isFailure)
}

extension Result {
    var isFailure: Bool { if case .failure = self { return true } else { return false } }
}

// MARK: Copy formats and block copy

@Test func convertsToSlackJiraAndLinkedIn() {
    let source = "# Title\n\nSome **bold**, *it*, ~~old~~, `code` and [site](https://a.com).\n\n- one\n    - nested\n- [x] done\n\n```swift\nlet x = 1\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |"
    let slack = FormatConverter.convert(source, to: .slack)
    #expect(slack.contains("*Title*"))
    #expect(slack.contains("Some *bold*, _it_, ~old~, `code` and <https://a.com|site>."))
    #expect(slack.contains("• one\n    • nested\n• ☑ done"))
    #expect(slack.contains("```\nlet x = 1\n```"))
    let jira = FormatConverter.convert(source, to: .jira)
    #expect(jira.contains("h1. Title"))
    #expect(jira.contains("Some *bold*, _it_, -old-, {{code}} and [site|https://a.com]."))
    #expect(jira.contains("* one\n** nested"))
    #expect(jira.contains("{code:swift}\nlet x = 1\n{code}"))
    #expect(jira.contains("||A||B||\n|1|2|"))
    let linkedIn = FormatConverter.convert(source, to: .linkedIn)
    #expect(linkedIn.contains("𝗧𝗶𝘁𝗹𝗲"))
    #expect(linkedIn.contains("Some 𝗯𝗼𝗹𝗱, 𝘪𝘵,"))
    #expect(linkedIn.contains("site (https://a.com)"))
    #expect(UnicodeStyle.bold("سلام 12") == "سلام 𝟭𝟮")
}

@Test func extractsSingleBlocksForCopy() {
    let source = "---\ndir: rtl\n---\n# One\n\nText\n\n```js\na()\n```\n\n## Sub\n\n| A |\n|---|\n| 1 |\n\n# Two\n\nEnd"
    #expect(BlockExtractor.source(of: .code, index: 0, in: source) == "a()")
    #expect(BlockExtractor.source(of: .table, index: 0, in: source) == "| A |\n|---|\n| 1 |")
    #expect(BlockExtractor.source(of: .section, index: 0, in: source)?.hasPrefix("# One\n\nText") == true)
    #expect(BlockExtractor.source(of: .section, index: 0, in: source)?.contains("# Two") == false)
    #expect(BlockExtractor.source(of: .section, index: 1, in: source)?.hasPrefix("## Sub") == true)
    #expect(BlockExtractor.source(of: .section, index: 2, in: source) == "# Two\n\nEnd")
    #expect(BlockExtractor.source(of: .code, index: 5, in: source) == nil)
    let html = MarkdownRenderer.render(source).bodyHTML
    #expect(html.contains("href=\"vault-copy:code-0\""))
    #expect(html.contains("href=\"vault-copy:table-0\""))
    #expect(html.contains("href=\"vault-copy:section-2\""))
}

// MARK: Word export

@Test func writesAValidWordDocument() throws {
    let source = "# عنوان سند\n\nEnglish with **bold**, *italic*, `code`, and [a link](https://example.com).\n\nمتن فارسی با **تاکید**.\n\n1. first\n2. second\n    - nested\n\nBreak\n\n3. again\n\n- [x] done task\n\n> quoted\n\n```swift\nlet x = 1 < 2\n```\n\n| A | ب |\n|---|---|\n| 1 | ۲ |\n\n![pic](assets/p.png)"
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
    for part in ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "word/styles.xml", "word/numbering.xml", "word/_rels/document.xml.rels"] {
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
    let query = SearchQuery.parse("budget \"next quarter\" -draft tag:work #team path:projects modified:7d has:task title:plan 10:30", now: now, calendar: calendar)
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
                       text: "يك budget", tags: [], modified: now),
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
            ("/v/a.md", "Garden plan", date, 10, "Tomatoes and basil"),
            ("/v/b.md", "کتاب‌ها", date, 20, "يك کتاب خوب درباره‌ی باغ"),
            ("/v/c.md", "Recipes", date, 30, "Basil pesto \"quoted\""),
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
    let html = MarkdownRenderer.render("English paragraph.\n\nپاراگراف فارسی {dir=rtl}\n\n## Heading {dir=\"ltr\"}\n\n- item {.rtl}\n\nNot a marker {dir=up}", direction: .auto).bodyHTML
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
    let text = "I read Garden Plan today.\nSee [[Garden Plan]] and [garden plan](x.md).\n`Garden Plan`\nGardenPlanning is different. garden plan!"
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
        SearchDocument(url: URL(fileURLWithPath: "/v/c.md"), title: "C", relativePath: "c.md", text: "~~~ Python\nprint(1)\n~~~"),
    ]
    #expect(SearchEngine.search(SearchQuery.parse("lang:swift"), in: docs).map(\.url.lastPathComponent) == ["a.md"])
    #expect(SearchEngine.search(SearchQuery.parse("code:python"), in: docs).map(\.url.lastPathComponent) == ["c.md"])
}

@Test func splitsSpeakerNotesFromSlides() {
    let source = "---\ntheme: dark\n---\n# One\nPoint\n\nNote: Say hello\nand smile\n\n---\n\n## Two\n```\nNote: not a note\n```\n???\nSecret"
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
    let text = "See [[Garden Plann]] and [[Nothing Like It At All]].\n![a](assets/ok.png) ![b](missing.png) ![c](old/photo.jpg)\n```\n![x](in-code.png)\n```\n[doc](files/report.pdf)"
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
