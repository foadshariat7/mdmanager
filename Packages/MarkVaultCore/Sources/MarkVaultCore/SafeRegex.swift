import Foundation

/// A compiled regular expression without `try!`: if the pattern were ever invalid it matches nothing
/// instead of crashing. Used for the fixed patterns in the parsers.
struct SafeRegex: @unchecked Sendable {
    // NSRegularExpression is immutable and documented as thread-safe.
    private let expression: NSRegularExpression?

    init(_ pattern: String, options: NSRegularExpression.Options = []) {
        expression = try? NSRegularExpression(pattern: pattern, options: options)
    }

    /// False if the pattern did not compile (checked by the test suite).
    var isValid: Bool { expression != nil }

    func matches(in string: String, range: NSRange) -> [NSTextCheckingResult] {
        expression?.matches(in: string, range: range) ?? []
    }

    func firstMatch(in string: String, range: NSRange) -> NSTextCheckingResult? {
        expression?.firstMatch(in: string, range: range)
    }

    func stringByReplacingMatches(in string: String, range: NSRange, withTemplate template: String) -> String {
        expression?.stringByReplacingMatches(in: string, range: range, withTemplate: template) ?? string
    }
}
