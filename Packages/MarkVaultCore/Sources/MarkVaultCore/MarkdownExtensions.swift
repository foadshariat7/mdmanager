import Foundation

/// Markdown extensions that swift-markdown does not parse: math (`$…$`, `$$…$$`), footnotes (`[^id]`),
/// and callouts (`> [!NOTE] Title`). They are swapped for private-use placeholder characters before parsing,
/// so emphasis and links inside math are never misread, then restored into HTML after rendering.
/// Line count is preserved, so source line numbers stay correct for scroll sync and task toggles.
struct MarkdownExtensions {
    struct Footnote {
        let id: String
        let text: String
    }

    struct Callout {
        let kind: String
        let title: String
    }

    private(set) var text = ""
    private(set) var math: [(tex: String, display: Bool)] = []
    private(set) var footnotes: [Footnote] = []
    private(set) var callouts: [Callout] = []
    /// Footnote ids in the order they are first referenced.
    private(set) var referenced: [String] = []

    static let mathOpen: Character = "\u{E010}", mathClose: Character = "\u{E011}"
    static let noteOpen: Character = "\u{E012}", noteClose: Character = "\u{E013}"
    static let calloutOpen: Character = "\u{E014}", calloutClose: Character = "\u{E015}"

    private static let footnoteDefinition = try? NSRegularExpression(pattern: "^ {0,3}\\[\\^([^\\]\\s]+)\\]:[ \\t]?(.*)$")
    private static let footnoteReference = try? NSRegularExpression(pattern: "\\[\\^([^\\]\\s]+)\\](?!:)")
    private static let calloutLine = try? NSRegularExpression(pattern: "^( {0,3}>[ \\t]?)\\[!([A-Za-z]+)\\][+-]?[ \\t]*(.*)$")
    private static let inlineMath = try? NSRegularExpression(
        pattern: "(?<![\\\\$\\w])\\$(?=[^\\s$])((?:[^$\\\\\\n]|\\\\.)+?)(?<=\\S)\\$(?![\\d$])")

    init(_ body: String) {
        var lines = ProseScanner.splitLines(body)
        var fences = FenceTracker()
        var inFence = [Bool](repeating: false, count: lines.count)
        for index in lines.indices { inFence[index] = fences.consume(lines[index].content) }
        let defined = extractFootnotes(&lines, inFence: inFence)
        extractDisplayMath(&lines, inFence: inFence)
        // Callouts, inline math, and footnote references in prose.
        for index in lines.indices where !inFence[index] {
            lines[index].content = replaceInline(in: lines[index].content, defined: defined)
        }
        text = ProseScanner.join(lines)
    }

    /// Footnote definitions (and their indented continuation lines) become blank lines. Returns the defined ids.
    private mutating func extractFootnotes(_ lines: inout [SourceLine], inFence: [Bool]) -> Set<String> {
        var definitions: [String: String] = [:]
        var order: [String] = []
        var index = 0
        while index < lines.count {
            let content = lines[index].content
            guard !inFence[index], let match = Self.footnoteDefinition?.firstMatch(in: content, range: content.fullRange)
            else { index += 1; continue }
            let ns = content as NSString
            let id = ns.substring(with: match.range(at: 1))
            var parts = [ns.substring(with: match.range(at: 2))]
            lines[index].content = ""
            index += 1
            while index < lines.count, !inFence[index],
                  lines[index].content.hasPrefix("    ") || lines[index].content.hasPrefix("\t") {
                parts.append(lines[index].content.trimmingCharacters(in: .whitespaces))
                lines[index].content = ""
                index += 1
            }
            if definitions[id] == nil { order.append(id) }
            definitions[id] = parts.joined(separator: "\n")
        }
        footnotes = order.map { Footnote(id: $0, text: definitions[$0] ?? "") }
        return Set(order)
    }

    /// Display math blocks: `$$` on its own line (or `$$…$$` on one line).
    private mutating func extractDisplayMath(_ lines: inout [SourceLine], inFence: [Bool]) {
        var index = 0
        while index < lines.count {
            let trimmed = lines[index].content.trimmingCharacters(in: .whitespaces)
            guard !inFence[index], trimmed.hasPrefix("$$") else { index += 1; continue }
            if trimmed.count > 4, trimmed.hasSuffix("$$") {
                lines[index].content = token(math: String(trimmed.dropFirst(2).dropLast(2)), display: true)
                index += 1
                continue
            }
            var end = index + 1
            while end < lines.count, !inFence[end], !lines[end].content.trimmingCharacters(in: .whitespaces).hasSuffix("$$") { end += 1 }
            guard end < lines.count, !inFence[end] else { index += 1; continue }
            var tex = [String(trimmed.dropFirst(2))]
            for inner in (index + 1)...end { tex.append(lines[inner].content) }
            tex[tex.count - 1] = String(tex[tex.count - 1].trimmingCharacters(in: .whitespaces).dropLast(2))
            lines[index].content = token(math: tex.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), display: true)
            for inner in (index + 1)...end { lines[inner].content = "" }
            index = end + 1
        }
    }

    /// One line outside code fences with its callout marker, inline math, and footnote references replaced.
    private mutating func replaceInline(in line: String, defined: Set<String>) -> String {
        var content = line
        if let match = Self.calloutLine?.firstMatch(in: content, range: content.fullRange) {
            let ns = content as NSString
            callouts.append(Callout(kind: ns.substring(with: match.range(at: 2)).lowercased(),
                                    title: ns.substring(with: match.range(at: 3))))
            content = ns.substring(with: match.range(at: 1))
                + String(Self.calloutOpen) + String(callouts.count - 1) + String(Self.calloutClose)
        }
        return ProseScanner.mapProse(content) { prose in
            var result = prose
            if result.contains("$"), let regex = Self.inlineMath {
                for match in regex.matches(in: result, range: result.fullRange).reversed() {
                    let tex = (result as NSString).substring(with: match.range(at: 1))
                    result = (result as NSString).replacingCharacters(in: match.range, with: token(math: tex, display: false))
                }
            }
            if result.contains("[^"), let regex = Self.footnoteReference {
                result = replaceFootnoteReferences(in: result, regex: regex, defined: defined)
            }
            return result
        }
    }

    private mutating func replaceFootnoteReferences(in prose: String, regex: NSRegularExpression, defined: Set<String>) -> String {
        var result = prose
        // Number in reading order first, then replace from the end so ranges stay valid.
        var replacements: [(NSRange, Int)] = []
        for match in regex.matches(in: result, range: result.fullRange) {
            let id = (result as NSString).substring(with: match.range(at: 1))
            guard defined.contains(id) else { continue }
            if !referenced.contains(id) { referenced.append(id) }
            replacements.append((match.range, (referenced.firstIndex(of: id) ?? 0) + 1))
        }
        for (range, number) in replacements.reversed() {
            result = (result as NSString).replacingCharacters(
                in: range, with: String(Self.noteOpen) + String(number) + String(Self.noteClose))
        }
        return result
    }

    private mutating func token(math tex: String, display: Bool) -> String {
        math.append((tex, display))
        return String(Self.mathOpen) + String(math.count - 1) + String(Self.mathClose)
    }

    /// Replaces math and footnote placeholders in rendered HTML, and appends the footnote list.
    func restore(_ html: String, renderFootnote: (String) -> String) -> String {
        var output = replaceTokens(in: html, open: Self.mathOpen, close: Self.mathClose) { index in
            guard math.indices.contains(index) else { return "" }
            let (tex, display) = math[index]
            let tag = display ? "div" : "span"
            return "<\(tag) class=\"math \(display ? "math-display" : "math-inline")\" dir=\"ltr\">\(MarkdownRenderer.escape(tex))</\(tag)>"
        }
        output = replaceTokens(in: output, open: Self.noteOpen, close: Self.noteClose) { number in
            "<sup class=\"footnote-ref\" id=\"fnref-\(number)\"><a href=\"#fn-\(number)\">\(number)</a></sup>"
        }
        // A display-math paragraph renders as <p><div>…</div></p>; unwrap it to valid HTML.
        output = output.replacingOccurrences(of: "<p([^>]*)>(<div class=\"math math-display\"[^<]*</div>)</p>",
                                              with: "$2", options: .regularExpression)
        guard !referenced.isEmpty else { return output }
        let items = referenced.enumerated().map { offset, id -> String in
            let number = offset + 1
            let body = renderFootnote(footnotes.first { $0.id == id }?.text ?? "")
            return "<li id=\"fn-\(number)\">\(body) "
                + "<a class=\"footnote-back\" href=\"#fnref-\(number)\" aria-label=\"Back to text\">↩</a></li>"
        }
        return output + "<section class=\"footnotes\"><hr><ol>\(items.joined())</ol></section>"
    }

    /// The callout encoded by a placeholder at the start of rendered blockquote HTML, with the placeholder removed.
    func callout(in blockquoteHTML: String) -> (callout: Callout, html: String)? {
        guard let open = blockquoteHTML.firstIndex(of: Self.calloutOpen),
              let close = blockquoteHTML[open...].firstIndex(of: Self.calloutClose),
              let index = Int(blockquoteHTML[blockquoteHTML.index(after: open)..<close]),
              callouts.indices.contains(index),
              // Only when the marker opens the quote's first paragraph.
              !blockquoteHTML[..<open].contains("</p>") else { return nil }
        var html = blockquoteHTML
        var after = blockquoteHTML.index(after: close)
        if after < html.endIndex, html[after] == "\n" { after = html.index(after: after) }
        html.removeSubrange(open..<after)
        html = html.replacingOccurrences(of: "<p[^>]*></p>", with: "", options: .regularExpression)
        return (callouts[index], html)
    }

    private func replaceTokens(in html: String, open: Character, close: Character, _ make: (Int) -> String) -> String {
        guard html.contains(open) else { return html }
        var output = ""
        var index = html.startIndex
        while let start = html[index...].firstIndex(of: open) {
            output += html[index..<start]
            guard let end = html[start...].firstIndex(of: close),
                  let number = Int(html[html.index(after: start)..<end]) else {
                output.append(html[start])
                index = html.index(after: start)
                continue
            }
            output += make(number)
            index = html.index(after: end)
        }
        return output + html[index...]
    }

    /// Restores placeholders as their source text, for plain-text output.
    func plain(_ text: String) -> String {
        var output = replaceTokens(in: text, open: Self.mathOpen, close: Self.mathClose) { index in
            math.indices.contains(index) ? math[index].tex : ""
        }
        output = replaceTokens(in: output, open: Self.noteOpen, close: Self.noteClose) { "[\($0)]" }
        return replaceTokens(in: output, open: Self.calloutOpen, close: Self.calloutClose) { index in
            callouts.indices.contains(index) ? callouts[index].title : ""
        }
    }
}

extension String {
    var fullRange: NSRange { NSRange(location: 0, length: (self as NSString).length) }
}

extension ProseScanner {
    /// Applies `transform` to the parts of one line that are outside inline code spans.
    public static func mapProse(_ line: String, _ transform: (String) -> String) -> String {
        guard line.contains("`") else { return transform(line) }
        var output = ""
        var segmentStart = line.startIndex
        var index = line.startIndex
        while index < line.endIndex {
            guard line[index] == "`" else { index = line.index(after: index); continue }
            var runEnd = index
            while runEnd < line.endIndex, line[runEnd] == "`" { runEnd = line.index(after: runEnd) }
            let run = String(line[index..<runEnd])
            if let close = line.range(of: run, range: runEnd..<line.endIndex) {
                output += transform(String(line[segmentStart..<index])) + line[index..<close.upperBound]
                segmentStart = close.upperBound
                index = close.upperBound
            } else { index = runEnd }
        }
        return output + transform(String(line[segmentStart...]))
    }
}

/// `:shortcode:` → emoji, from Unicode emoji names (`:grinning_face:`) plus common GitHub aliases (`:smile:`).
public enum EmojiShortcodes {
    static let table: [String: String] = {
        var table: [String: String] = [:]
        let ranges: [ClosedRange<UInt32>] = [0x2600...0x27BF, 0x2B00...0x2BFF, 0x1F300...0x1F5FF, 0x1F600...0x1F64F,
                                             0x1F680...0x1F6FF, 0x1F900...0x1F9FF, 0x1FA70...0x1FAFF]
        for range in ranges {
            for value in range {
                guard let scalar = Unicode.Scalar(value), scalar.properties.isEmoji, let name = scalar.properties.name else { continue }
                let key = name.lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
                let presented = scalar.properties.isEmojiPresentation ? String(scalar) : String(scalar) + "\u{FE0F}"
                table[key] = presented
            }
        }
        let aliases: [String: String] = [
            "smile": "😄", "smiley": "😃", "grin": "😁", "laughing": "😆", "joy": "😂", "rofl": "🤣", "wink": "😉",
            "blush": "😊", "heart_eyes": "😍", "kissing_heart": "😘", "thinking": "🤔", "sunglasses": "😎",
            "sweat_smile": "😅", "slightly_smiling_face": "🙂", "upside_down_face": "🙃", "neutral_face": "😐",
            "cry": "😢", "sob": "😭", "angry": "😠", "rage": "😡", "scream": "😱", "partying_face": "🥳", "nerd_face": "🤓",
            "+1": "👍", "thumbsup": "👍", "-1": "👎", "thumbsdown": "👎", "clap": "👏", "wave": "👋", "pray": "🙏",
            "ok_hand": "👌", "muscle": "💪", "raised_hands": "🙌", "point_right": "👉", "point_left": "👈",
            "point_up": "☝️", "point_down": "👇", "eyes": "👀", "heart": "❤️", "broken_heart": "💔", "sparkles": "✨",
            "star": "⭐", "fire": "🔥", "zap": "⚡", "tada": "🎉", "rocket": "🚀", "100": "💯", "bulb": "💡",
            "memo": "📝", "book": "📖", "books": "📚", "calendar": "📅", "date": "📅", "link": "🔗", "lock": "🔒",
            "unlock": "🔓", "key": "🔑", "bug": "🐛", "warning": "⚠️", "x": "❌", "white_check_mark": "✅",
            "heavy_check_mark": "✔️", "check": "✔️", "question": "❓", "exclamation": "❗", "information_source": "ℹ️",
            "arrow_right": "➡️", "arrow_left": "⬅️", "arrow_up": "⬆️", "arrow_down": "⬇️", "construction": "🚧",
            "pushpin": "📌", "paperclip": "📎", "mag": "🔍", "chart_with_upwards_trend": "📈",
            "chart_with_downwards_trend": "📉", "inbox_tray": "📥", "outbox_tray": "📤", "email": "📧", "phone": "📞",
            "computer": "💻", "iphone": "📱", "gift": "🎁", "trophy": "🏆", "medal": "🏅", "coffee": "☕", "tea": "🍵",
            "pizza": "🍕", "sun": "☀️", "sunny": "☀️", "cloud": "☁️", "umbrella": "☔", "snowflake": "❄️", "moon": "🌙",
            "earth_africa": "🌍", "globe_with_meridians": "🌐", "hourglass": "⌛", "alarm_clock": "⏰", "bell": "🔔",
            "speech_balloon": "💬", "thought_balloon": "💭", "hammer": "🔨", "wrench": "🔧", "gear": "⚙️",
            "package": "📦", "art": "🎨", "music": "🎵", "camera": "📷", "seedling": "🌱", "leaf": "🍃", "herb": "🌿",
            "rose": "🌹", "tulip": "🌷", "cat": "🐱", "dog": "🐶", "red_circle": "🔴", "green_circle": "🟢",
            "large_blue_circle": "🔵", "white_circle": "⚪", "black_circle": "⚫", "stop_sign": "🛑", "no_entry": "⛔",
            "triangular_flag_on_post": "🚩", "checkered_flag": "🏁", "hash": "#️⃣", "one": "1️⃣", "two": "2️⃣", "three": "3️⃣"
        ]
        table.merge(aliases) { _, alias in alias }
        return table
    }()

    private static let pattern = try? NSRegularExpression(pattern: ":([a-z0-9_+\\-]{1,40}):")

    /// Replaces known shortcodes; unknown ones (and times like 10:30:45) are left as typed.
    public static func replace(in text: String) -> String {
        guard text.contains(":"), let pattern else { return text }
        var output = text
        for match in pattern.matches(in: text, range: text.fullRange).reversed() {
            let name = (text as NSString).substring(with: match.range(at: 1))
            if let emoji = table[name] { output = (output as NSString).replacingCharacters(in: match.range, with: emoji) }
        }
        return output
    }
}
