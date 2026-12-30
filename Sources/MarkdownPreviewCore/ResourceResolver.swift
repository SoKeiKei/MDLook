import Foundation

struct ResourceResolver {
    private let sourceFileURL: URL

    init(sourceFileURL: URL) {
        self.sourceFileURL = sourceFileURL
    }

    /// Only paths relative to the document (or absolute paths) are local; every URL scheme is blocked.
    func resolveImage(_ rawPath: String) -> ImageResolution {
        if let scheme = URLComponents(string: rawPath)?.scheme, !scheme.isEmpty {
            return .blockedRemote(rawPath)
        }
        if rawPath.hasPrefix("//") {
            return .blockedRemote(rawPath)
        }

        let path = rawPath.removingPercentEncoding ?? rawPath
        guard !path.isEmpty else {
            return .missing(path)
        }
        // GitHub links such as `logo.png?raw=true` point at the same file.
        let withoutQuery = String(path.prefix { $0 != "?" && $0 != "#" })
        for candidate in [path, withoutQuery] where !candidate.isEmpty {
            let url = URL(fileURLWithPath: candidate, relativeTo: sourceFileURL.deletingLastPathComponent())
                .standardizedFileURL
                .resolvingSymlinksInPath()
            if FileManager.default.fileExists(atPath: url.path) {
                return .local(url)
            }
        }
        return .missing(path)
    }
}

enum ImageResolution {
    case local(URL)
    case missing(String)
    case blockedRemote(String)
}
