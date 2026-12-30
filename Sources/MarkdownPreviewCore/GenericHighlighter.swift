import Foundation

/// Table-driven highlighter for languages that share the usual comment/string/keyword structure.
struct GenericHighlighter {
    var keywords: Set<String>
    var literals: Set<String> = ["true", "false", "null", "nil", "None", "NULL", "nullptr"]
    var lineComments: [String] = ["//"]
    var blockComment: (open: String, close: String)? = ("/*", "*/")
    var quotes: Set<Character> = ["\"", "'"]
    var multilineQuotes: Set<Character> = []
    var ignoresCase = false

    func render(_ code: String) -> String {
        let characters = Array(code)
        var output = ""
        var plain = ""
        var index = 0

        func matches(_ text: String, at position: Int) -> Bool {
            characters[position...].starts(with: text)
        }
        func emit(_ tokenClass: String, to end: Int) {
            output += HTMLEscaping.text(plain)
            plain = ""
            output += #"<span class="\#(tokenClass)">\#(HTMLEscaping.text(String(characters[index..<end])))</span>"#
            index = end
        }

        while index < characters.count {
            let character = characters[index]

            if lineComments.contains(where: { matches($0, at: index) }) {
                emit("tok-comment", to: characters[index...].firstIndex(of: "\n") ?? characters.count)
                continue
            }
            if let blockComment, matches(blockComment.open, at: index) {
                var end = index + blockComment.open.count
                while end < characters.count, !matches(blockComment.close, at: end) {
                    end += 1
                }
                emit("tok-comment", to: min(end + blockComment.close.count, characters.count))
                continue
            }
            if quotes.contains(character) || multilineQuotes.contains(character),
               let end = stringEnd(in: characters, from: index) {
                emit("tok-string", to: end)
                continue
            }
            if character.isNumber {
                var end = index
                while end < characters.count, characters[end].isASCIIAlphanumeric || characters[end] == "." || characters[end] == "_" {
                    end += 1
                }
                emit("tok-number", to: max(end, index + 1))
                continue
            }
            if character.isLetter || character == "_" || character == "@" || character == "#" {
                var end = index + 1
                while end < characters.count, characters[end].isLetter || characters[end].isNumber || characters[end] == "_" {
                    end += 1
                }
                let word = String(characters[index..<end])
                if keywords.contains(ignoresCase ? word.lowercased() : word) {
                    emit("tok-keyword", to: end)
                } else if literals.contains(ignoresCase ? word.lowercased() : word) {
                    emit("tok-literal", to: end)
                } else {
                    plain += word
                    index = end
                }
                continue
            }

            plain.append(character)
            index += 1
        }
        return output + HTMLEscaping.text(plain)
    }

    /// Returns nil when a single-line quote is never closed, e.g. a Rust lifetime or an apostrophe.
    private func stringEnd(in characters: [Character], from start: Int) -> Int? {
        let quote = characters[start]
        let isMultiline = multilineQuotes.contains(quote)
        var index = start + 1
        while index < characters.count {
            if characters[index] == "\\" {
                index += 2
                continue
            }
            if characters[index] == quote {
                return index + 1
            }
            if characters[index] == "\n", !isMultiline {
                return nil
            }
            index += 1
        }
        return isMultiline ? characters.count : nil
    }

    static func renderDiff(_ code: String) -> String {
        code.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let text = HTMLEscaping.text(String(line))
            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff ") || line.hasPrefix("index ") {
                return #"<span class="tok-comment">\#(text)</span>"#
            }
            if line.hasPrefix("@@") { return #"<span class="tok-key">\#(text)</span>"# }
            if line.hasPrefix("+") { return #"<span class="tok-added">\#(text)</span>"# }
            if line.hasPrefix("-") { return #"<span class="tok-removed">\#(text)</span>"# }
            return text
        }.joined(separator: "\n")
    }

    static func language(_ name: String) -> GenericHighlighter? {
        switch name {
        case "go", "golang": return go
        case "rust", "rs": return rust
        case "java": return java
        case "kotlin", "kt", "kts": return kotlin
        case "c", "h", "cpp", "c++", "cc", "hpp", "objc", "objective-c", "arduino": return cFamily
        case "csharp", "cs", "c#": return csharp
        case "php": return php
        case "ruby", "rb": return ruby
        case "sql", "mysql", "postgresql", "sqlite": return sql
        case "dart": return dart
        case "lua": return lua
        case "r": return rLanguage
        case "toml", "ini", "conf", "properties": return config
        case "dockerfile", "docker": return dockerfile
        case "makefile", "make": return makefile
        case "powershell", "ps1", "pwsh": return powershell
        default: return nil
        }
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.split(separator: " ").map(String.init))
    }

    private static let go = GenericHighlighter(
        keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var"),
        multilineQuotes: ["`"]
    )
    private static let rust = GenericHighlighter(
        keywords: words("as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while"),
        quotes: ["\""] // Lifetimes such as 'a would otherwise look like strings.
    )
    private static let java = GenericHighlighter(
        keywords: words("abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for if implements import instanceof int interface long native new package private protected public record return sealed short static super switch synchronized this throw throws transient try var void volatile while @Override")
    )
    private static let kotlin = GenericHighlighter(
        keywords: words("abstract as break by catch class companion const constructor continue data do else enum finally for fun if import in inline interface internal is lateinit object open operator override package private protected public return sealed super suspend this throw try typealias val var when while")
    )
    private static let cFamily = GenericHighlighter(
        keywords: words("auto bool break case catch char class const constexpr continue default delete do double else enum explicit extern float for friend goto if inline int long namespace new noexcept operator override private protected public register return short signed sizeof static struct switch template this throw try typedef typename union unsigned using virtual void volatile while #include #define #ifdef #ifndef #endif #if #else #elif #pragma #import @interface @implementation @end @property")
    )
    private static let csharp = GenericHighlighter(
        keywords: words("abstract as async await base bool break byte case catch char class const continue decimal default delegate do double else enum event explicit extern finally fixed float for foreach get if implicit in int interface internal is lock long namespace new object operator out override params private protected public readonly record ref return sbyte sealed set short static string struct switch this throw try typeof uint ulong using var virtual void volatile where while yield")
    )
    private static let php = GenericHighlighter(
        keywords: words("abstract array as break case catch class clone const continue declare default do echo else elseif extends final finally fn for foreach function global if implements include instanceof interface match namespace new private protected public readonly require require_once return static switch throw trait try use var while yield"),
        lineComments: ["//", "#"]
    )
    private static let ruby = GenericHighlighter(
        keywords: words("alias and begin break case class def do else elsif end ensure for if in module next not or raise redo rescue retry return self super then undef unless until when while yield require attr_accessor attr_reader"),
        lineComments: ["#"], blockComment: ("=begin", "=end")
    )
    private static let sql = GenericHighlighter(
        keywords: words("add all alter and as asc begin between by case check column commit constraint create cross database default delete desc distinct drop else end exists foreign from full group having if in index inner insert into is join key left like limit not offset on or order outer over partition primary references returning right rollback select set table then transaction trigger union unique update using values view when where with int integer bigint varchar text date timestamp boolean decimal serial"),
        literals: ["true", "false", "null"], lineComments: ["--"], quotes: ["\"", "'", "`"], ignoresCase: true
    )
    private static let dart = GenericHighlighter(
        keywords: words("abstract as assert async await break case catch class const continue default do dynamic else enum export extends extension factory final finally for if implements import in is late library mixin new on operator part required rethrow return set static super switch this throw try typedef var void while with yield")
    )
    private static let lua = GenericHighlighter(
        keywords: words("and break do else elseif end for function goto if in local not or repeat return then until while"),
        lineComments: ["--"], blockComment: ("--[[", "]]")
    )
    private static let rLanguage = GenericHighlighter(
        keywords: words("break else for function if in next repeat return while library require"),
        literals: ["TRUE", "FALSE", "NULL", "NA", "NaN", "Inf"], lineComments: ["#"], blockComment: nil
    )
    private static let config = GenericHighlighter(
        keywords: [], lineComments: ["#", ";"], blockComment: nil
    )
    private static let dockerfile = GenericHighlighter(
        keywords: words("FROM AS RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL"),
        lineComments: ["#"], blockComment: nil
    )
    private static let makefile = GenericHighlighter(
        keywords: words("ifeq ifneq ifdef ifndef else endif include define endef export override"),
        lineComments: ["#"], blockComment: nil
    )
    private static let powershell = GenericHighlighter(
        keywords: words("begin break catch class continue do else elseif end exit filter finally for foreach function if in param process return switch throw trap try until using while"),
        lineComments: ["#"], blockComment: ("<#", "#>"), ignoresCase: true
    )
}
