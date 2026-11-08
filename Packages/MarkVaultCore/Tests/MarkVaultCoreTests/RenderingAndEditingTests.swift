import Foundation
import Testing
@testable import MarkVaultCore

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
    #expect(html.contains("<div class=\"callout callout-warning\" dir=\"auto\" data-line=\"1\"><div class=\"callout-title\"><span "
        + "class=\"callout-icon\" aria-hidden=\"true\">⚠️</span> Careful now</div>"))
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
    let stepOver = EditorCommands.smartType("call()", selection: NSRange(location: 5, length: 0), character: ")")
    #expect(stepOver?.selection == NSRange(location: 6, length: 0))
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
        _ = try await service.saveAsset(Data(), name: "x", fileExtension: "png",
                                        beside: URL(fileURLWithPath: "/tmp/elsewhere/n.md"), root: root)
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
    let source = "# Title\n\nSome **bold**, *it*, ~~old~~, `code` and [site](https://a.com).\n\n- one\n    - nested\n- [x] done\n\n"
        + "```swift\nlet x = 1\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |"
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
