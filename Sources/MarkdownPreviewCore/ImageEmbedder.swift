import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ImageAttachment: Sendable {
    public let id: String
    public let data: Data
    public let contentType: UTType
}

/// Loads local images for the preview, shrinking large ones so the page stays fast and small.
struct ImageEmbedder {
    private static let maxPixelSize = 1_720
    private static let maxPassthroughBytes = 1_500_000
    private static let maxAnimatedBytes = 12_000_000
    private static let maxSourceBytes = 80_000_000
    private static let maxTotalBytes = 40_000_000
    private static let maxCount = 80

    private(set) var attachments: [ImageAttachment] = []
    private var identifiers: [URL: String] = [:]
    private var totalBytes = 0

    /// Returns the attachment identifier, or nil when the file cannot be shown.
    mutating func embed(_ url: URL) -> String? {
        if let known = identifiers[url] {
            return known
        }
        guard attachments.count < Self.maxCount,
              let (data, type) = Self.load(url),
              totalBytes + data.count <= Self.maxTotalBytes else {
            return nil
        }
        let id = "image-\(attachments.count)"
        attachments.append(ImageAttachment(id: id, data: data, contentType: type))
        identifiers[url] = id
        totalBytes += data.count
        return id
    }

    private static func load(_ url: URL) -> (Data, UTType)? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()), type.conforms(to: .image),
              let values = try? url.resourceValues(forKeys: [
                  .fileSizeKey, .isRegularFileKey, .ubiquitousItemDownloadingStatusKey
              ]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maxSourceBytes else {
            return nil
        }
        // Do not block the preview on an iCloud download.
        if let status = values.ubiquitousItemDownloadingStatus, status == .notDownloaded {
            return nil
        }

        if type.conforms(to: .svg) {
            guard size <= maxPassthroughBytes, let data = try? Data(contentsOf: url) else {
                return nil
            }
            return (data, .svg)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let isWebType = [UTType.png, .jpeg, .gif, .webP].contains(type)
        let limit = CGImageSourceGetCount(source) > 1 ? maxAnimatedBytes : maxPassthroughBytes
        if isWebType, size <= limit, let data = try? Data(contentsOf: url) {
            return (data, type)
        }
        return shrink(source)
    }

    private static func shrink(_ source: CGImageSource) -> (Data, UTType)? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let type: UTType = isOpaque ? .jpeg : .png
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? (output as Data, type) : nil
    }
}
