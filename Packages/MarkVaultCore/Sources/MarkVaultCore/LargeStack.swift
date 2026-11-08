import Foundation

/// Runs deep tree walks on a thread with a large stack. Rendering recurses once per nesting level, and the
/// threads Swift concurrency uses have small stacks (~512 KB), so deeply nested notes could otherwise crash.
enum LargeStack {
    private final class Box<T>: @unchecked Sendable {
        var value: T?
        let body: () -> T
        init(_ body: @escaping () -> T) { self.body = body }
    }

    static func run<T>(_ body: @escaping () -> T) -> T {
        let box = Box(body)
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.value = box.body()
            done.signal()
        }
        thread.stackSize = 64 << 20
        thread.qualityOfService = Thread.current.qualityOfService
        thread.start()
        done.wait()
        guard let value = box.value else { return body() }   // unreachable: the thread always sets it
        return value
    }
}

/// Caps blockquote and list nesting so pathological files stay fast and safe; normal notes are unchanged.
enum NestingGuard {
    static let maxDepth = 64

    static func limit(_ text: String) -> String {
        guard text.contains(String(repeating: ">", count: 8)) || text.contains(String(repeating: " ", count: 64)) else { return text }
        var lines = ProseScanner.splitLines(text)
        var fences = FenceTracker()
        for index in lines.indices {
            let line = lines[index].content
            if fences.consume(line) { continue }
            // Quote markers beyond the limit.
            var quoteCount = 0, cut = line.startIndex
            for (offset, character) in zip(line.indices, line) {
                if character == ">" {
                    quoteCount += 1
                    if quoteCount <= maxDepth { cut = line.index(after: offset) }
                } else if character != " " {
                    break
                }
            }
            if quoteCount > maxDepth {
                let rest = line[cut...].drop { $0 == ">" || $0 == " " }
                lines[index].content = String(line[..<cut]) + " " + rest
                continue
            }
            // Indentation beyond the limit (4 spaces per level).
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            let width = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if width > maxDepth * 4 {
                lines[index].content = String(repeating: " ", count: maxDepth * 4) + line.dropFirst(indent.count)
            }
        }
        return ProseScanner.join(lines)
    }
}
