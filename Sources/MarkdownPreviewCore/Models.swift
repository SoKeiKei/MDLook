import Foundation

/// Private URL schemes shared by the generated page and the Quick Look extension.
public enum PreviewScheme {
    public static let image = "mdlook-image"
    public static let copy = "mdlook-copy"
    public static let copyAllTarget = "all"

    public static func imageURL(_ id: String) -> String {
        "\(image)://\(id)"
    }
}

public struct RenderRequest {
    public let markdown: String
    public let sourceFileURL: URL
    public let maxInputBytes: Int
    public let language: PreviewLanguage
    /// When false, local images are shown as placeholders and never read.
    public let embedsLocalImages: Bool
    /// Adds `mdlook-copy:` links, which only work in a host that handles them.
    public let showsCopyButtons: Bool

    public init(
        markdown: String,
        sourceFileURL: URL,
        maxInputBytes: Int,
        language: PreviewLanguage = .english,
        embedsLocalImages: Bool = false,
        showsCopyButtons: Bool = false
    ) {
        self.showsCopyButtons = showsCopyButtons
        self.language = language
        self.embedsLocalImages = embedsLocalImages
        self.markdown = markdown
        self.sourceFileURL = sourceFileURL
        self.maxInputBytes = maxInputBytes
    }
}

public struct RenderResult: Sendable {
    public let html: String
    public let warnings: [RenderWarning]
    /// Images referenced from the HTML as `mdlook-image://<id>`.
    public let attachments: [ImageAttachment]
    /// Raw code for `mdlook-copy:<index>` links.
    public let codeBlocks: [String]

    public init(html: String, warnings: [RenderWarning], attachments: [ImageAttachment] = [], codeBlocks: [String] = []) {
        self.codeBlocks = codeBlocks
        self.attachments = attachments
        self.html = html
        self.warnings = warnings
    }
}

public enum RenderWarning: Equatable, Sendable {
    case blockedRemoteResource(String)
    case missingLocalImage(String)
    case rawHTMLRemoved
}

public protocol MarkdownRendering {
    func render(_ request: RenderRequest) throws -> RenderResult
}

public enum PreviewRenderError: Error, Equatable {
    case emptyDocument
    case fileTooLarge
    case unsupportedEncoding
    case unreadableFile
    case renderFailed
}
