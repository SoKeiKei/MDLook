import Foundation

public enum PreviewLanguage: String, Sendable {
    case chinese
    case english
}

/// Every piece of text MDLook itself adds to the preview.
struct PreviewStrings {
    let language: PreviewLanguage

    private func pick(_ chinese: String, _ english: String) -> String {
        language == .chinese ? chinese : english
    }

    func wordCount(_ words: String) -> String { pick("约 \(words) 字", "\(words) words") }
    func readingTime(_ minutes: Int) -> String { pick("阅读约 \(minutes) 分钟", "\(minutes) min read") }
    var frontMatter: String { pick("文件头信息", "front matter") }
    var mathSource: String { pick("公式源码", "math source preview") }
    var mermaidNote: String {
        pick("Mermaid 图表源码。为安全起见，预览中不执行脚本绘图。",
             "Mermaid source preview. Diagram execution is disabled for safety.")
    }
    var copy: String { pick("复制", "Copy") }
    var copyAll: String { pick("复制全文", "Copy All") }
    var blockedLink: String { pick("已拦截不安全的链接", "Blocked unsafe link") }
    var blockedImage: String { pick("已拦截网络图片", "Remote image blocked") }
    func localImage(_ path: String) -> String { pick("本地图片：", "Local image: ") + path }
    func missingImage(_ path: String) -> String { pick("找不到图片：", "Missing image: ") + path }

    func sourceMode(_ fileName: String) -> String {
        pick("已关闭渲染，正在显示 \(fileName) 的 Markdown 源文本。",
             "Rendered preview is disabled. Showing Markdown source for \(fileName).")
    }
    func oversized(_ fileName: String) -> String {
        pick("\(fileName)：文件超过 2 MB，仅显示开头部分的源文本。",
             "\(fileName) is larger than 2 MB. Only the beginning is shown, as plain source.")
    }

    var errorTitle: String { pick("无法预览", "Preview unavailable") }
    func error(_ error: PreviewRenderError) -> (message: String, guidance: String) {
        switch error {
        case .emptyDocument:
            return (pick("这个 Markdown 文件是空的。", "This Markdown file is empty."),
                    pick("写入内容后再预览。", "Add content to the file, then preview it again in Finder."))
        case .fileTooLarge:
            return (pick("文件太大，无法安全预览。", "This Markdown file is too large to preview safely."),
                    pick("MDLook 最大支持 2 MB，可以拆分文件，或在 App 中关闭渲染后查看源文本。",
                         "MDLook previews files up to 2 MB. Use rendering source mode or split the document before previewing it."))
        case .unsupportedEncoding:
            return (pick("无法识别这个文件的文字编码。", "The text encoding of this file was not recognized."),
                    pick("请另存为 UTF-8 后再预览。", "Save it as UTF-8 and reopen Quick Look."))
        case .unreadableFile:
            return (pick("无法读取这个文件。", "This Markdown file could not be read."),
                    pick("请确认文件还在，并且访达有权限访问。", "Check that the file still exists and that Finder has permission to access it."))
        case .renderFailed:
            return (pick("渲染失败。", "This Markdown file could not be rendered."),
                    pick("可以在 MDLook 中关闭渲染，再刷新快速查看。", "Try source mode from the MDLook app, then refresh Quick Look."))
        }
    }
}
