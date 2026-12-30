import Foundation

/// Static syntax highlighting. Produces escaped HTML with `tok-*` spans and never runs scripts.
struct CodeHighlighter {
    func render(_ code: String, language: String?) -> String {
        switch language?.lowercased() {
        case "swift":
            return renderSwiftCode(code)
        case "json", "jsonc", "json5":
            return renderJSONCode(code)
        case "yaml", "yml":
            return renderYAMLCode(code)
        case "bash", "sh", "shell", "zsh", "console":
            return renderShellCode(code)
        case "javascript", "js", "jsx", "mjs", "typescript", "ts", "tsx":
            return renderJavaScriptCode(code)
        case "python", "py":
            return renderPythonCode(code)
        case "html", "xml", "svg", "vue", "plist":
            return renderHTMLCode(code)
        case "css", "scss", "less":
            return renderCSSCode(code)
        case "diff", "patch":
            return GenericHighlighter.renderDiff(code)
        case let name?:
            return GenericHighlighter.language(name)?.render(code) ?? HTMLEscaping.text(code)
        case nil:
            return HTMLEscaping.text(code)
        }
    }

    private func renderSwiftCode(_ code: String) -> String {
        let keywords: Set<String> = [
            "actor", "as", "async", "await", "break", "case", "catch", "class", "continue",
            "default", "defer", "do", "else", "enum", "extension", "false", "for", "func",
            "guard", "if", "import", "in", "init", "let", "nil", "private", "public", "return",
            "self", "static", "struct", "switch", "throw", "throws", "true", "try", "var", "while"
        ]

        var output = ""

        for line in code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            var index = line.startIndex

            while index < line.endIndex {
                let remainder = line[index...]

                if remainder.hasPrefix("//") {
                    output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(remainder)))</span>"#
                    index = line.endIndex
                    continue
                }

                if line[index] == "\"" {
                    let end = findStringEnd(in: line, from: index)
                    output += #"<span class="tok-string">\#(HTMLEscaping.text(String(line[index..<end])))</span>"#
                    index = end
                    continue
                }

                if isIdentifierStart(line[index]) {
                    let end = readIdentifier(in: line, from: index)
                    let word = String(line[index..<end])
                    if keywords.contains(word) {
                        output += #"<span class="tok-keyword">\#(HTMLEscaping.text(word))</span>"#
                    } else {
                        output += HTMLEscaping.text(word)
                    }
                    index = end
                    continue
                }

                output += HTMLEscaping.text(String(line[index]))
                index = line.index(after: index)
            }

            output += "\n"
        }

        return output
    }

    private func renderJSONCode(_ code: String) -> String {
        var output = ""
        var index = code.startIndex
        var expectingKey = true

        while index < code.endIndex {
            let character = code[index]

            if character == "\"" {
                let end = findStringEnd(in: code, from: index)
                var lookahead = end
                while lookahead < code.endIndex, code[lookahead].isWhitespace {
                    lookahead = code.index(after: lookahead)
                }

                let tokenClass = expectingKey && lookahead < code.endIndex && code[lookahead] == ":" ? "tok-key" : "tok-string"
                output += #"<span class="\#(tokenClass)">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                expectingKey = false
                continue
            }

            if character == ":" {
                output += ":"
                expectingKey = false
                index = code.index(after: index)
                continue
            }

            if character == "," || character == "{" {
                output += HTMLEscaping.text(String(character))
                expectingKey = true
                index = code.index(after: index)
                continue
            }

            if character == "}" || character == "[" || character == "]" {
                output += HTMLEscaping.text(String(character))
                index = code.index(after: index)
                continue
            }

            if character.isNumber || character == "-" {
                let end = readJSONNumber(in: code, from: index)
                output += #"<span class="tok-number">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            if let literal = readJSONLiteral(in: code, from: index) {
                output += #"<span class="tok-literal">\#(literal.value)</span>"#
                index = literal.end
                continue
            }

            output += HTMLEscaping.text(String(character))
            index = code.index(after: index)
        }

        return output
    }

    func renderYAMLCode(_ code: String) -> String {
        var output = ""

        for line in code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let firstNonWhitespace = line.firstIndex { !$0.isWhitespace } ?? line.endIndex

            if firstNonWhitespace < line.endIndex, line[firstNonWhitespace] == "#" {
                output += HTMLEscaping.text(String(line[..<firstNonWhitespace]))
                output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(line[firstNonWhitespace...])))</span>"#
                output += "\n"
                continue
            }

            guard let colon = yamlKeyDelimiter(in: line, after: firstNonWhitespace) else {
                output += HTMLEscaping.text(line) + "\n"
                continue
            }

            let leading = String(line[..<firstNonWhitespace])
            let key = String(line[firstNonWhitespace..<colon])
            let valueStart = line.index(after: colon)
            output += HTMLEscaping.text(leading)
            output += #"<span class="tok-key">\#(HTMLEscaping.text(key))</span>:"#
            output += renderYAMLValue(String(line[valueStart...]))
            output += "\n"
        }

        return output
    }

    private func yamlKeyDelimiter(in line: String, after start: String.Index) -> String.Index? {
        var index = start

        while index < line.endIndex {
            let character = line[index]
            if character == ":" {
                let next = line.index(after: index)
                if next == line.endIndex || line[next].isWhitespace {
                    return index
                }
            }
            if character == "#" {
                return nil
            }
            index = line.index(after: index)
        }

        return nil
    }

    private func renderYAMLValue(_ value: String) -> String {
        let leadingEnd = value.firstIndex { !$0.isWhitespace } ?? value.endIndex
        let leading = String(value[..<leadingEnd])
        let rawValue = String(value[leadingEnd...])

        guard !rawValue.isEmpty else {
            return HTMLEscaping.text(value)
        }

        if rawValue.hasPrefix("\"") || rawValue.hasPrefix("'") {
            return HTMLEscaping.text(leading) + #"<span class="tok-string">\#(HTMLEscaping.text(rawValue))</span>"#
        }

        if ["true", "false", "null", "~"].contains(rawValue.lowercased()) {
            return HTMLEscaping.text(leading) + #"<span class="tok-literal">\#(HTMLEscaping.text(rawValue))</span>"#
        }

        if rawValue.allSatisfy({ $0.isNumber || ".-+eE".contains($0) }) {
            return HTMLEscaping.text(leading) + #"<span class="tok-number">\#(HTMLEscaping.text(rawValue))</span>"#
        }

        return HTMLEscaping.text(value)
    }

    private func renderShellCode(_ code: String) -> String {
        let keywords: Set<String> = [
            "case", "do", "done", "elif", "else", "esac", "export", "fi", "for",
            "function", "if", "in", "local", "return", "select", "then", "until", "while"
        ]
        let cliCommands: Set<String> = [
            "swift", "git", "brew", "xcodegen", "xcodebuild", "open", "pluginkit",
            "qlmanage", "killall", "rm", "cd", "mkdir", "cp", "mv", "chmod", "cat",
            "echo", "sudo", "env", "xcode-select"
        ]
        var output = ""

        for line in code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            var index = line.startIndex

            // Skip leading whitespace
            while index < line.endIndex && line[index].isWhitespace {
                output += String(line[index])
                index = line.index(after: index)
            }

            // Check for prompt symbol '$'
            if index < line.endIndex && line[index] == "$" {
                output += #"<span class="tok-comment">$</span>"#
                index = line.index(after: index)

                // Skip whitespace after prompt
                while index < line.endIndex && line[index].isWhitespace {
                    output += String(line[index])
                    index = line.index(after: index)
                }
            }

            var isFirstWord = true

            while index < line.endIndex {
                let remainder = line[index...]
                let character = line[index]

                if character == "#" {
                    output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(remainder)))</span>"#
                    index = line.endIndex
                    continue
                }

                if character == "\"" || character == "'" {
                    let end = findStringEnd(in: line, from: index, quote: character)
                    output += #"<span class="tok-string">\#(HTMLEscaping.text(String(line[index..<end])))</span>"#
                    index = end
                    isFirstWord = false
                    continue
                }

                if isIdentifierStart(character) {
                    let end = readIdentifier(in: line, from: index)
                    let word = String(line[index..<end])
                    if keywords.contains(word) {
                        output += #"<span class="tok-keyword">\#(HTMLEscaping.text(word))</span>"#
                    } else if isFirstWord && cliCommands.contains(word.lowercased()) {
                        output += #"<span class="tok-keyword">\#(HTMLEscaping.text(word))</span>"#
                    } else {
                        output += HTMLEscaping.text(word)
                    }
                    isFirstWord = false
                    index = end
                    continue
                }

                if !character.isWhitespace {
                    isFirstWord = false
                }
                output += HTMLEscaping.text(String(character))
                index = line.index(after: index)
            }

            output += "\n"
        }

        return output
    }

    private func findStringEnd(in text: String, from start: String.Index, quote: Character = "\"") -> String.Index {
        var index = text.index(after: start)
        var escaped = false

        while index < text.endIndex {
            if escaped {
                escaped = false
            } else if text[index] == "\\" {
                escaped = true
            } else if text[index] == quote {
                return text.index(after: index)
            }
            index = text.index(after: index)
        }

        return text.endIndex
    }

    private func isIdentifierStart(_ character: Character) -> Bool {
        character == "_" || character.isLetter
    }

    private func isIdentifierContinuation(_ character: Character) -> Bool {
        character == "_" || character.isLetter || character.isNumber
    }

    private func readIdentifier(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex, isIdentifierContinuation(text[index]) {
            index = text.index(after: index)
        }
        return index
    }

    private func readJSONNumber(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex, text[index].isNumber || ".-+eE".contains(text[index]) {
            index = text.index(after: index)
        }
        return index
    }

    private func readJSONLiteral(in text: String, from start: String.Index) -> (value: String, end: String.Index)? {
        for literal in ["true", "false", "null"] {
            if text[start...].hasPrefix(literal) {
                return (literal, text.index(start, offsetBy: literal.count))
            }
        }
        return nil
    }

    private func renderJavaScriptCode(_ code: String) -> String {
        let keywords: Set<String> = [
            "break", "case", "catch", "class", "const", "continue", "default",
            "delete", "do", "else", "export", "extends", "finally", "for", "function",
            "if", "import", "in", "instanceof", "new", "return", "super", "switch", "this",
            "throw", "try", "typeof", "var", "while", "yield", "let", "static",
            "async", "await", "true", "false", "null", "undefined", "any", "string", "number", "boolean"
        ]
        var output = ""
        var index = code.startIndex

        while index < code.endIndex {
            let remainder = code[index...]

            if remainder.hasPrefix("/*") {
                let end = findMultiLineCommentEnd(in: code, from: index)
                output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            if remainder.hasPrefix("//") {
                let end = findLineEnd(in: code, from: index)
                output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            let char = code[index]
            if char == "\"" || char == "'" || char == "`" {
                let end = findJSStringEnd(in: code, from: index, quote: char)
                output += #"<span class="tok-string">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            if isIdentifierStart(char) {
                let end = readJSIdentifier(in: code, from: index)
                let word = String(code[index..<end])
                if keywords.contains(word) {
                    output += #"<span class="tok-keyword">\#(HTMLEscaping.text(word))</span>"#
                } else {
                    output += HTMLEscaping.text(word)
                }
                index = end
                continue
            }

            if char.isNumber {
                let end = readJSNumber(in: code, from: index)
                output += #"<span class="tok-number">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            output += HTMLEscaping.text(String(char))
            index = code.index(after: index)
        }

        return output
    }

    private func renderPythonCode(_ code: String) -> String {
        let keywords: Set<String> = [
            "False", "None", "True", "and", "as", "assert", "async", "await",
            "break", "class", "continue", "def", "del", "elif", "else",
            "except", "finally", "for", "from", "global", "if", "import",
            "in", "is", "lambda", "nonlocal", "not", "or", "pass", "raise",
            "return", "try", "while", "with", "yield"
        ]
        var output = ""
        var index = code.startIndex

        while index < code.endIndex {
            let remainder = code[index...]

            if remainder.hasPrefix("#") {
                let end = findLineEnd(in: code, from: index)
                output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            if remainder.hasPrefix("\"\"\"") {
                let end = findPythonTripleQuoteEnd(in: code, from: index, quote: "\"\"\"")
                output += #"<span class="tok-string">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }
            if remainder.hasPrefix("'''") {
                let end = findPythonTripleQuoteEnd(in: code, from: index, quote: "'''")
                output += #"<span class="tok-string">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            let char = code[index]
            if char == "\"" || char == "'" {
                let end = findJSStringEnd(in: code, from: index, quote: char)
                output += #"<span class="tok-string">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            if isIdentifierStart(char) {
                let end = readJSIdentifier(in: code, from: index)
                let word = String(code[index..<end])
                if keywords.contains(word) {
                    output += #"<span class="tok-keyword">\#(HTMLEscaping.text(word))</span>"#
                } else {
                    output += HTMLEscaping.text(word)
                }
                index = end
                continue
            }

            if char.isNumber {
                let end = readJSNumber(in: code, from: index)
                output += #"<span class="tok-number">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            output += HTMLEscaping.text(String(char))
            index = code.index(after: index)
        }

        return output
    }

    private func renderHTMLCode(_ code: String) -> String {
        var output = ""
        var index = code.startIndex

        while index < code.endIndex {
            let remainder = code[index...]

            if remainder.hasPrefix("<!--") {
                let end = findHTMLCommentEnd(in: code, from: index)
                output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            if remainder.hasPrefix("<") {
                let tagEnd = findHTMLTagEnd(in: code, from: index)
                let tagContent = String(code[index..<tagEnd])
                output += renderHTMLTag(tagContent)
                index = tagEnd
                continue
            }

            output += HTMLEscaping.text(String(code[index]))
            index = code.index(after: index)
        }

        return output
    }

    private func findMultiLineCommentEnd(in text: String, from start: String.Index) -> String.Index {
        var index = text.index(start, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
        while index < text.endIndex {
            if text[index...].hasPrefix("*/") {
                return text.index(index, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
            }
            index = text.index(after: index)
        }
        return text.endIndex
    }

    private func findLineEnd(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex {
            if text[index] == "\n" {
                return index
            }
            index = text.index(after: index)
        }
        return text.endIndex
    }

    private func findJSStringEnd(in text: String, from start: String.Index, quote: Character) -> String.Index {
        var index = text.index(after: start)
        var escaped = false

        while index < text.endIndex {
            if escaped {
                escaped = false
            } else if text[index] == "\\" {
                escaped = true
            } else if text[index] == quote {
                return text.index(after: index)
            }
            index = text.index(after: index)
        }

        return text.endIndex
    }

    private func readJSIdentifier(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex {
            let char = text[index]
            if isIdentifierContinuation(char) || char == "$" {
                index = text.index(after: index)
            } else {
                break
            }
        }
        return index
    }

    private func readJSNumber(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex {
            let char = text[index]
            if char.isNumber || char == "." || char == "x" || char == "o" || char == "b" || "abcdefABCDEF".contains(char) {
                index = text.index(after: index)
            } else {
                break
            }
        }
        return index
    }

    private func findPythonTripleQuoteEnd(in text: String, from start: String.Index, quote: String) -> String.Index {
        var index = text.index(start, offsetBy: 3, limitedBy: text.endIndex) ?? text.endIndex
        var escaped = false

        while index < text.endIndex {
            if escaped {
                escaped = false
            } else if text[index] == "\\" {
                escaped = true
            } else if text[index...].hasPrefix(quote) {
                return text.index(index, offsetBy: 3, limitedBy: text.endIndex) ?? text.endIndex
            }
            index = text.index(after: index)
        }

        return text.endIndex
    }

    private func findHTMLCommentEnd(in text: String, from start: String.Index) -> String.Index {
        var index = text.index(start, offsetBy: 4, limitedBy: text.endIndex) ?? text.endIndex
        while index < text.endIndex {
            if text[index...].hasPrefix("-->") {
                return text.index(index, offsetBy: 3, limitedBy: text.endIndex) ?? text.endIndex
            }
            index = text.index(after: index)
        }
        return text.endIndex
    }

    private func findHTMLTagEnd(in text: String, from start: String.Index) -> String.Index {
        var index = text.index(after: start)
        var inQuotes = false
        var quoteChar: Character? = nil

        while index < text.endIndex {
            let char = text[index]
            if inQuotes {
                if char == quoteChar {
                    inQuotes = false
                    quoteChar = nil
                }
            } else {
                if char == "\"" || char == "'" {
                    inQuotes = true
                    quoteChar = char
                } else if char == ">" {
                    return text.index(after: index)
                }
            }
            index = text.index(after: index)
        }
        return text.endIndex
    }

    private func renderHTMLTag(_ tag: String) -> String {
        var output = ""
        var index = tag.startIndex

        output += "&lt;"
        index = tag.index(after: index)

        if index < tag.endIndex, tag[index] == "/" {
            output += "/"
            index = tag.index(after: index)
        }

        let nameStart = index
        while index < tag.endIndex {
            let char = tag[index]
            if char.isWhitespace || char == "/" || char == ">" {
                break
            }
            index = tag.index(after: index)
        }
        let tagName = String(tag[nameStart..<index])
        output += #"<span class="tok-keyword">\#(HTMLEscaping.text(tagName))</span>"#

        while index < tag.endIndex {
            let char = tag[index]

            if char == "/" {
                output += "/"
                index = tag.index(after: index)
                continue
            }
            if char == ">" {
                output += "&gt;"
                break
            }
            if char.isWhitespace {
                output += String(char)
                index = tag.index(after: index)
                continue
            }

            if isHTMLIdentifierStart(char) {
                let keyStart = index
                while index < tag.endIndex {
                    let c = tag[index]
                    if c.isWhitespace || c == "=" || c == "/" || c == ">" {
                        break
                    }
                    index = tag.index(after: index)
                }
                let key = String(tag[keyStart..<index])
                output += #"<span class="tok-key">\#(HTMLEscaping.text(key))</span>"#
                continue
            }

            if char == "=" {
                output += "="
                index = tag.index(after: index)

                while index < tag.endIndex, tag[index].isWhitespace {
                    output += String(tag[index])
                    index = tag.index(after: index)
                }

                if index < tag.endIndex {
                    let quote = tag[index]
                    if quote == "\"" || quote == "'" {
                        output += HTMLEscaping.text(String(quote))
                        let valueStart = tag.index(after: index)
                        index = tag.index(after: index)
                        while index < tag.endIndex {
                            if tag[index] == quote {
                                break
                            }
                            index = tag.index(after: index)
                        }
                        let value = String(tag[valueStart..<index])
                        output += #"<span class="tok-string">\#(HTMLEscaping.text(value))</span>"#
                        if index < tag.endIndex, tag[index] == quote {
                            output += HTMLEscaping.text(String(quote))
                            index = tag.index(after: index)
                        }
                    }
                }
                continue
            }

            output += HTMLEscaping.text(String(char))
            index = tag.index(after: index)
        }

        return output
    }

    private func isHTMLIdentifierStart(_ char: Character) -> Bool {
        char.isLetter || char == "_" || char == "-"
    }

    private func renderCSSCode(_ code: String) -> String {
        var output = ""
        var index = code.startIndex
        var inRuleset = false

        while index < code.endIndex {
            let remainder = code[index...]

            if remainder.hasPrefix("/*") {
                let end = findMultiLineCommentEnd(in: code, from: index)
                output += #"<span class="tok-comment">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            let char = code[index]

            if char == "{" {
                inRuleset = true
                output += "{"
                index = code.index(after: index)
                continue
            }
            if char == "}" {
                inRuleset = false
                output += "}"
                index = code.index(after: index)
                continue
            }

            if char == "\"" || char == "'" {
                let end = findJSStringEnd(in: code, from: index, quote: char)
                output += #"<span class="tok-string">\#(HTMLEscaping.text(String(code[index..<end])))</span>"#
                index = end
                continue
            }

            if inRuleset {
                if isCSSIdentifierStart(char) {
                    let keyEnd = readCSSIdentifier(in: code, from: index)
                    var lookahead = keyEnd
                    while lookahead < code.endIndex, code[lookahead].isWhitespace {
                        lookahead = code.index(after: lookahead)
                    }

                    let word = String(code[index..<keyEnd])
                    if lookahead < code.endIndex, code[lookahead] == ":" {
                        output += #"<span class="tok-key">\#(HTMLEscaping.text(word))</span>"#
                    } else {
                        output += HTMLEscaping.text(word)
                    }
                    index = keyEnd
                    continue
                }

                if char.isNumber || char == "-" || char == "." {
                    let numEnd = readCSSValueNumber(in: code, from: index)
                    output += #"<span class="tok-number">\#(HTMLEscaping.text(String(code[index..<numEnd])))</span>"#
                    index = numEnd
                    continue
                }
            } else {
                if char == "." || char == "#" {
                    let selectEnd = readCSSIdentifier(in: code, from: code.index(after: index))
                    let name = String(code[index..<selectEnd])
                    output += #"<span class="tok-keyword">\#(HTMLEscaping.text(name))</span>"#
                    index = selectEnd
                    continue
                }

                if isCSSIdentifierStart(char) {
                    let elemEnd = readCSSIdentifier(in: code, from: index)
                    let word = String(code[index..<elemEnd])
                    let cssElements: Set<String> = ["html", "body", "div", "span", "p", "a", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "table", "tr", "td", "th", "img", "svg", "button", "input", "textarea"]
                    if cssElements.contains(word.lowercased()) {
                        output += #"<span class="tok-keyword">\#(HTMLEscaping.text(word))</span>"#
                    } else {
                        output += HTMLEscaping.text(word)
                    }
                    index = elemEnd
                    continue
                }
            }

            output += HTMLEscaping.text(String(char))
            index = code.index(after: index)
        }

        return output
    }

    private func isCSSIdentifierStart(_ char: Character) -> Bool {
        char.isLetter || char == "_" || char == "-"
    }

    private func readCSSIdentifier(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex {
            let char = text[index]
            if char.isLetter || char.isNumber || char == "_" || char == "-" {
                index = text.index(after: index)
            } else {
                break
            }
        }
        return index
    }

    private func readCSSValueNumber(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex {
            let char = text[index]
            if char.isNumber || char == "." || char == "-" || char == "+" {
                index = text.index(after: index)
            } else {
                break
            }
        }
        while index < text.endIndex {
            let char = text[index]
            if char.isLetter || char == "%" {
                index = text.index(after: index)
            } else {
                break
            }
        }
        return index
    }
}
