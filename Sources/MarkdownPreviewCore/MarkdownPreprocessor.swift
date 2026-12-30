import Foundation
import Markdown

/// Private marker characters inserted before parsing and resolved while rendering.
/// They live at the very end of the last Private Use plane; any copies in the input are stripped first.
enum InlineMarker {
    static let mathOpen: Character = "\u{10FFF0}"
    static let mathClose: Character = "\u{10FFF1}"
    static let highlightOpen: Character = "\u{10FFF2}"
    static let highlightClose: Character = "\u{10FFF3}"
    /// Invisible non-punctuation character that lets `**` sit next to CJK punctuation.
    static let nudge: Character = "\u{10FFF4}"

    static func isMarker(_ scalar: Unicode.Scalar) -> Bool {
        (0x10FFF0...0x10FFF4).contains(scalar.value)
    }

    static func strip(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isMarker) else {
            return text
        }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.lazy.filter { !isMarker($0) })
        return String(scalars)
    }
}

struct MathFragment {
    let source: String
    let isDisplay: Bool
}

/// Rewrites syntax that cmark does not understand (math, ==highlight==, paths with spaces,
/// bold next to CJK punctuation) while leaving code and raw HTML untouched.
struct MarkdownPreprocessor {
    static let parseOptions: ParseOptions = [.disableSmartOpts]

    private(set) var mathFragments: [MathFragment] = []

    static func normalizeInput(_ markdown: String) -> String {
        var text = markdown
        if text.utf8.contains(0x0D) {
            text = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        }
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        return InlineMarker.strip(text)
    }

    mutating func process(_ markdown: String) -> String {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
        let protected = protectedLines(in: markdown, count: lines.count)
        var output: [String] = []
        output.reserveCapacity(lines.count)
        var chunk: [Substring] = []

        for (index, line) in lines.enumerated() {
            let isBlank = line.allSatisfy(\.isWhitespace)
            if protected[index] || isBlank {
                flush(&chunk, into: &output)
                output.append(String(line))
            } else {
                chunk.append(line)
            }
        }
        flush(&chunk, into: &output)
        return output.joined(separator: "\n")
    }

    private mutating func flush(_ chunk: inout [Substring], into output: inout [String]) {
        guard !chunk.isEmpty else {
            return
        }
        var scanner = InlineScanner(text: chunk.joined(separator: "\n"), mathOffset: mathFragments.count)
        output.append(scanner.run())
        mathFragments += scanner.math
        chunk.removeAll(keepingCapacity: true)
    }

    /// Lets the real parser decide which lines are code or HTML blocks.
    private func protectedLines(in markdown: String, count: Int) -> [Bool] {
        var protected = [Bool](repeating: false, count: count)
        var pending: [Markup] = [Document(parsing: markdown, options: Self.parseOptions)]
        while let markup = pending.popLast() {
            if markup is CodeBlock || markup is HTMLBlock {
                if let range = markup.range {
                    let first = max(range.lowerBound.line - 1, 0)
                    let last = min(range.upperBound.line - 1, count - 1)
                    if first <= last {
                        for line in first...last {
                            protected[line] = true
                        }
                    }
                }
            } else if !(markup is Paragraph) {
                pending.append(contentsOf: markup.children)
            }
        }
        return protected
    }
}

private struct InlineScanner {
    private let chars: [Character]
    private let mathOffset: Int
    private(set) var math: [MathFragment] = []

    private var output = ""
    private var highlightClosers: Set<Int> = []
    private var unmatchedBacktickRuns: Set<Int> = []
    private var displayMathExhausted = false
    private var openEmphasis: [Int] = []

    init(text: String, mathOffset: Int) {
        chars = Array(text)
        self.mathOffset = mathOffset
    }

    mutating func run() -> String {
        var index = 0
        while index < chars.count {
            if highlightClosers.contains(index) {
                output.append(InlineMarker.highlightClose)
                index += 2
                continue
            }

            switch chars[index] {
            case "]":
                if let end = linkDestinationEnd(at: index) {
                    let destination = String(chars[(index + 2)..<(end - 1)])
                    output += "](" + LinkDestination.normalize(destination) + ")"
                    index = end
                    continue
                }
            case "\\", "`", "<":
                if let end = opaqueEnd(at: index) {
                    copy(index..<end)
                    index = end
                    continue
                }
                if chars[index] == "`" {
                    let end = index + runLength(at: index)
                    copy(index..<end)
                    index = end
                    continue
                }
            case "h", "w":
                if let end = urlEnd(at: index) {
                    copy(index..<end)
                    index = end
                    continue
                }
            case "$":
                if let end = consumeMath(at: index) {
                    index = end
                    continue
                }
                let end = index + runLength(at: index)
                copy(index..<end)
                index = end
                continue
            case "=":
                let length = runLength(at: index)
                if length == 2, let closer = highlightCloser(from: index) {
                    highlightClosers.insert(closer)
                    output.append(InlineMarker.highlightOpen)
                } else {
                    copy(index..<(index + length))
                }
                index += length
                continue
            case "*":
                index = consumeEmphasis(at: index)
                continue
            default:
                break
            }

            output.append(chars[index])
            index += 1
        }
        return output
    }

    private mutating func copy(_ range: Range<Int>) {
        output.append(contentsOf: chars[range])
    }

    private func character(at index: Int) -> Character? {
        chars.indices.contains(index) ? chars[index] : nil
    }

    private func runLength(at index: Int) -> Int {
        var end = index
        while end < chars.count, chars[end] == chars[index] {
            end += 1
        }
        return end - index
    }

    // MARK: Opaque constructs

    /// End of an escape, code span or inline HTML tag that must be copied verbatim.
    private mutating func opaqueEnd(at index: Int) -> Int? {
        switch chars[index] {
        case "\\":
            return min(index + 2, chars.count)
        case "`":
            let length = runLength(at: index)
            guard !unmatchedBacktickRuns.contains(length) else {
                return nil
            }
            var cursor = index + length
            while cursor < chars.count {
                guard chars[cursor] == "`" else {
                    cursor += 1
                    continue
                }
                let candidate = runLength(at: cursor)
                cursor += candidate
                if candidate == length {
                    return cursor
                }
            }
            unmatchedBacktickRuns.insert(length)
            return nil
        case "<":
            guard let next = character(at: index + 1),
                  next == "/" || next == "!" || (next.isASCII && next.isLetter) else {
                return nil
            }
            let limit = min(index + 2_000, chars.count)
            var cursor = index + 1
            while cursor < limit, chars[cursor] != "<" {
                if chars[cursor] == ">" {
                    return cursor + 1
                }
                cursor += 1
            }
            return nil
        default:
            return nil
        }
    }

    /// `index` points at `]`; returns the position after the matching `)`.
    private func linkDestinationEnd(at index: Int) -> Int? {
        guard character(at: index) == "]", character(at: index + 1) == "(" else {
            return nil
        }
        let limit = min(index + 1_000, chars.count)
        var cursor = index + 2
        var depth = 0
        var quote: Character?
        while cursor < limit, chars[cursor] != "\n" {
            let char = chars[cursor]
            if char == "\\" {
                cursor += 2
                continue
            }
            if let open = quote {
                if char == open {
                    quote = nil
                }
            } else if (char == "\"" || char == "'"), chars[cursor - 1].isWhitespace {
                quote = char
            } else if char == "(" {
                depth += 1
            } else if char == ")" {
                if depth == 0 {
                    return cursor + 1
                }
                depth -= 1
            }
            cursor += 1
        }
        return nil
    }

    private func urlEnd(at index: Int) -> Int? {
        if let previous = character(at: index - 1), previous.isASCIIAlphanumeric {
            return nil
        }
        let prefixes = ["https://", "http://", "www."]
        guard prefixes.contains(where: { chars[index...].starts(with: $0) }) else {
            return nil
        }
        var cursor = index
        while cursor < chars.count,
              !AutoLink.isTerminator(chars[cursor]),
              chars[cursor] != "*",
              !highlightClosers.contains(cursor) {
            cursor += 1
        }
        return cursor
    }

    // MARK: Math

    private mutating func consumeMath(at index: Int) -> Int? {
        let length = runLength(at: index)
        if length == 2 {
            return consumeDisplayMath(at: index)
        }
        guard length == 1 else {
            return nil
        }
        return consumeInlineMath(at: index)
    }

    private mutating func consumeDisplayMath(at index: Int) -> Int? {
        guard !displayMathExhausted else {
            return nil
        }
        var cursor = index + 2
        while cursor + 1 < chars.count {
            if chars[cursor] == "\\" {
                cursor += 2
                continue
            }
            if chars[cursor] == "$", chars[cursor + 1] == "$" {
                let source = displaySource(index: index, end: cursor)
                guard !source.isEmpty else {
                    return nil
                }
                emitMath(source, isDisplay: true)
                return cursor + 2
            }
            cursor += 1
        }
        displayMathExhausted = true
        return nil
    }

    /// Removes the `>` prefixes that block quotes leave on continuation lines.
    private func displaySource(index: Int, end: Int) -> String {
        var lineStart = index
        while lineStart > 0, chars[lineStart - 1] != "\n" {
            lineStart -= 1
        }
        let isQuoted = chars[lineStart..<index].first { !$0.isWhitespace } == ">"
        let raw = String(chars[(index + 2)..<end])
        guard isQuoted else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                var rest = line.drop { $0 == " " }
                if rest.first == ">" {
                    rest = rest.dropFirst()
                    if rest.first == " " {
                        rest = rest.dropFirst()
                    }
                }
                return String(rest)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Follows Pandoc/GitHub rules so prices and shell variables are not mistaken for formulas.
    private mutating func consumeInlineMath(at index: Int) -> Int? {
        if let previous = character(at: index - 1), previous.isASCIIAlphanumeric {
            return nil
        }
        guard let first = character(at: index + 1), !first.isWhitespace else {
            return nil
        }
        let limit = min(index + 2_000, chars.count)
        var cursor = index + 1
        while cursor < limit, chars[cursor] != "\n" {
            if chars[cursor] == "\\" {
                cursor += 2
                continue
            }
            if chars[cursor] == "$" {
                guard !chars[cursor - 1].isWhitespace,
                      !(character(at: cursor + 1)?.isASCIIAlphanumeric ?? false),
                      character(at: cursor + 1) != "$" else {
                    return nil
                }
                let source = chars[(index + 1)..<cursor]
                if source.contains(where: \.isCJKRelated), !source.contains("\\") {
                    return nil
                }
                emitMath(String(source), isDisplay: false)
                return cursor + 1
            }
            cursor += 1
        }
        return nil
    }

    private mutating func emitMath(_ source: String, isDisplay: Bool) {
        output.append(InlineMarker.mathOpen)
        output += String(mathOffset + math.count)
        output.append(InlineMarker.mathClose)
        math.append(MathFragment(source: source, isDisplay: isDisplay))
    }

    // MARK: Highlight

    private mutating func highlightCloser(from index: Int) -> Int? {
        if let previous = character(at: index - 1), previous.isASCIIAlphanumeric {
            return nil
        }
        guard let first = character(at: index + 2), !first.isWhitespace else {
            return nil
        }
        let limit = min(index + 1_000, chars.count)
        var cursor = index + 2
        while cursor < limit, chars[cursor] != "\n", chars[cursor] != "|" {
            if let end = opaqueEnd(at: cursor) ?? linkDestinationEnd(at: cursor) {
                cursor = end
                continue
            }
            if chars[cursor] == "=" {
                let length = runLength(at: cursor)
                if length == 2,
                   !chars[cursor - 1].isWhitespace,
                   !(character(at: cursor + 2)?.isASCIIAlphanumeric ?? false) {
                    return cursor
                }
                cursor += length
                continue
            }
            cursor += 1
        }
        return nil
    }

    // MARK: Emphasis next to CJK punctuation

    /// CommonMark refuses `**标题：**正文` because the closing run follows punctuation and precedes a letter.
    /// Chinese has no spaces around emphasis, so a hidden letter-like marker is placed inside the run.
    private mutating func consumeEmphasis(at index: Int) -> Int {
        let length = runLength(at: index)
        let end = index + length
        let previous = character(at: index - 1) ?? " "
        let next = character(at: end) ?? " "
        let involvesCJK = previous.isCJKRelated || next.isCJKRelated

        let closes = !previous.isWhitespace
            && (openEmphasis.contains(length) || (length == 3 && openEmphasis.count >= 2))
        if closes {
            if involvesCJK, previous.isMarkdownPunctuation, !next.isWhitespace, !next.isMarkdownPunctuation {
                output.append(InlineMarker.nudge)
            }
            copy(index..<end)
            if let position = openEmphasis.lastIndex(of: length) {
                openEmphasis.removeSubrange(position...)
            } else {
                openEmphasis.removeLast(2)
            }
            return end
        }

        copy(index..<end)
        if !next.isWhitespace {
            if involvesCJK, next.isMarkdownPunctuation, !previous.isWhitespace, !previous.isMarkdownPunctuation {
                output.append(InlineMarker.nudge)
            }
            openEmphasis.append(length)
        }
        return end
    }
}

enum AutoLink {
    static func isTerminator(_ character: Character) -> Bool {
        character.isWhitespace
            || "<>\"`".contains(character)
            || "，。；：！？、（）《》〈〉【】「」『』“”‘’…".contains(character)
            || character.unicodeScalars.contains(where: InlineMarker.isMarker)
    }

    /// Returns the URL that starts at `start`, without trailing sentence punctuation.
    static func parse(_ text: String, start: String.Index) -> (label: String, destination: String, end: String.Index)? {
        guard "hmw".contains(text[start]) else {
            return nil
        }
        if start > text.startIndex, text[text.index(before: start)].isASCIIAlphanumeric {
            return nil
        }
        let remainder = text[start...]
        guard let prefix = ["https://", "http://", "mailto:", "www."].first(where: { remainder.hasPrefix($0) }) else {
            return nil
        }

        var label = remainder.prefix { !isTerminator($0) }
        while let last = label.last {
            if last == ")" {
                guard label.filter({ $0 == ")" }).count > label.filter({ $0 == "(" }).count else {
                    break
                }
            } else if !".,;:!?'*]".contains(last) {
                break
            }
            label.removeLast()
        }
        guard label.count > prefix.count else {
            return nil
        }
        let destination = prefix == "www." ? "http://" + label : String(label)
        return (String(label), destination, label.endIndex)
    }
}

enum LinkDestination {
    /// Percent-encodes spaces in file paths, which CommonMark would otherwise reject.
    static func normalize(_ destination: String) -> String {
        guard destination.contains(" "),
              !destination.hasPrefix("<"),
              destination.contains("/") || destination.contains(".") else {
            return destination
        }

        let titleStart = titleDelimiterStart(in: destination) ?? destination.endIndex
        let path = destination[..<titleStart].trimmingCharacters(in: .whitespacesAndNewlines)
        return path.replacingOccurrences(of: " ", with: "%20") + destination[titleStart...]
    }

    private static func titleDelimiterStart(in destination: String) -> String.Index? {
        var index = destination.startIndex
        while index < destination.endIndex {
            if destination[index].isWhitespace {
                let next = destination[index...].firstIndex { !$0.isWhitespace }
                if let next, let last = destination.last(where: { !$0.isWhitespace }) {
                    let closer: Character? = ["\"": "\"", "'": "'", "(": ")"][destination[next]]
                    if closer == last {
                        return index
                    }
                }
            }
            index = destination.index(after: index)
        }
        return nil
    }
}

extension Character {
    var isASCIIAlphanumeric: Bool {
        isASCII && (isLetter || isNumber)
    }

    var isMarkdownPunctuation: Bool {
        isPunctuation || isSymbol
    }

    /// CJK letters plus the punctuation that Chinese text commonly uses.
    var isCJKRelated: Bool {
        guard let value = unicodeScalars.first?.value else {
            return false
        }
        switch value {
        case 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x323AF:
            return true
        case 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2026, 0x00B7:
            return true
        default:
            return false
        }
    }
}
