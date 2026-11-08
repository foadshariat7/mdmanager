import Foundation

/// Direction helpers shared by the renderer, editor, and exports.
public enum Bidi {
    /// Direction of the first strong character (Unicode bidi rule P2), or nil if there is none.
    public static func firstStrong(in text: String) -> TextDirection? {
        for scalar in text.unicodeScalars {
            if isRightToLeftScalar(scalar) { return .rtl }
            if scalar.properties.isAlphabetic { return .ltr }
        }
        return nil
    }

    /// Strong right-to-left characters: Hebrew, Arabic, Syriac, Thaana, N'Ko, and their presentation forms.
    public static func isRightToLeftScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
            // Combining marks and digits in these blocks are not strong; letters are.
            return scalar.properties.isAlphabetic
        default:
            return false
        }
    }

    /// Whether text displays right to left under `direction` (Automatic follows the first strong character).
    public static func isRightToLeft(_ text: String, direction: TextDirection) -> Bool {
        switch direction {
        case .rtl: return true
        case .ltr: return false
        case .auto: return firstStrong(in: text) == .rtl
        }
    }

    // MARK: Per-block direction markers

    /// A trailing `{dir=rtl}`, `{dir="ltr"}`, `{dir=auto}`, `{.rtl}`, or `{.ltr}` on a paragraph, heading, or list item.
    private static let marker = try? NSRegularExpression(
        pattern: "[ \\t]*\\{\\s*(?:dir\\s*=\\s*[\"“”']?(rtl|ltr|auto)[\"“”']?|\\.(rtl|ltr))\\s*\\}[ \\t]*$",
        options: .caseInsensitive)

    /// The direction marker at the end of `line`, and the line without it.
    public static func blockMarker(in line: String) -> (direction: TextDirection, stripped: String)? {
        let range = NSRange(location: 0, length: (line as NSString).length)
        guard let match = marker?.firstMatch(in: line, range: range) else { return nil }
        let ns = line as NSString
        let group = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
        let value = ns.substring(with: group).lowercased()
        guard let direction = TextDirection(rawValue: value) else { return nil }
        return (direction, ns.replacingCharacters(in: match.range, with: ""))
    }

    /// Sets (or clears, with nil) the direction marker on the last line of the paragraph containing `location`.
    public static func settingBlockDirection(_ direction: TextDirection?, in text: String, at location: Int) -> TextEdit {
        let ns = text as NSString
        // Paragraph = run of non-blank lines around the caret.
        var start = ns.lineRange(for: NSRange(location: min(location, ns.length), length: 0)).location
        var end = NSMaxRange(ns.lineRange(for: NSRange(location: min(location, ns.length), length: 0)))
        while start > 0 {
            let previous = ns.lineRange(for: NSRange(location: start - 1, length: 0))
            if ns.substring(with: previous).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { break }
            start = previous.location
        }
        while end < ns.length {
            let next = ns.lineRange(for: NSRange(location: end, length: 0))
            if ns.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { break }
            end = NSMaxRange(next)
        }
        // Last line of the paragraph, without its newline.
        var lastLine = ns.lineRange(for: NSRange(location: max(start, end - 1), length: 0))
        if lastLine.length > 0, ns.substring(with: NSRange(location: NSMaxRange(lastLine) - 1, length: 1)) == "\n" { lastLine.length -= 1 }
        let line = ns.substring(with: lastLine)
        let base = blockMarker(in: line)?.stripped ?? line
        let updated = direction.map { base + " {dir=\($0.rawValue)}" } ?? base
        return TextEdit(range: lastLine, replacement: updated,
                        selection: NSRange(location: min(location, lastLine.location + (updated as NSString).length), length: 0))
    }

    // MARK: Digits

    /// Digit shapes for numbers in right-to-left text.
    public enum Digits: String, CaseIterable, Sendable {
        /// ASCII `0–9`, Persian `۰–۹`, or Arabic-Indic `٠–٩`.
        case western, persian, arabic
    }

    /// Replaces ASCII digits with Persian (۰–۹) or Arabic-Indic (٠–٩) digits.
    public static func localizeDigits(_ text: String, _ digits: Digits) -> String {
        guard digits != .western, text.contains(where: { $0.isASCII && $0.isNumber }) else { return text }
        let zero: UInt32 = digits == .persian ? 0x06F0 : 0x0660
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if (0x30...0x39).contains(scalar.value), let mapped = Unicode.Scalar(zero + scalar.value - 0x30) {
                scalars.append(mapped)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}
