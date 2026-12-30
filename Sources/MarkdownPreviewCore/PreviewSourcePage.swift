import Foundation

public enum PreviewSourcePage {
    static let previewBytes = 300_000

    /// Source view used when rendering is turned off in the app.
    public static func html(markdown: String, fileName: String, language: PreviewLanguage = .english) -> String {
        PreviewHTMLTemplate.sourceDocument(markdown: markdown, fileName: fileName, language: language)
    }

    /// Files above the size limit are not rendered; only the beginning is shown as plain source.
    public static func html(oversized data: Data, fileName: String, language: PreviewLanguage = .english) -> String {
        var head = data.prefix(previewBytes)
        if head.count < data.count, let newline = head.lastIndex(of: 0x0A) {
            head = head[..<newline]
        }
        return PreviewHTMLTemplate.document(
            body: """
            <p class="source-mode-label">\(HTMLEscaping.text(PreviewStrings(language: language).oversized(fileName)))</p>
            <pre class="source-mode"><code>\(HTMLEscaping.text(String(decoding: head, as: UTF8.self)))</code></pre>
            """,
            language: language
        )
    }
}
