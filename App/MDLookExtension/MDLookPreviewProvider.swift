import AppKit
import OSLog
import QuickLookUI
import WebKit

private let logger = Logger(subsystem: "com.sokei.MDLook", category: "Extension")

/// Shows the rendered page in our own web view so that ⌘C, ⌘A and the copy buttons work.
/// Quick Look's built-in HTML view (data-based previews) never receives keyboard shortcuts.
@objc(MDLookPreviewProvider)
final class MDLookPreviewProvider: NSViewController, QLPreviewingController {
    private static let previewSize = CGSize(width: 860, height: 1100)

    private let images = PreviewImageHandler()
    private var webView: WKWebView?
    private var toast: NSView?
    private var strings = (copied: "", source: "", codeBlocks: [String]())
    private var loadContinuation: CheckedContinuation<Void, Never>?

    override func loadView() {
        let configuration = WKWebViewConfiguration()
        // Page scripts stay off and nothing is cached on disk. The page's CSP blocks all remote loads.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(images, forURLScheme: PreviewScheme.image)

        let container = NSView(frame: CGRect(origin: .zero, size: Self.previewSize))
        let webView = PreviewWebView(frame: container.bounds, configuration: configuration)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.allowsLinkPreview = false
        container.addSubview(webView)
        self.webView = webView
        view = container
        preferredContentSize = Self.previewSize
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let startedAt = ContinuousClock.now
        let preferences = AppPreferences()
        let language = PreviewLanguage(rawValue: preferences.language.rawValue) ?? .english
        let isRenderingEnabled = preferences.isRenderingEnabled

        // macOS may ask the user before images can be read, and that read blocks until they answer.
        // Show the text without waiting, then fill in the images.
        let complete = Task.detached {
            PreviewBuilder.build(url: url, isRenderingEnabled: isRenderingEnabled, language: language, loadsImages: true)
        }
        if let preview = await Self.value(of: complete, within: .milliseconds(700)) {
            await show(preview, language: language)
        } else {
            let textOnly = await Task.detached {
                PreviewBuilder.build(url: url, isRenderingEnabled: isRenderingEnabled, language: language, loadsImages: false)
            }.value
            await show(textOnly, language: language)
            Task { [weak self] in
                let preview = await complete.value
                if !preview.result.attachments.isEmpty {
                    await self?.show(preview, language: language)
                }
            }
        }
        let elapsed = startedAt.duration(to: .now) / .milliseconds(1)
        logger.info("Preview ready, images: \(self.images.attachments.count), elapsed: \(Int(elapsed))ms")
    }

    private func show(_ preview: PreviewBuilder.Output, language: PreviewLanguage) async {
        loadViewIfNeeded()
        images.attachments = preview.result.attachments
        strings = (language == .chinese ? "已复制" : "Copied", preview.source, preview.result.codeBlocks)

        // Wait for the page so Quick Look does not flash an empty view, but never block it for long.
        await withCheckedContinuation { continuation in
            finishLoading()
            loadContinuation = continuation
            webView?.loadHTMLString(preview.result.html, baseURL: nil)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.finishLoading()
            }
        }
    }

    /// The task's value, or nil when it takes longer than `limit`. The task keeps running.
    private static func value<Value: Sendable>(of task: Task<Value, Never>, within limit: Duration) async -> Value? {
        let (stream, continuation) = AsyncStream<Value?>.makeStream()
        Task { continuation.yield(await task.value) }
        Task {
            try? await Task.sleep(for: limit)
            continuation.yield(nil)
        }
        for await value in stream {
            return value
        }
        return nil
    }

    private func finishLoading() {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    // MARK: Copy buttons

    private func copy(target: String) {
        let text: String
        if target == PreviewScheme.copyAllTarget {
            text = strings.source
        } else if let index = Int(target), strings.codeBlocks.indices.contains(index) {
            text = strings.codeBlocks[index]
        } else {
            return
        }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            showToast(strings.copied)
        }
    }

    private func showToast(_ message: String) {
        toast?.removeFromSuperview()

        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        box.layer?.cornerRadius = 8
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        view.addSubview(box)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
            box.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            box.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -28)
        ])
        toast = box

        Task { [weak self, weak box] in
            try? await Task.sleep(for: .seconds(1.2))
            box?.removeFromSuperview()
            if self?.toast === box {
                self?.toast = nil
            }
        }
    }
}

extension MDLookPreviewProvider: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else {
            return .cancel
        }
        // The page itself and jumps to its own headings.
        if url.scheme == "about" {
            return .allow
        }
        guard action.navigationType == .linkActivated else {
            return .cancel
        }
        switch url.scheme?.lowercased() {
        case PreviewScheme.copy:
            copy(target: String(url.absoluteString.dropFirst(PreviewScheme.copy.count + 1)))
        case "http", "https", "mailto":
            NSWorkspace.shared.open(url)
        default:
            break
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        logger.error("Page failed to load: \(error.localizedDescription)")
        finishLoading()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        logger.error("Web content process ended")
        finishLoading()
    }
}

/// Copies plain text only. WebKit's rich copy carries the page colors, so text copied in dark mode
/// would be nearly invisible when pasted into a white document.
private final class PreviewWebView: WKWebView {
    private static let copySelector = #selector(NSText.copy(_:))

    @objc(copy:)
    func copyPlainText(_ sender: Any?) {
        guard let method = class_getInstanceMethod(WKWebView.self, Self.copySelector) else {
            return
        }
        typealias CopyFunction = @convention(c) (AnyObject, Selector, Any?) -> Void
        let pasteboard = NSPasteboard.general
        let previousCount = pasteboard.changeCount
        unsafeBitCast(method_getImplementation(method), to: CopyFunction.self)(self, Self.copySelector, sender)

        // WebKit fills the pasteboard from another process, shortly after the call returns.
        Task {
            for _ in 0..<50 where pasteboard.changeCount == previousCount {
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard pasteboard.changeCount != previousCount, let text = pasteboard.string(forType: .string) else {
                return
            }
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        for item in menu.items where item.identifier?.rawValue == "WKMenuItemIdentifierCopy" {
            item.target = self
            item.action = Self.copySelector
        }
    }
}

/// Serves the local images that the renderer already loaded into memory.
private final class PreviewImageHandler: NSObject, WKURLSchemeHandler {
    var attachments: [ImageAttachment] = []

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url,
              let item = attachments.first(where: { PreviewScheme.imageURL($0.id) == url.absoluteString }) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(
            url: url,
            mimeType: item.contentType.preferredMIMEType,
            expectedContentLength: item.data.count,
            textEncodingName: nil
        ))
        task.didReceive(item.data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

private enum PreviewBuilder {
    private static let maxInputBytes = 2_000_000

    /// `source` is what "Copy All" puts on the clipboard.
    typealias Output = (result: RenderResult, source: String)

    /// Reads and renders a file. Slow or blocking, so call it off the main thread.
    static func build(
        url: URL,
        isRenderingEnabled: Bool,
        language: PreviewLanguage,
        loadsImages: Bool
    ) -> Output {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard data.count <= maxInputBytes else {
                let html = PreviewSourcePage.html(oversized: data, fileName: url.lastPathComponent, language: language)
                return (RenderResult(html: html, warnings: []), "")
            }
            guard let markdown = TextDecoding.decode(data) else {
                throw PreviewRenderError.unsupportedEncoding
            }
            guard isRenderingEnabled else {
                let html = PreviewSourcePage.html(markdown: markdown, fileName: url.lastPathComponent, language: language)
                return (RenderResult(html: html, warnings: []), markdown)
            }
            let request = RenderRequest(
                markdown: markdown,
                sourceFileURL: url,
                // Legacy encodings grow when converted to UTF-8; the file size was already checked.
                maxInputBytes: maxInputBytes * 2,
                language: language,
                embedsLocalImages: loadsImages,
                showsCopyButtons: true
            )
            return (try MarkdownRenderer().render(request), markdown)
        } catch {
            logger.error("Preview failed: \(String(describing: error))")
            let html = PreviewErrorPage.html(for: error as? PreviewRenderError ?? .unreadableFile, language: language)
            return (RenderResult(html: html, warnings: []), "")
        }
    }
}
