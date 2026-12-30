import Foundation
import Markdown

public struct MarkdownRenderer: MarkdownRendering {
    public init() {}

    public func render(_ request: RenderRequest) throws -> RenderResult {
        guard !request.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PreviewRenderError.emptyDocument
        }

        guard request.markdown.utf8.count <= request.maxInputBytes else {
            throw PreviewRenderError.fileTooLarge
        }

        let renderer = SwiftMarkdownHTMLRenderer(
            sourceFileURL: request.sourceFileURL,
            language: request.language,
            embedsLocalImages: request.embedsLocalImages,
            showsCopyButtons: request.showsCopyButtons
        )
        let parsed = renderer.render(markdown: request.markdown)
        return RenderResult(
            html: PreviewHTMLTemplate.document(body: parsed.html, language: request.language),
            warnings: parsed.warnings,
            attachments: parsed.attachments,
            codeBlocks: parsed.codeBlocks
        )
    }
}

private struct ParsedMarkdown {
    let html: String
    let warnings: [RenderWarning]
    let attachments: [ImageAttachment]
    let codeBlocks: [String]
}

private class SwiftMarkdownHTMLRenderer: MarkupVisitor {
    typealias Result = String

    private let resourceResolver: ResourceResolver
    private var warnings: [RenderWarning] = []
    private var footnoteDefinitions: [String: String] = [:]
    private var footnoteOrder: [String] = []
    private var footnoteReferenceCounts: [String: Int] = [:]
    private var inTableHead = false
    private var tableColumnAlignments: [Table.ColumnAlignment?] = []
    private var currentTableColumn = 0
    private var preprocessor = MarkdownPreprocessor()
    private var headingSlugCounts: [String: Int] = [:]
    private var openHTMLTags: [String] = []
    private var htmlScopeBase = 0

    private let strings: PreviewStrings
    private let embedsLocalImages: Bool
    private let showsCopyButtons: Bool
    private var codeBlocks: [String] = []
    private let highlighter = CodeHighlighter()
    private var imageEmbedder = ImageEmbedder()

    init(sourceFileURL: URL, language: PreviewLanguage, embedsLocalImages: Bool, showsCopyButtons: Bool) {
        self.showsCopyButtons = showsCopyButtons
        strings = PreviewStrings(language: language)
        self.embedsLocalImages = embedsLocalImages
        resourceResolver = ResourceResolver(sourceFileURL: sourceFileURL)
    }

    func render(markdown: String) -> ParsedMarkdown {
        let frontMatter = extractFrontMatter(from: MarkdownPreprocessor.normalizeInput(markdown))
        let extracted = extractFootnotes(from: frontMatter.markdown)
        footnoteDefinitions = extracted.definitions
        footnoteOrder = []
        footnoteReferenceCounts = [:]

        let document = parse(extracted.markdown)
        let plainTextContent = plainText(for: document)
        let stats = calculateStats(for: plainTextContent)
        let readingMetaHTML = generateReadingMetaHTML(words: stats.words)

        let html = renderFrontMatter(frontMatter.yaml) + readingMetaHTML + visit(document) + renderFootnotes()
        return ParsedMarkdown(html: InlineMarker.strip(html), warnings: warnings, attachments: imageEmbedder.attachments, codeBlocks: codeBlocks)
    }

    private func parse(_ markdown: String) -> Document {
        Document(parsing: preprocessor.process(markdown), options: MarkdownPreprocessor.parseOptions)
    }

    func visit(_ markup: Markup) -> String {
        if let document = markup as? Document {
            return visitDocument(document)
        } else if let heading = markup as? Heading {
            return visitHeading(heading)
        } else if let paragraph = markup as? Paragraph {
            return visitParagraph(paragraph)
        } else if let blockQuote = markup as? BlockQuote {
            return visitBlockQuote(blockQuote)
        } else if let codeBlock = markup as? CodeBlock {
            return visitCodeBlock(codeBlock)
        } else if let thematicBreak = markup as? ThematicBreak {
            return visitThematicBreak(thematicBreak)
        } else if let htmlBlock = markup as? HTMLBlock {
            return visitHTMLBlock(htmlBlock)
        } else if let inlineHTML = markup as? InlineHTML {
            return visitInlineHTML(inlineHTML)
        } else if let unorderedList = markup as? UnorderedList {
            return visitUnorderedList(unorderedList)
        } else if let orderedList = markup as? OrderedList {
            return visitOrderedList(orderedList)
        } else if let listItem = markup as? ListItem {
            return visitListItem(listItem)
        } else if let table = markup as? Table {
            return visitTable(table)
        } else if let tableHead = markup as? Table.Head {
            return visitTableHead(tableHead)
        } else if let tableBody = markup as? Table.Body {
            return visitTableBody(tableBody)
        } else if let tableRow = markup as? Table.Row {
            return visitTableRow(tableRow)
        } else if let tableCell = markup as? Table.Cell {
            return visitTableCell(tableCell)
        } else if let strong = markup as? Strong {
            return visitStrong(strong)
        } else if let emphasis = markup as? Emphasis {
            return visitEmphasis(emphasis)
        } else if let strikethrough = markup as? Strikethrough {
            return visitStrikethrough(strikethrough)
        } else if let inlineCode = markup as? InlineCode {
            return visitInlineCode(inlineCode)
        } else if let text = markup as? Text {
            return visitText(text)
        } else if let softBreak = markup as? SoftBreak {
            return visitSoftBreak(softBreak)
        } else if let lineBreak = markup as? LineBreak {
            return visitLineBreak(lineBreak)
        } else if let link = markup as? Link {
            return visitLink(link)
        } else if let image = markup as? Image {
            return visitImage(image)
        } else if let symbolLink = markup as? SymbolLink {
            return visitSymbolLink(symbolLink)
        } else if let inlineAttributes = markup as? InlineAttributes {
            return visitInlineAttributes(inlineAttributes)
        } else {
            return defaultVisit(markup)
        }
    }

    func defaultVisit(_ markup: Markup) -> String {
        renderChildren(of: markup)
    }

    func visitDocument(_ document: Document) -> String {
        renderScopedChildren(of: document)
    }

    func visitHeading(_ heading: Heading) -> String {
        let id = headingID(plainText(for: heading))
        return #"<h\#(heading.level) id="\#(HTMLEscaping.attribute(id))">\#(renderScopedChildren(of: heading))</h\#(heading.level)>"#
    }

    /// Matches GitHub's anchors so hand-written tables of contents work.
    private func headingID(_ title: String) -> String {
        var slug = ""
        for scalar in title.lowercased().unicodeScalars {
            if scalar.properties.isAlphabetic || CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                slug.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "\n" {
                slug += "-"
            }
        }
        if slug.isEmpty {
            slug = "section"
        }
        let count = headingSlugCounts[slug, default: 0]
        headingSlugCounts[slug] = count + 1
        return count == 0 ? slug : "\(slug)-\(count)"
    }

    func visitParagraph(_ paragraph: Paragraph) -> String {
        if let mathBlock = renderMathBlock(paragraph) {
            return mathBlock
        }

        if let imageFigure = renderStandaloneImage(paragraph) {
            return imageFigure
        }

        if let definitionList = renderDefinitionList(paragraph) {
            return definitionList
        }

        return "<p>\(renderScopedChildren(of: paragraph))</p>"
    }

    func visitBlockQuote(_ blockQuote: BlockQuote) -> String {
        if let callout = renderCallout(blockQuote) {
            return callout
        }

        return "<blockquote>\(renderScopedChildren(of: blockQuote))</blockquote>"
    }

    func visitCodeBlock(_ codeBlock: CodeBlock) -> String {
        let language = codeBlock.language?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Info strings may carry extras: ```js {1,3} or ```js:file.js
        let codeLanguage = language?.lowercased().split { " {:,".contains($0) }.first.map(String.init)
        let normalizedLanguage = codeLanguage
        let figureClass = normalizedLanguage == "mermaid" ? "code-block code-block-mermaid" : "code-block"
        let classAttribute = language.flatMap { $0.isEmpty ? nil : $0 }.map {
            #" class="language-\#(HTMLEscaping.attribute($0))""#
        } ?? ""
        let label = language.flatMap { $0.isEmpty ? nil : $0 }.map {
            "<figcaption>\(HTMLEscaping.text($0))</figcaption>"
        } ?? ""
        let note = normalizedLanguage == "mermaid"
            ? #"<div class="code-note">\#(strings.mermaidNote)</div>"#
            : ""
        let codeHTML = highlighter.render(codeBlock.code, language: codeLanguage)
        var copyButton = ""
        if showsCopyButtons {
            copyButton = #"<a class="copy-button" href="\#(PreviewScheme.copy):\#(codeBlocks.count)">\#(strings.copy)</a>"#
            codeBlocks.append(codeBlock.code)
        }
        return #"<figure class="\#(figureClass)">\#(copyButton)\#(label)\#(note)<pre><code\#(classAttribute)>\#(codeHTML)</code></pre></figure>"#
    }

    func visitThematicBreak(_ thematicBreak: ThematicBreak) -> String {
        "<hr>"
    }

    func visitHTMLBlock(_ html: HTMLBlock) -> String {
        renderRawHTML(html.rawHTML)
    }

    func visitInlineHTML(_ inlineHTML: InlineHTML) -> String {
        renderRawHTML(inlineHTML.rawHTML)
    }

    private func renderRawHTML(_ html: String) -> String {
        var output = ""
        for token in HTMLSanitizer.tokenize(html) {
            switch token {
            case .text(let text):
                output += HTMLSanitizer.text(text)
            case .removed:
                addWarning(.rawHTMLRemoved)
            case .open(let name, let attributes):
                guard HTMLSanitizer.isAllowed(name) else {
                    addWarning(.rawHTMLRemoved)
                    continue
                }
                output += renderOpenTag(name, attributes: attributes)
                if !HTMLSanitizer.voidTags.contains(name) {
                    openHTMLTags.append(name)
                }
            case .close(let name):
                guard let position = openHTMLTags.lastIndex(of: name), position >= htmlScopeBase else {
                    continue
                }
                output += closeHTMLTags(downTo: position)
            }
        }
        return output
    }

    private func renderOpenTag(_ name: String, attributes: [String: String]) -> String {
        if name == "img" {
            return renderImage(
                source: attributes["src"] ?? "",
                alt: attributes["alt"] ?? "",
                title: attributes["title"],
                size: ["width", "height"].compactMap { key in
                    attributes[key].flatMap { Int($0.replacingOccurrences(of: "px", with: "")) }
                        .flatMap { (1...4_000).contains($0) ? #" \#(key)="\#($0)""# : nil }
                }.joined()
            ).html
        }
        var link = ""
        if name == "a", let href = attributes["href"] {
            let info = safeLink(href)
            link = #" class="\#(info.kind)" href="\#(HTMLEscaping.attribute(info.destination))""#
        }
        return "<\(name)\(link)\(HTMLSanitizer.safeAttributes(attributes, tag: name))>"
    }

    private func closeHTMLTags(downTo count: Int) -> String {
        var output = ""
        while openHTMLTags.count > count {
            output += "</\(openHTMLTags.removeLast())>"
        }
        return output
    }

    /// Raw HTML opened inside a block may not leak out of it.
    private func htmlScope(_ body: () -> String) -> String {
        let previousBase = htmlScopeBase
        htmlScopeBase = openHTMLTags.count
        let html = body()
        let closing = closeHTMLTags(downTo: htmlScopeBase)
        htmlScopeBase = previousBase
        return html + closing
    }

    private func renderScopedChildren(of markup: Markup) -> String {
        htmlScope { renderChildren(of: markup) }
    }

    func visitUnorderedList(_ unorderedList: UnorderedList) -> String {
        "<ul>\(renderChildren(of: unorderedList))</ul>"
    }

    func visitOrderedList(_ orderedList: OrderedList) -> String {
        let startAttribute = orderedList.startIndex == 1 ? "" : #" start="\#(orderedList.startIndex)""#
        return "<ol\(startAttribute)>\(renderChildren(of: orderedList))</ol>"
    }

    func visitListItem(_ listItem: ListItem) -> String {
        switch listItem.checkbox {
        case .checked:
            return renderTaskListItem(listItem, inputHTML: #"<input type="checkbox" checked disabled>"#)
        case .unchecked:
            return renderTaskListItem(listItem, inputHTML: #"<input type="checkbox" disabled>"#)
        case nil:
            return "<li>\(renderScopedChildren(of: listItem))</li>"
        }
    }

    func visitTable(_ table: Table) -> String {
        let previousAlignments = tableColumnAlignments
        tableColumnAlignments = table.columnAlignments
        let html = "<table>\(renderChildren(of: table))</table>"
        tableColumnAlignments = previousAlignments
        return html
    }

    func visitTableHead(_ tableHead: Table.Head) -> String {
        let wasInTableHead = inTableHead
        let previousColumn = currentTableColumn
        inTableHead = true
        currentTableColumn = 0
        let html = "<thead><tr>\(renderChildren(of: tableHead))</tr></thead>"
        inTableHead = wasInTableHead
        currentTableColumn = previousColumn
        return html
    }

    func visitTableBody(_ tableBody: Table.Body) -> String {
        guard !tableBody.isEmpty else {
            return ""
        }
        return "<tbody>\(renderChildren(of: tableBody))</tbody>"
    }

    func visitTableRow(_ tableRow: Table.Row) -> String {
        currentTableColumn = 0
        return "<tr>\(renderChildren(of: tableRow))</tr>"
    }

    func visitTableCell(_ tableCell: Table.Cell) -> String {
        guard tableCell.colspan > 0, tableCell.rowspan > 0 else {
            return ""
        }

        let tag = inTableHead ? "th" : "td"
        let alignment = currentTableColumn < tableColumnAlignments.count
            ? tableColumnAlignments[currentTableColumn]
            : nil
        currentTableColumn += 1

        var attributes = ""
        if let alignment {
            attributes += #" align="\#(alignment.htmlValue)""#
        }
        if tableCell.rowspan > 1 {
            attributes += #" rowspan="\#(tableCell.rowspan)""#
        }
        if tableCell.colspan > 1 {
            attributes += #" colspan="\#(tableCell.colspan)""#
        }

        return "<\(tag)\(attributes)>\(renderScopedChildren(of: tableCell))</\(tag)>"
    }

    func visitStrong(_ strong: Strong) -> String {
        "<strong>\(renderChildren(of: strong))</strong>"
    }

    func visitEmphasis(_ emphasis: Emphasis) -> String {
        "<em>\(renderChildren(of: emphasis))</em>"
    }

    func visitStrikethrough(_ strikethrough: Strikethrough) -> String {
        "<del>\(renderChildren(of: strikethrough))</del>"
    }

    func visitInlineCode(_ inlineCode: InlineCode) -> String {
        "<code>\(HTMLEscaping.text(inlineCode.code))</code>"
    }

    func visitText(_ text: Text) -> String {
        renderText(text.string)
    }

    func visitSoftBreak(_ softBreak: SoftBreak) -> String {
        "\n"
    }

    func visitLineBreak(_ lineBreak: LineBreak) -> String {
        "<br>"
    }

    func visitLink(_ link: Link) -> String {
        let linkInfo = safeLink(link.destination ?? "")
        let title = linkInfo.kind == "link-unsafe" ? #" title="\#(strings.blockedLink)""# : ""
        return #"<a class="\#(linkInfo.kind)" href="\#(HTMLEscaping.attribute(linkInfo.destination))"\#(title)>\#(renderChildren(of: link))</a>"#
    }

    func visitImage(_ image: Image) -> String {
        renderImage(image).html
    }

    private func renderImage(_ image: Image) -> (html: String, kind: String, caption: String?) {
        renderImage(source: image.source ?? "", alt: plainText(for: image), title: image.title)
    }

    private func renderImage(source rawPath: String, alt: String, title: String?, size: String = "") -> (html: String, kind: String, caption: String?) {
        let caption = title ?? (alt.isEmpty ? nil : alt)
        let displayPath = rawPath.removingPercentEncoding ?? rawPath
        switch resourceResolver.resolveImage(rawPath) {
        case .local(let url):
            if embedsLocalImages, let id = imageEmbedder.embed(url) {
                let html = #"<img class="markdown-image" src="\#(PreviewScheme.imageURL(id))" alt="\#(HTMLEscaping.attribute(alt))"\#(size)>"#
                return (html, "image-local", caption)
            }
            let html = #"<span class="image-placeholder image-local"><svg class="placeholder-icon" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"></rect><circle cx="8.5" cy="8.5" r="1.5"></circle><polyline points="21 15 16 10 5 21"></polyline></svg><span class="placeholder-text">\#(HTMLEscaping.text(strings.localImage(displayPath)))</span></span>"#
            return (html, "image-local", caption)
        case .missing(let path):
            addWarning(.missingLocalImage(path))
            let html = #"<span class="image-placeholder image-missing"><svg class="placeholder-icon" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"></circle><line x1="15" y1="9" x2="9" y2="15"></line><line x1="9" y1="9" x2="15" y2="15"></line></svg><span class="placeholder-text">\#(HTMLEscaping.text(strings.missingImage(path)))</span></span>"#
            return (html, "image-missing", nil)
        case .blockedRemote(let path):
            addWarning(.blockedRemoteResource(path))
            let html = #"<span class="image-placeholder image-blocked"><svg class="placeholder-icon" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"></rect><line x1="9" y1="9" x2="15" y2="15"></line><line x1="15" y1="9" x2="9" y2="15"></line></svg><span class="placeholder-text">\#(strings.blockedImage)</span></span>"#
            return (html, "image-blocked", nil)
        }
    }

    func visitSymbolLink(_ symbolLink: SymbolLink) -> String {
        symbolLink.destination.map { "<code>\(HTMLEscaping.text($0))</code>" } ?? ""
    }

    func visitInlineAttributes(_ attributes: InlineAttributes) -> String {
        renderChildren(of: attributes)
    }

    private func renderChildren(of markup: Markup) -> String {
        var result = ""
        for child in markup.children {
            result += visit(child)
        }
        return result
    }

    private func renderStandaloneImage(_ paragraph: Paragraph) -> String? {
        let children = Array(paragraph.children)
        guard children.count == 1, let image = children.first as? Image else {
            return nil
        }

        let rendered = renderImage(image)
        let caption = rendered.caption.map { "<figcaption>\(HTMLEscaping.text($0))</figcaption>" } ?? ""
        return #"<figure class="image-figure \#(rendered.kind)">\#(rendered.html)\#(caption)</figure>"#
    }

    private func renderTaskListItem(_ listItem: ListItem, inputHTML: String) -> String {
        var children = Array(listItem.children)
        let firstLineHTML: String

        if let firstParagraph = children.first as? Paragraph {
            firstLineHTML = renderScopedChildren(of: firstParagraph)
            children.removeFirst()
        } else if let firstChild = children.first {
            firstLineHTML = visit(firstChild)
            children.removeFirst()
        } else {
            firstLineHTML = ""
        }

        let restHTML = htmlScope { children.map { visit($0) }.joined() }
        return #"<li class="task-list-item"><label>\#(inputHTML) <span>\#(firstLineHTML)</span></label>\#(restHTML)</li>"#
    }

    private func renderCallout(_ blockQuote: BlockQuote) -> String? {
        guard let firstParagraph = blockQuote.child(at: 0) as? Paragraph else {
            return nil
        }

        // The marker may arrive as several text nodes, so join them until the first other element.
        let children = Array(firstParagraph.children)
        let leadingText = children.prefix { $0 is Text }
        let marker = leadingText.map { ($0 as? Text)?.string ?? "" }.joined()
        guard marker.hasPrefix("[!"), let markerEnd = marker.firstIndex(of: "]") else {
            return nil
        }

        let rawKind = marker[marker.index(marker.startIndex, offsetBy: 2)..<markerEnd].lowercased()
        guard !rawKind.isEmpty, rawKind.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
            return nil
        }

        let title = rawKind.split(separator: "-")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")

        var bodyParts: [String] = []
        var remainder = marker[marker.index(after: markerEnd)...]
        if let fold = remainder.first, fold == "-" || fold == "+" {
            remainder = remainder.dropFirst()
        }
        let firstLine = htmlScope {
            renderText(String(remainder)) + children.dropFirst(leadingText.count).map { visit($0) }.joined()
        }.trimmingCharacters(in: .whitespacesAndNewlines)
        if !firstLine.isEmpty {
            bodyParts.append("<p>\(firstLine)</p>")
        }
        bodyParts.append(htmlScope { blockQuote.children.dropFirst().map { visit($0) }.joined() })

        return #"<blockquote class="callout callout-\#(HTMLEscaping.attribute(String(rawKind)))"><p><strong>\#(HTMLEscaping.text(title))</strong></p>\#(bodyParts.joined())</blockquote>"#
    }

    private func plainText(for markup: Markup) -> String {
        if let text = markup as? Text {
            return resolveMarkers(text.string)
        }
        if let inlineCode = markup as? InlineCode {
            return inlineCode.code
        }
        if markup is InlineHTML || markup is HTMLBlock {
            return ""
        }
        if markup is SoftBreak || markup is LineBreak {
            return "\n"
        }
        return markup.children.map { plainText(for: $0) }.joined()
    }

    /// Restores formulas and removes markers for contexts that need plain text.
    private func resolveMarkers(_ text: String) -> String {
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            if let math = parseMath(text, start: index) {
                output += math.fragment.source
                index = math.end
                continue
            }
            output.append(text[index])
            index = text.index(after: index)
        }
        return InlineMarker.strip(output)
    }

    private func parseMath(_ text: String, start: String.Index) -> (fragment: MathFragment, end: String.Index)? {
        guard text[start] == InlineMarker.mathOpen,
              let close = text[start...].firstIndex(of: InlineMarker.mathClose),
              let id = Int(text[text.index(after: start)..<close]),
              preprocessor.mathFragments.indices.contains(id) else {
            return nil
        }
        return (preprocessor.mathFragments[id], text.index(after: close))
    }

    private func calculateStats(for text: String) -> (characters: Int, words: Int) {
        var cjkCount = 0
        var englishWordCount = 0
        
        let words = text.components(separatedBy: CharacterSet.whitespacesAndNewlines)
        for word in words {
            if word.isEmpty { continue }
            
            var hasCJK = false
            var localCJKCount = 0
            for char in word {
                if let scalar = char.unicodeScalars.first,
                   (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) ||
                   (scalar.value >= 0x3400 && scalar.value <= 0x4DBF) ||
                   (scalar.value >= 0x3040 && scalar.value <= 0x309F) ||
                   (scalar.value >= 0x30A0 && scalar.value <= 0x30FF) ||
                   (scalar.value >= 0xAC00 && scalar.value <= 0xD7AF)
                {
                    hasCJK = true
                    localCJKCount += 1
                }
            }
            
            if hasCJK {
                cjkCount += localCJKCount
                let nonCJKString = word.filter { char in
                    guard let scalar = char.unicodeScalars.first else { return false }
                    let isCJK = (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) ||
                                (scalar.value >= 0x3400 && scalar.value <= 0x4DBF) ||
                                (scalar.value >= 0x3040 && scalar.value <= 0x309F) ||
                                (scalar.value >= 0x30A0 && scalar.value <= 0x30FF) ||
                                (scalar.value >= 0xAC00 && scalar.value <= 0xD7AF)
                    return !isCJK
                }
                let cleaned = nonCJKString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                if !cleaned.isEmpty {
                    englishWordCount += 1
                }
            } else {
                let cleaned = word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                if !cleaned.isEmpty {
                    englishWordCount += 1
                }
            }
        }
        
        let totalWords = cjkCount + englishWordCount
        return (characters: text.count, words: totalWords)
    }

    private func generateReadingMetaHTML(words: Int) -> String {
        guard words > 0 else { return "" }
        let minutes = Int(ceil(Double(words) / 300.0))
        let wordsString = formatNumber(words)
        let copyAllButton = showsCopyButtons
            ? #"<a class="copy-button" href="\#(PreviewScheme.copy):\#(PreviewScheme.copyAllTarget)">\#(strings.copyAll)</a>"#
            : ""
        
        return """
        <div class="reading-meta">
          <span class="meta-item">
            <svg class="meta-icon" viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20h9"></path><path d="M16.5 3.5a2.121 2.121 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5z"></path></svg>
            \(strings.wordCount(wordsString))
          </span>
          <span class="meta-item">
            <svg class="meta-icon" viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"></circle><polyline points="12 6 12 12 16 14"></polyline></svg>
            \(strings.readingTime(minutes))
          </span>\(copyAllButton)
        </div>
        """
    }

    private func formatNumber(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }

    private func renderText(_ text: String) -> String {
        var output = ""
        var plain = ""
        var index = text.startIndex

        func append(_ html: String, until end: String.Index) {
            output += HTMLEscaping.text(plain) + html
            plain = ""
            index = end
        }

        while index < text.endIndex {
            let character = text[index]
            switch character {
            case InlineMarker.highlightOpen:
                append("<mark>", until: text.index(after: index))
                continue
            case InlineMarker.highlightClose:
                append("</mark>", until: text.index(after: index))
                continue
            case InlineMarker.mathOpen:
                if let math = parseMath(text, start: index) {
                    append(renderInlineMath(math.fragment), until: math.end)
                    continue
                }
            case "h", "m", "w":
                if let link = AutoLink.parse(text, start: index) {
                    append(renderAutoLink(label: link.label, destination: link.destination), until: link.end)
                    continue
                }
            case "[":
                if let footnote = parseFootnoteReference(text, start: index) {
                    append(renderFootnoteReference(footnote.id), until: footnote.end)
                    continue
                }
            case "^":
                if let superscript = parseDelimitedInline(text, start: index, delimiter: "^") {
                    append("<sup>\(HTMLEscaping.text(superscript.source))</sup>", until: superscript.end)
                    continue
                }
            case "~":
                if let subscriptText = parseBracketedSubscript(text, start: index) {
                    append("<sub>\(HTMLEscaping.text(subscriptText.source))</sub>", until: subscriptText.end)
                    continue
                }
            default:
                break
            }

            plain.append(character)
            index = text.index(after: index)
        }

        return output + HTMLEscaping.text(plain)
    }

    private func renderDefinitionList(_ paragraph: Paragraph) -> String? {
        var lines: [[Markup]] = [[]]
        for child in paragraph.children {
            if child is SoftBreak {
                lines.append([])
            } else {
                lines[lines.count - 1].append(child)
            }
        }
        guard lines.count >= 2 else {
            return nil
        }

        let isDefinition = lines.map { line in
            (line.first as? Text)?.string.hasPrefix(":") ?? false
        }
        // Every term needs at least one definition, otherwise this is an ordinary paragraph.
        guard isDefinition.first == false, isDefinition.last == true,
              !zip(isDefinition, isDefinition.dropFirst()).contains(where: { !$0 && !$1 }) else {
            return nil
        }
        for (line, definition) in zip(lines, isDefinition) {
            let text = line.map { plainText(for: $0) }.joined()
            let content = definition ? String(text.dropFirst()) : text
            guard !content.trimmingCharacters(in: .whitespaces).isEmpty else {
                return nil
            }
        }

        let html = zip(lines, isDefinition).map { line, definition in
            let content = htmlScope {
                line.enumerated().map { index, child in
                    if definition, index == 0, let text = child as? Text {
                        return renderText(String(text.string.dropFirst()))
                    }
                    return visit(child)
                }.joined()
            }.trimmingCharacters(in: .whitespaces)
            return definition ? "<dd>\(content)</dd>" : "<dt>\(content)</dt>"
        }.joined()

        return "<dl>\(html)</dl>"
    }

    private func renderInlineMath(_ math: MathFragment) -> String {
        if let mathML = MathMLRenderer.render(math.source, display: math.isDisplay) {
            return mathML
        }
        let cssClass = math.isDisplay ? "math-source math-display" : "math-source"
        return #"<span class="\#(cssClass)">\#(HTMLEscaping.text(math.source))</span>"#
    }

    private func renderMathBlock(_ paragraph: Paragraph) -> String? {
        guard paragraph.childCount == 1,
              let text = (paragraph.child(at: 0) as? Text)?.string.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty,
              let math = parseMath(text, start: text.startIndex),
              math.end == text.endIndex,
              math.fragment.isDisplay else {
            return nil
        }

        if let mathML = MathMLRenderer.render(math.fragment.source, display: true) {
            return #"<div class="math-rendered">\#(mathML)</div>"#
        }
        return #"<figure class="math-block"><figcaption>\#(strings.mathSource)</figcaption><pre><code>\#(HTMLEscaping.text(math.fragment.source))</code></pre></figure>"#
    }

    private func parseDelimitedInline(_ text: String, start: String.Index, delimiter: Character) -> (source: String, end: String.Index)? {
        guard text[start] == delimiter else {
            return nil
        }

        let next = text.index(after: start)
        guard next < text.endIndex, text[next] != delimiter, !text[next].isWhitespace else {
            return nil
        }

        var index = next
        while index < text.endIndex {
            if text[index] == delimiter {
                let source = String(text[next..<index])
                guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !source.contains(" ") else {
                    return nil
                }
                return (source, text.index(after: index))
            }
            if text[index].isNewline {
                return nil
            }
            index = text.index(after: index)
        }

        return nil
    }

    private func parseBracketedSubscript(_ text: String, start: String.Index) -> (source: String, end: String.Index)? {
        let next = text.index(after: start)
        guard text[start] == "~", next < text.endIndex, text[next] == "[" else {
            return nil
        }

        var index = text.index(after: next)
        while index < text.endIndex {
            if text[index] == "]" {
                let tilde = text.index(after: index)
                guard tilde < text.endIndex, text[tilde] == "~" else {
                    return nil
                }

                let source = String(text[text.index(after: next)..<index])
                guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }

                return (source, text.index(after: tilde))
            }
            if text[index].isNewline {
                return nil
            }
            index = text.index(after: index)
        }

        return nil
    }

    private func renderAutoLink(label: String, destination: String) -> String {
        let linkInfo = safeLink(destination)
        return #"<a class="\#(linkInfo.kind)" href="\#(HTMLEscaping.attribute(linkInfo.destination))">\#(HTMLEscaping.text(label))</a>"#
    }

    private func parseFootnoteReference(_ text: String, start: String.Index) -> (id: String, end: String.Index)? {
        let remainder = text[start...]
        guard remainder.hasPrefix("[^"),
              let close = remainder.firstIndex(of: "]") else {
            return nil
        }

        let idStart = text.index(start, offsetBy: 2)
        guard idStart < close else {
            return nil
        }

        let id = String(text[idStart..<close])
        guard footnoteDefinitions[id] != nil else {
            return nil
        }

        return (id, text.index(after: close))
    }

    private func renderFootnoteReference(_ id: String) -> String {
        if !footnoteOrder.contains(id) {
            footnoteOrder.append(id)
        }

        let number = (footnoteOrder.firstIndex(of: id) ?? 0) + 1
        let count = (footnoteReferenceCounts[id] ?? 0) + 1
        footnoteReferenceCounts[id] = count

        let slug = footnoteSlug(id)
        let referenceID = count == 1 ? "fnref-\(slug)" : "fnref-\(slug)-\(count)"
        return ##"<sup class="footnote-ref"><a href="#fn-\##(HTMLEscaping.attribute(slug))" id="\##(HTMLEscaping.attribute(referenceID))">\##(number)</a></sup>"##
    }

    private func renderFootnotes() -> String {
        guard !footnoteOrder.isEmpty else {
            return ""
        }

        let items = footnoteOrder.compactMap { id -> String? in
            guard let definition = footnoteDefinitions[id] else {
                return nil
            }

            let slug = footnoteSlug(id)
            let content = renderFootnoteDefinition(definition)
            let backrefs = renderFootnoteBackrefs(id: id, slug: slug)
            return #"<li id="fn-\#(HTMLEscaping.attribute(slug))">\#(content) \#(backrefs)</li>"#
        }.joined()

        return #"<section class="footnotes"><hr><ol>\#(items)</ol></section>"#
    }

    private func renderFootnoteDefinition(_ definition: String) -> String {
        let document = parse(definition)
        let html = renderChildren(of: document)

        if html.hasPrefix("<p>"), html.hasSuffix("</p>") {
            return String(html.dropFirst(3).dropLast(4))
        }

        return html
    }

    private func renderFootnoteBackrefs(id: String, slug: String) -> String {
        let count = footnoteReferenceCounts[id] ?? 0
        guard count > 0 else {
            return ""
        }

        return (1...count).map { index in
            let referenceID = index == 1 ? "fnref-\(slug)" : "fnref-\(slug)-\(index)"
            return ##"<a href="#\##(HTMLEscaping.attribute(referenceID))" class="footnote-backref">↩</a>"##
        }.joined(separator: " ")
    }

    private func footnoteSlug(_ id: String) -> String {
        var slug = ""

        for scalar in id.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                slug.unicodeScalars.append(scalar)
            } else {
                slug += String(format: "%%%02X", scalar.value)
            }
        }

        return slug.isEmpty ? "note" : slug
    }

    private func safeLink(_ destination: String) -> (destination: String, kind: String) {
        // Browsers ignore control characters and spaces inside schemes, so ignore them here as well.
        let compact = destination.unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F }
        let head = String(String.UnicodeScalarView(compact)).prefix { !"/?#".contains($0) }
        guard let colon = head.firstIndex(of: ":"),
              head[..<colon].range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*$"#, options: .regularExpression) != nil else {
            return (destination, "link-local")
        }
        switch head[..<colon].lowercased() {
        case "http", "https":
            return (destination, "link-external")
        case "mailto":
            return (destination, "link-mail")
        default:
            return ("#", "link-unsafe")
        }
    }

    private func addWarning(_ warning: RenderWarning) {
        if !warnings.contains(warning) {
            warnings.append(warning)
        }
    }

    private func extractFootnotes(from markdown: String) -> (markdown: String, definitions: [String: String]) {
        var definitions: [String: String] = [:]
        var keptLines: [String] = []
        var inFence = false
        var fenceMarker: String?
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var index = 0

        while index < lines.count {
            let line = lines[index]
            if let marker = fenceMarker {
                keptLines.append(line)
                if line.trimmingCharacters(in: .whitespaces).hasPrefix(marker) {
                    inFence = false
                    fenceMarker = nil
                }
                index += 1
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence = true
                fenceMarker = String(trimmed.prefix(3))
                keptLines.append(line)
                index += 1
                continue
            }

            if !inFence, let definition = parseFootnoteDefinition(line) {
                var definitionLines = [definition.text]
                index += 1

                while index < lines.count {
                    let continuationLine = lines[index]
                    if let continuation = footnoteContinuationText(continuationLine) {
                        definitionLines.append(continuation)
                        index += 1
                        continue
                    }

                    if continuationLine.trimmingCharacters(in: .whitespaces).isEmpty,
                       hasIndentedFootnoteContinuation(after: index, in: lines) {
                        definitionLines.append("")
                        index += 1
                        continue
                    }

                    break
                }

                definitions[definition.id] = definitionLines.joined(separator: "\n")
            } else {
                keptLines.append(line)
                index += 1
            }
        }

        return (keptLines.joined(separator: "\n"), definitions)
    }

    private func extractFrontMatter(from markdown: String) -> (markdown: String, yaml: String?) {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (markdown, nil)
        }

        var closingIndex: Int?
        var index = 1
        while index < lines.count {
            if lines[index].trimmingCharacters(in: .whitespaces) == "---" {
                closingIndex = index
                break
            }
            index += 1
        }

        guard let closingIndex else {
            return (markdown, nil)
        }

        let yaml = lines[1..<closingIndex].joined(separator: "\n")
        // A document may simply start with a horizontal rule; only real key/value headers count.
        let hasKey = lines[1..<closingIndex].contains {
            $0.range(of: #"^["']?[\p{L}_][\p{L}\p{N}_ .\-]*["']?:(\s|$)"#, options: .regularExpression) != nil
        }
        let startsImmediately = closingIndex > 1 && !lines[1].trimmingCharacters(in: .whitespaces).isEmpty
        guard closingIndex == 1 || (hasKey && startsImmediately) else {
            return (markdown, nil)
        }
        guard !yaml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (Array(lines[(closingIndex + 1)...]).joined(separator: "\n"), nil)
        }

        let remaining = closingIndex + 1 < lines.count
            ? Array(lines[(closingIndex + 1)...]).joined(separator: "\n")
            : ""
        return (remaining, yaml)
    }

    private func renderFrontMatter(_ yaml: String?) -> String {
        guard let yaml else {
            return ""
        }

        return #"<section class="front-matter"><details><summary>\#(strings.frontMatter)</summary><pre><code class="language-yaml">\#(highlighter.renderYAMLCode(yaml))</code></pre></details></section>"#
    }

    private func footnoteContinuationText(_ line: String) -> String? {
        if line.hasPrefix("    ") {
            return String(line.dropFirst(4))
        }
        if line.hasPrefix("\t") {
            return String(line.dropFirst())
        }
        return nil
    }

    private func hasIndentedFootnoteContinuation(after lineIndex: Int, in lines: [String]) -> Bool {
        var index = lineIndex + 1

        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                continue
            }
            return footnoteContinuationText(line) != nil
        }

        return false
    }

    private func parseFootnoteDefinition(_ line: String) -> (id: String, text: String)? {
        guard line.hasPrefix("[^"),
              let close = line.firstIndex(of: "]") else {
            return nil
        }

        let colon = line.index(after: close)
        guard colon < line.endIndex, line[colon] == ":" else {
            return nil
        }

        let idStart = line.index(line.startIndex, offsetBy: 2)
        let id = String(line[idStart..<close])
        let textStart = line.index(after: colon)
        let text = String(line[textStart...]).trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty, !text.isEmpty else {
            return nil
        }

        return (id, text)
    }
}

private extension Table.ColumnAlignment {
    var htmlValue: String {
        switch self {
        case .left:
            return "left"
        case .center:
            return "center"
        case .right:
            return "right"
        }
    }
}
