import Foundation

/// Converts the commonly used subset of LaTeX math to MathML, which WebKit lays out natively.
/// Returns nil for anything unsupported so the caller can fall back to showing the source.
enum MathMLRenderer {
    static func render(_ latex: String, display: Bool) -> String? {
        guard latex.utf8.count <= 8_000 else {
            return nil
        }
        var parser = LaTeXParser(latex, display: display)
        guard let body = try? parser.parseDocument() else {
            return nil
        }
        let mode = display ? "block" : "inline"
        return #"<math xmlns="http://www.w3.org/1998/Math/MathML" display="\#(mode)">\#(body)</math>"#
    }
}

private enum LaTeXError: Error {
    case unsupported
}

private enum LaTeXToken: Equatable {
    case command(String)
    case character(Character)
    case space
}

private struct LaTeXParser {
    private struct Atom {
        var html: String
        /// Limits go above and below in display mode (sums, `lim`, …).
        var hasLimits = false
        var isFunction = false
    }

    private let tokens: [LaTeXToken]
    private let display: Bool
    private var position = 0
    private var depth = 0

    init(_ source: String, display: Bool) {
        self.display = display
        var tokens: [LaTeXToken] = []
        let characters = Array(source)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            index += 1
            if character == "\\", index < characters.count {
                var name = String(characters[index])
                index += 1
                if name.first!.isASCII, name.first!.isLetter {
                    while index < characters.count, characters[index].isASCII, characters[index].isLetter {
                        name.append(characters[index])
                        index += 1
                    }
                }
                tokens.append(.command(name))
            } else if character == "%" {
                while index < characters.count, characters[index] != "\n" {
                    index += 1
                }
            } else if character.isWhitespace {
                tokens.append(.space)
            } else {
                tokens.append(.character(character))
            }
        }
        self.tokens = tokens
    }

    // MARK: Structure

    mutating func parseDocument() throws -> String {
        let rows = try parseTableRows { _ in false }
        guard position == tokens.count else {
            throw LaTeXError.unsupported
        }
        if rows.count == 1, rows[0].count == 1 {
            return "<mrow>\(rows[0][0])</mrow>"
        }
        return table(rows, alignment: rows.contains { $0.count > 1 } ? .alternating : .center)
    }

    private var current: LaTeXToken? {
        position < tokens.count ? tokens[position] : nil
    }

    private mutating func skipSpaces() {
        while current == .space {
            position += 1
        }
    }

    private mutating func accept(_ character: Character) -> Bool {
        skipSpaces()
        guard current == .character(character) else {
            return false
        }
        position += 1
        return true
    }

    /// Parses atoms with their scripts until `stop` matches or the current group ends.
    private mutating func parseRow(until stop: (LaTeXToken) -> Bool) throws -> String {
        depth += 1
        defer { depth -= 1 }
        guard depth < 60 else {
            throw LaTeXError.unsupported
        }
        var output = ""
        while true {
            skipSpaces()
            guard let token = current, token != .character("}"), !stop(token) else {
                return output
            }
            output += try parseScripted()
        }
    }

    private mutating func parseScripted() throws -> String {
        var base: Atom
        if current == .character("^") || current == .character("_") {
            base = Atom(html: "<mrow></mrow>")
        } else {
            base = try parseAtom()
        }

        var lower: String?
        var upper: String?
        var primes = ""
        scan: while true {
            skipSpaces()
            switch current {
            case .character("_") where lower == nil:
                position += 1
                lower = try parseArgument()
            case .character("^") where upper == nil:
                position += 1
                upper = try parseArgument()
            case .character("'"):
                position += 1
                primes += "′"
            case .command("limits"):
                position += 1
                base.hasLimits = true
            case .command("nolimits"):
                position += 1
                base.hasLimits = false
            case .character("_"), .character("^"):
                throw LaTeXError.unsupported
            default:
                break scan
            }
        }
        if !primes.isEmpty {
            let mark = "<mo>\(primes)</mo>"
            upper = upper.map { "<mrow>\(mark)\($0)</mrow>" } ?? mark
        }

        let stacked = base.hasLimits && display
        // `\sin x` needs a thin space, `\sin(x)` does not.
        let gap = base.isFunction && needsGap ? Self.space(0.17) : ""
        return script(base, lower: lower, upper: upper, stacked: stacked) + gap
    }

    private var needsGap: Bool {
        switch current {
        case nil, .character("("), .character("["), .character("}"), .character("&"), .character("="), .character(","),
             .command("left"), .command("right"), .command("\\"):
            return false
        default:
            return true
        }
    }

    private func script(_ base: Atom, lower: String?, upper: String?, stacked: Bool) -> String {
        switch (lower, upper) {
        case let (lower?, upper?):
            let tag = stacked ? "munderover" : "msubsup"
            return "<\(tag)>\(base.html)\(lower)\(upper)</\(tag)>"
        case let (lower?, nil):
            let tag = stacked ? "munder" : "msub"
            return "<\(tag)>\(base.html)\(lower)</\(tag)>"
        case let (nil, upper?):
            let tag = stacked ? "mover" : "msup"
            return "<\(tag)>\(base.html)\(upper)</\(tag)>"
        default:
            return base.html
        }
    }

    /// A `{group}` or a single token.
    private mutating func parseArgument() throws -> String {
        skipSpaces()
        if accept("{") {
            let row = try parseRow { _ in false }
            guard accept("}") else {
                throw LaTeXError.unsupported
            }
            return "<mrow>\(row)</mrow>"
        }
        if case .character(let character) = current, character.isNumber {
            position += 1
            return "<mn>\(character)</mn>"
        }
        return try parseAtom().html
    }

    /// Raw text of a `{group}`, used for names and `\text`.
    private mutating func parseRawGroup() throws -> String {
        guard accept("{") else {
            throw LaTeXError.unsupported
        }
        var output = ""
        var level = 0
        while let token = current {
            position += 1
            switch token {
            case .character("{"):
                level += 1
            case .character("}"):
                if level == 0 {
                    return output
                }
                level -= 1
            case .character(let character):
                output.append(character)
            case .space:
                output.append(" ")
            case .command(let name):
                guard name.count == 1, let character = name.first, !character.isLetter else {
                    throw LaTeXError.unsupported
                }
                output.append(character)
            }
        }
        throw LaTeXError.unsupported
    }

    private mutating func parseOptionalGroup() throws -> String? {
        guard accept("[") else {
            return nil
        }
        let row = try parseRow { $0 == .character("]") }
        guard accept("]") else {
            throw LaTeXError.unsupported
        }
        return "<mrow>\(row)</mrow>"
    }

    // MARK: Atoms

    private mutating func parseAtom() throws -> Atom {
        skipSpaces()
        guard let token = current else {
            throw LaTeXError.unsupported
        }
        switch token {
        case .space:
            throw LaTeXError.unsupported
        case .command(let name):
            position += 1
            return try parseCommand(name)
        case .character(let character):
            if character == "{" {
                return Atom(html: try parseArgument())
            }
            position += 1
            return try parseCharacter(character)
        }
    }

    private mutating func parseCharacter(_ character: Character) throws -> Atom {
        if character.isASCII, character.isNumber {
            var number = String(character)
            while case .character(let next) = current, next.isASCII, next.isNumber || next == "." {
                number.append(next)
                position += 1
            }
            return Atom(html: "<mn>\(number)</mn>")
        }
        if character.isCJKRelated {
            var text = String(character)
            while case .character(let next) = current, next.isCJKRelated {
                text.append(next)
                position += 1
            }
            return Atom(html: "<mtext>\(HTMLEscaping.text(text))</mtext>")
        }
        if character.isLetter {
            return Atom(html: "<mi>\(character)</mi>")
        }
        switch character {
        case "-":
            return Atom(html: "<mo>−</mo>")
        case "*":
            return Atom(html: "<mo>∗</mo>")
        case "(", ")", "[", "]", "|", "/":
            return Atom(html: #"<mo stretchy="false">\#(character)</mo>"#)
        case "~":
            return Atom(html: Self.space(0.33))
        case "&", "#", "$", "}", "^", "_", "\\", "'":
            throw LaTeXError.unsupported
        default:
            return Atom(html: "<mo>\(HTMLEscaping.text(String(character)))</mo>")
        }
    }

    private mutating func parseCommand(_ name: String) throws -> Atom {
        if let symbol = LaTeXSymbols.identifiers[name] {
            return Atom(html: "<mi>\(symbol)</mi>")
        }
        if let symbol = LaTeXSymbols.uprightIdentifiers[name] {
            return Atom(html: #"<mi mathvariant="normal">\#(symbol)</mi>"#)
        }
        if let symbol = LaTeXSymbols.operators[name] {
            return Atom(html: "<mo>\(HTMLEscaping.text(symbol))</mo>")
        }
        if let symbol = LaTeXSymbols.largeOperators[name] {
            return Atom(html: #"<mo largeop="\#(display)">\#(symbol)</mo>"#, hasLimits: !name.hasSuffix("int"))
        }
        if let symbol = LaTeXSymbols.delimiters[name] {
            return Atom(html: #"<mo stretchy="false">\#(HTMLEscaping.text(symbol))</mo>"#)
        }
        if let accent = LaTeXSymbols.accents[name] {
            let stretchy = accent.stretchy ? "true" : "false"
            let tag = accent.under ? "munder" : "mover"
            let base = try parseArgument()
            let attribute = accent.under ? "accentunder" : "accent"
            return Atom(
                html: #"<\#(tag) \#(attribute)="true">\#(base)<mo stretchy="\#(stretchy)">\#(accent.symbol)</mo></\#(tag)>"#,
                hasLimits: name.hasSuffix("brace")
            )
        }
        if LaTeXSymbols.functions.contains(name) {
            return Atom(html: Self.function(name), isFunction: true)
        }
        if LaTeXSymbols.limitFunctions.contains(name) {
            return Atom(html: Self.function(name), hasLimits: true, isFunction: true)
        }
        if let width = LaTeXSymbols.spaces[name] {
            return Atom(html: Self.space(width))
        }
        if let variant = LaTeXSymbols.variants[name] {
            return Atom(html: try parseVariant(variant))
        }

        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            return Atom(html: "<mfrac>\(try parseArgument())\(try parseArgument())</mfrac>")
        case "binom", "dbinom", "tbinom":
            let fraction = #"<mfrac linethickness="0">\#(try parseArgument())\#(try parseArgument())</mfrac>"#
            return Atom(html: "<mrow><mo>(</mo>\(fraction)<mo>)</mo></mrow>")
        case "sqrt":
            if let index = try parseOptionalGroup() {
                return Atom(html: "<mroot>\(try parseArgument())\(index)</mroot>")
            }
            return Atom(html: "<msqrt>\(try parseArgument())</msqrt>")
        case "text", "textrm", "textnormal", "mbox":
            return Atom(html: "<mtext>\(Self.text(try parseRawGroup()))</mtext>")
        case "textbf":
            return Atom(html: #"<mtext style="font-weight: bold">\#(Self.text(try parseRawGroup()))</mtext>"#)
        case "textit":
            return Atom(html: #"<mtext style="font-style: italic">\#(Self.text(try parseRawGroup()))</mtext>"#)
        case "operatorname":
            let hasLimits = accept("*")
            return Atom(html: Self.function(try parseRawGroup()), hasLimits: hasLimits, isFunction: true)
        case "boldsymbol", "bm":
            return Atom(html: #"<mrow style="font-weight: bold">\#(try parseArgument())</mrow>"#)
        case "overset", "stackrel":
            let over = try parseArgument()
            return Atom(html: "<mover>\(try parseArgument())\(over)</mover>")
        case "underset":
            let under = try parseArgument()
            return Atom(html: "<munder>\(try parseArgument())\(under)</munder>")
        case "xrightarrow", "xleftarrow":
            let under = try parseOptionalGroup()
            let over = try parseArgument()
            let arrow = #"<mo stretchy="true">\#(name == "xrightarrow" ? "→" : "←")</mo>"#
            return Atom(html: under.map { "<munderover>\(arrow)\($0)\(over)</munderover>" } ?? "<mover>\(arrow)\(over)</mover>")
        case "boxed":
            return Atom(html: #"<mrow style="border: 1px solid; padding: .25em">\#(try parseArgument())</mrow>"#)
        case "not":
            return Atom(html: try parseNegation())
        case "left":
            return Atom(html: try parseFence())
        case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "bigm", "Bigm":
            let size = name.hasPrefix("bigg") ? 2.4 : name.hasPrefix("Bigg") ? 3.0 : name.hasPrefix("Big") ? 1.8 : 1.2
            return Atom(html: #"<mo stretchy="true" minsize="\#(size)em" maxsize="\#(size)em">\#(try parseDelimiter())</mo>"#)
        case "bmod":
            return Atom(html: "<mo>mod</mo>")
        case "pmod":
            return Atom(html: "<mrow><mo>(</mo><mi>mod</mi>\(Self.space(0.33))\(try parseArgument())<mo>)</mo></mrow>")
        case "tag":
            return Atom(html: "\(Self.space(2))<mtext>(\(Self.text(try parseRawGroup())))</mtext>")
        case "label":
            _ = try parseRawGroup()
            return Atom(html: "")
        case "displaystyle", "textstyle", "scriptstyle", "nonumber", "notag":
            return Atom(html: "")
        case "substack":
            guard accept("{") else {
                throw LaTeXError.unsupported
            }
            let rows = try parseTableRows { _ in false }
            guard accept("}") else {
                throw LaTeXError.unsupported
            }
            return Atom(html: table(rows, alignment: .center))
        case "begin":
            return Atom(html: try parseEnvironment())
        default:
            throw LaTeXError.unsupported
        }
    }

    private mutating func parseVariant(_ variant: LaTeXSymbols.Variant) throws -> String {
        let raw: String
        skipSpaces()
        if current == .character("{") {
            let start = position
            if let text = try? parseRawGroup(), text.allSatisfy({ $0.isASCIIAlphanumeric || $0 == " " }) {
                raw = text.filter { $0 != " " }
            } else {
                position = start
                let style = variant == .bold ? #" style="font-weight: bold""# : ""
                return "<mrow\(style)>\(try parseArgument())</mrow>"
            }
        } else if case .character(let character) = current, character.isASCIIAlphanumeric {
            position += 1
            raw = String(character)
        } else {
            throw LaTeXError.unsupported
        }
        let styled = raw.map { variant.apply($0) }.joined()
        return #"<mi mathvariant="normal">\#(styled)</mi>"#
    }

    private mutating func parseNegation() throws -> String {
        skipSpaces()
        let symbol: String
        switch current {
        case .character(let character) where !"{}^_&\\".contains(character):
            symbol = String(character)
        case .command(let name):
            guard let known = LaTeXSymbols.operators[name] else {
                throw LaTeXError.unsupported
            }
            symbol = known
        default:
            throw LaTeXError.unsupported
        }
        position += 1
        let negated = (symbol + "\u{0338}").precomposedStringWithCanonicalMapping
        return "<mo>\(HTMLEscaping.text(negated))</mo>"
    }

    private mutating func parseDelimiter() throws -> String {
        skipSpaces()
        guard let token = current else {
            throw LaTeXError.unsupported
        }
        position += 1
        switch token {
        case .character("."):
            return ""
        case .character("<"):
            return "⟨"
        case .character(">"):
            return "⟩"
        case .character(let character) where "()[]|/".contains(character):
            return String(character)
        case .command(let name):
            if let symbol = LaTeXSymbols.delimiters[name] {
                return HTMLEscaping.text(symbol)
            }
            throw LaTeXError.unsupported
        default:
            throw LaTeXError.unsupported
        }
    }

    private mutating func parseFence() throws -> String {
        let open = try parseDelimiter()
        var body = ""
        while true {
            body += try parseRow { $0 == .command("right") || $0 == .command("middle") }
            guard case .command(let name) = current else {
                throw LaTeXError.unsupported
            }
            position += 1
            let delimiter = try parseDelimiter()
            if name == "middle" {
                body += #"<mo stretchy="true">\#(delimiter)</mo>"#
                continue
            }
            return #"<mrow><mo stretchy="true">\#(open)</mo><mrow>\#(body)</mrow><mo stretchy="true">\#(delimiter)</mo></mrow>"#
        }
    }

    // MARK: Tables

    private enum Alignment {
        case center, left, alternating
        case columns([String])

        func value(for column: Int) -> String {
            switch self {
            case .center: return "center"
            case .left: return "left"
            case .alternating: return column.isMultiple(of: 2) ? "right" : "left"
            case .columns(let values): return column < values.count ? values[column] : "center"
            }
        }
    }

    private mutating func parseEnvironment() throws -> String {
        let name = try parseRawGroup()
        let alignment: Alignment
        var fences = ("", "")
        switch name.hasSuffix("*") ? String(name.dropLast()) : name {
        case "matrix", "smallmatrix", "gather", "gathered", "equation":
            alignment = .center
        case "pmatrix":
            alignment = .center
            fences = ("(", ")")
        case "bmatrix":
            alignment = .center
            fences = ("[", "]")
        case "Bmatrix":
            alignment = .center
            fences = ("{", "}")
        case "vmatrix":
            alignment = .center
            fences = ("|", "|")
        case "Vmatrix":
            alignment = .center
            fences = ("‖", "‖")
        case "cases":
            alignment = .left
            fences = ("{", "")
        case "align", "aligned", "split", "eqnarray":
            alignment = .alternating
        case "array":
            alignment = .columns(try parseRawGroup().compactMap {
                ["l": "left", "c": "center", "r": "right"][$0]
            })
        default:
            throw LaTeXError.unsupported
        }

        let rows = try parseTableRows { $0 == .command("end") }
        guard current == .command("end") else {
            throw LaTeXError.unsupported
        }
        position += 1
        guard try parseRawGroup() == name else {
            throw LaTeXError.unsupported
        }

        let body = table(rows, alignment: alignment)
        if fences.0.isEmpty, fences.1.isEmpty {
            return body
        }
        return #"<mrow><mo stretchy="true">\#(fences.0)</mo>\#(body)<mo stretchy="true">\#(fences.1)</mo></mrow>"#
    }

    private mutating func parseTableRows(until stop: (LaTeXToken) -> Bool) throws -> [[String]] {
        var rows: [[String]] = [[]]
        while true {
            skipSpaces()
            if current == .command("hline") {
                position += 1
                continue
            }
            let cell = try parseRow { $0 == .character("&") || $0 == .command("\\") || stop($0) }
            rows[rows.count - 1].append(cell)
            if current == .character("&") {
                position += 1
            } else if current == .command("\\") {
                position += 1
                if current == .character("[") {
                    while let token = current, token != .character("]") {
                        position += 1
                    }
                    position += 1
                }
                rows.append([])
            } else {
                break
            }
        }
        if rows.count > 1, rows[rows.count - 1].allSatisfy(\.isEmpty) {
            rows.removeLast()
        }
        return rows
    }

    private func table(_ rows: [[String]], alignment: Alignment) -> String {
        let body = rows.map { row in
            let cells = row.enumerated().map { column, cell in
                #"<mtd style="text-align: \#(alignment.value(for: column))">\#(cell)</mtd>"#
            }.joined()
            return "<mtr>\(cells)</mtr>"
        }.joined()
        var attributes = ""
        if case .alternating = alignment {
            attributes = #" class="math-aligned" displaystyle="\#(display)""#
        }
        return "<mtable\(attributes)>\(body)</mtable>"
    }

    // MARK: Helpers

    private static func space(_ width: Double) -> String {
        #"<mspace width="\#(width)em"></mspace>"#
    }

    private static func text(_ value: String) -> String {
        HTMLEscaping.text(value.replacingOccurrences(of: " ", with: "\u{00A0}"))
    }

    private static func function(_ name: String) -> String {
        let label = ["limsup": "lim sup", "liminf": "lim inf"][name] ?? name
        return #"<mi mathvariant="normal">\#(text(label))</mi><mo>&#x2061;</mo>"#.wrappedInRow
    }
}

private extension String {
    var wrappedInRow: String { "<mrow>\(self)</mrow>" }
}

private enum LaTeXSymbols {
    enum Variant {
        case upright, bold, blackboard, script, fraktur, monospace

        func apply(_ character: Character) -> String {
            let exceptions: [Character: String]
            let bases: (upper: UInt32, lower: UInt32, digit: UInt32?)
            switch self {
            case .upright:
                return String(character)
            case .bold:
                (exceptions, bases) = ([:], (0x1D400, 0x1D41A, 0x1D7CE))
            case .blackboard:
                exceptions = ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"]
                bases = (0x1D538, 0x1D552, 0x1D7D8)
            case .script:
                exceptions = [
                    "B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ", "M": "ℳ", "R": "ℛ",
                    "e": "ℯ", "g": "ℊ", "o": "ℴ"
                ]
                bases = (0x1D49C, 0x1D4B6, nil)
            case .fraktur:
                exceptions = ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"]
                bases = (0x1D504, 0x1D51E, nil)
            case .monospace:
                (exceptions, bases) = ([:], (0x1D670, 0x1D68A, 0x1D7F6))
            }
            if let exception = exceptions[character] {
                return exception
            }
            guard let ascii = character.asciiValue else {
                return String(character)
            }
            let value: UInt32?
            switch character {
            case "A"..."Z": value = bases.upper + UInt32(ascii - 65)
            case "a"..."z": value = bases.lower + UInt32(ascii - 97)
            case "0"..."9": value = bases.digit.map { $0 + UInt32(ascii - 48) }
            default: value = nil
            }
            return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(character)
        }
    }

    static let variants: [String: Variant] = [
        "mathrm": .upright, "mathsf": .upright, "mathit": .upright, "mathbf": .bold, "mathbb": .blackboard,
        "mathcal": .script, "mathscr": .script, "mathfrak": .fraktur, "mathtt": .monospace
    ]

    static let identifiers: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ",
        "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ",
        "nu": "ν", "xi": "ξ", "omicron": "ο", "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ",
        "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ",
        "psi": "ψ", "omega": "ω", "ell": "ℓ", "imath": "ı", "jmath": "ȷ"
    ]

    static let uprightIdentifiers: [String: String] = [
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ",
        "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω", "infty": "∞", "partial": "∂", "nabla": "∇",
        "hbar": "ℏ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "emptyset": "∅", "varnothing": "∅", "angle": "∠",
        "triangle": "△", "square": "□", "degree": "°", "top": "⊤", "bot": "⊥", "wp": "℘", "prime": "′",
        "%": "%", "$": "$", "#": "#", "&": "&amp;", "_": "_", "ldots": "…", "dots": "…", "cdots": "⋯",
        "vdots": "⋮", "ddots": "⋱", "dotsc": "…", "dotsb": "⋯", "checkmark": "✓", "star": "⋆"
    ]

    static let operators: [String: String] = [
        "times": "×", "div": "÷", "cdot": "⋅", "pm": "±", "mp": "∓", "ast": "∗", "circ": "∘", "bullet": "∙",
        "oplus": "⊕", "ominus": "⊖", "otimes": "⊗", "odot": "⊙", "wedge": "∧", "land": "∧", "vee": "∨",
        "lor": "∨", "cap": "∩", "cup": "∪", "setminus": "∖", "neg": "¬", "lnot": "¬", "dagger": "†",
        "le": "≤", "leq": "≤", "leqslant": "⩽", "ge": "≥", "geq": "≥", "geqslant": "⩾", "ne": "≠", "neq": "≠",
        "ll": "≪", "gg": "≫", "approx": "≈", "sim": "∼", "simeq": "≃", "cong": "≅", "equiv": "≡",
        "propto": "∝", "prec": "≺", "succ": "≻", "preceq": "⪯", "succeq": "⪰", "doteq": "≐",
        "triangleq": "≜", "coloneqq": "≔", "lt": "<", "gt": ">",
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇",
        "subsetneq": "⊊", "forall": "∀", "exists": "∃", "nexists": "∄", "therefore": "∴", "because": "∵",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←", "leftrightarrow": "↔", "uparrow": "↑",
        "downarrow": "↓", "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "iff": "⟺",
        "implies": "⟹", "impliedby": "⟸", "longrightarrow": "⟶", "longleftarrow": "⟵", "Longrightarrow": "⟹",
        "mapsto": "↦", "hookrightarrow": "↪", "rightharpoonup": "⇀", "rightleftharpoons": "⇌",
        "nearrow": "↗", "searrow": "↘", "mid": "∣", "nmid": "∤", "parallel": "∥", "perp": "⟂",
        "vdash": "⊢", "models": "⊨", "colon": ":", "asymp": "≍"
    ]

    static let largeOperators: [String: String] = [
        "sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂", "bigvee": "⋁", "bigwedge": "⋀"
    ]

    static let delimiters: [String: String] = [
        "{": "{", "}": "}", "lbrace": "{", "rbrace": "}", "|": "‖", "langle": "⟨", "rangle": "⟩",
        "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉", "vert": "|", "lvert": "|", "rvert": "|",
        "Vert": "‖", "lVert": "‖", "rVert": "‖", "lbrack": "[", "rbrack": "]", "backslash": "\\"
    ]

    static let accents: [String: (symbol: String, stretchy: Bool, under: Bool)] = [
        "hat": ("^", false, false), "widehat": ("^", true, false), "bar": ("¯", false, false),
        "overline": ("¯", true, false), "vec": ("→", false, false), "tilde": ("~", false, false),
        "widetilde": ("~", true, false), "dot": ("˙", false, false), "ddot": ("¨", false, false),
        "check": ("ˇ", false, false), "breve": ("˘", false, false), "overrightarrow": ("→", true, false),
        "overbrace": ("⏞", true, false), "underline": ("_", true, true), "underbrace": ("⏟", true, true)
    ]

    static let functions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "coth",
        "log", "ln", "lg", "exp", "dim", "ker", "deg", "arg", "hom"
    ]

    static let limitFunctions: Set<String> = [
        "lim", "limsup", "liminf", "max", "min", "sup", "inf", "det", "gcd", "Pr", "argmax", "argmin"
    ]

    static let spaces: [String: Double] = [
        ",": 0.17, ":": 0.22, ">": 0.22, ";": 0.28, "!": -0.17, " ": 0.33, "quad": 1, "qquad": 2,
        "thinspace": 0.17, "enspace": 0.5
    ]
}
