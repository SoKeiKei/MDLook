import Foundation

public enum PreviewErrorPage {
    public static func html(for error: PreviewRenderError, language: PreviewLanguage = .english) -> String {
        let strings = PreviewStrings(language: language)
        let (message, guidance) = strings.error(error)
        return PreviewHTMLTemplate.document(
            body: """
            <section class="error-page">
              <p class="error-kicker">MDLook</p>
              <h1>\(HTMLEscaping.text(strings.errorTitle))</h1>
              <p>\(HTMLEscaping.text(message))</p>
              <p class="error-guidance">\(HTMLEscaping.text(guidance))</p>
            </section>
            """,
            language: language
        )
    }
}
