import Foundation

enum HTMLToken: Equatable {
    case text(String)
    case open(name: String, attributes: [String: String])
    case close(name: String)
    /// An element whose content must never be shown, such as a script.
    case removed
}

/// Allowlist for the small set of raw HTML that Markdown authors use for layout.
enum HTMLSanitizer {
    static let voidTags: Set<String> = ["br", "hr", "img", "wbr"]

    private static let allowedTags: Set<String> = [
        "a", "abbr", "b", "blockquote", "br", "caption", "center", "cite", "code", "dd", "del", "details",
        "div", "dl", "dt", "em", "figcaption", "figure", "font", "h1", "h2", "h3", "h4", "h5", "h6", "hr",
        "i", "img", "ins", "kbd", "li", "mark", "ol", "p", "pre", "q", "s", "samp", "small", "span",
        "strike", "strong", "sub", "summary", "sup", "table", "tbody", "td", "tfoot", "th", "thead", "tr",
        "u", "ul", "var", "wbr"
    ]

    private static let removedWithContent: Set<String> = [
        "script", "style", "iframe", "object", "embed", "svg", "math", "template", "noscript",
        "textarea", "select", "title", "head", "audio", "video", "canvas"
    ]

    static func isAllowed(_ tag: String) -> Bool {
        allowedTags.contains(tag)
    }

    static func tokenize(_ html: String) -> [HTMLToken] {
        var tokens: [HTMLToken] = []
        var index = html.startIndex
        var textStart = index

        func flush(to end: String.Index) {
            if textStart < end {
                tokens.append(.text(String(html[textStart..<end])))
            }
        }

        while index < html.endIndex {
            guard html[index] == "<" else {
                index = html.index(after: index)
                continue
            }

            let rest = html[index...]
            if rest.hasPrefix("<!--") {
                flush(to: index)
                index = rest.range(of: "-->")?.upperBound ?? html.endIndex
                textStart = index
                continue
            }

            guard let tag = parseTag(rest) else {
                index = html.index(after: index)
                continue
            }

            flush(to: index)
            index = tag.end
            if let token = tag.token {
                if case let .open(name, _) = token, removedWithContent.contains(name) {
                    tokens.append(.removed)
                    if !tag.isSelfClosing {
                        let closing = html[index...].range(of: "</\(name)", options: .caseInsensitive)
                        index = closing.flatMap { html[$0.upperBound...].firstIndex(of: ">") }
                            .map { html.index(after: $0) } ?? html.endIndex
                    }
                } else {
                    tokens.append(token)
                }
            }
            textStart = index
        }
        flush(to: html.endIndex)
        return tokens
    }

    private static func parseTag(_ text: Substring) -> (token: HTMLToken?, isSelfClosing: Bool, end: String.Index)? {
        var index = text.index(after: text.startIndex)
        guard index < text.endIndex else {
            return nil
        }
        if text[index] == "!" || text[index] == "?" {
            let end = text[index...].firstIndex(of: ">").map { text.index(after: $0) } ?? text.endIndex
            return (nil, true, end)
        }

        let isClosing = text[index] == "/"
        if isClosing {
            index = text.index(after: index)
        }
        let name = text[index...].prefix { $0.isASCIIAlphanumeric || $0 == "-" }
        guard let first = name.first, first.isLetter else {
            return nil
        }
        index = name.endIndex

        var attributes: [String: String] = [:]
        while index < text.endIndex {
            let char = text[index]
            if char == ">" {
                let isSelfClosing = text[text.index(before: index)] == "/"
                let tag = name.lowercased()
                let token: HTMLToken = isClosing ? .close(name: tag) : .open(name: tag, attributes: attributes)
                return (token, isSelfClosing, text.index(after: index))
            }
            if char.isWhitespace || char == "/" || char == "=" || char == "\"" || char == "'" {
                index = text.index(after: index)
                continue
            }

            let key = text[index...].prefix { !$0.isWhitespace && !"=>/\"'".contains($0) }
            index = key.endIndex
            var value = ""
            var cursor = text[index...].firstIndex { !$0.isWhitespace } ?? text.endIndex
            if cursor < text.endIndex, text[cursor] == "=" {
                cursor = text.index(after: cursor)
                cursor = text[cursor...].firstIndex { !$0.isWhitespace } ?? text.endIndex
                if cursor < text.endIndex, text[cursor] == "\"" || text[cursor] == "'" {
                    let quote = text[cursor]
                    let start = text.index(after: cursor)
                    guard let close = text[start...].firstIndex(of: quote) else {
                        return nil
                    }
                    value = String(text[start..<close])
                    index = text.index(after: close)
                } else {
                    let raw = text[cursor...].prefix { !$0.isWhitespace && $0 != ">" }
                    value = String(raw)
                    index = raw.endIndex
                }
            }
            if attributes[key.lowercased()] == nil {
                attributes[key.lowercased()] = decodeEntities(value)
            }
        }
        return nil
    }

    /// Attributes that are safe on any allowed tag. Links and images are handled by the renderer.
    static func safeAttributes(_ attributes: [String: String], tag: String) -> String {
        var output = ""

        if let align = attributes["align"]?.lowercased(), ["left", "center", "right"].contains(align) {
            output += #" align="\#(align)""#
        }
        for key in ["colspan", "rowspan", "start"] {
            if let value = attributes[key], let number = Int(value), (0...1_000).contains(number) {
                output += #" \#(key)="\#(number)""#
            }
        }
        if let id = attributes["id"] ?? (tag == "a" ? attributes["name"] : nil),
           matches(id, #"^[\p{L}\p{N}_.\-]{1,200}$"#) {
            output += #" id="\#(HTMLEscaping.attribute(id))""#
        }
        if let title = attributes["title"] {
            output += #" title="\#(HTMLEscaping.attribute(title))""#
        }
        if tag == "details", attributes["open"] != nil {
            output += " open"
        }

        var styles: [String] = []
        if tag == "font", let color = attributes["color"], isColor(color) {
            styles.append("color: \(color)")
        }
        for declaration in (attributes["style"] ?? "").split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2 else {
                continue
            }
            let property = parts[0].lowercased()
            let value = parts[1]
            switch property {
            case "color", "background-color":
                if isColor(value) { styles.append("\(property): \(value)") }
            case "background":
                if isColor(value) { styles.append("background-color: \(value)") }
            case "text-align":
                if ["left", "center", "right"].contains(value.lowercased()) { styles.append("text-align: \(value)") }
            default:
                break
            }
        }
        if !styles.isEmpty {
            output += #" style="\#(HTMLEscaping.attribute(styles.joined(separator: "; ")))""#
        }
        return output
    }

    /// Escapes markup but keeps entities such as `&nbsp;` working.
    static func text(_ value: String) -> String {
        HTMLEscaping.text(value).replacingOccurrences(
            of: #"&amp;(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z][a-zA-Z0-9]{1,31});"#,
            with: "&$1;",
            options: .regularExpression
        )
    }

    private static func isColor(_ value: String) -> Bool {
        matches(value, #"^(#[0-9a-fA-F]{3,8}|[a-zA-Z]{3,24}|(rgb|hsl)a?\([0-9.,%\s/]{1,40}\))$"#)
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    private static func decodeEntities(_ value: String) -> String {
        guard value.contains("&") else {
            return value
        }
        var decoded = value
        while let range = decoded.range(of: #"&#([0-9]{1,7}|[xX][0-9a-fA-F]{1,6});?"#, options: .regularExpression) {
            let digits = decoded[range].dropFirst(2).filter { $0 != ";" }
            let isHex = digits.first == "x" || digits.first == "X"
            let code = isHex ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            let character = code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "\u{FFFD}"
            // A decoded "&" could form a new entity, so keep it out of the next round.
            decoded.replaceSubrange(range, with: character == "&" ? "&amp;" : character)
        }
        return decoded
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
