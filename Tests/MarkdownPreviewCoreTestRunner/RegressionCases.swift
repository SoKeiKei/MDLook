import Foundation
import MarkdownPreviewCore

/// Each case renders a snippet and checks what must and must not appear in the page body.
struct RegressionCase {
    let name: String
    let markdown: String
    var contains: [String] = []
    var excludes: [String] = []
}

let regressionCases: [RegressionCase] = [
    // Code must never be rewritten.
    .init(name: "fenced code keeps spaces", markdown: "```\nhandlers[i](a, b.c)\n$x$ ==y== **标：**题\n```",
          contains: ["handlers[i](a, b.c)\n$x$ ==y== **标：**题"], excludes: ["%20"]),
    .init(name: "indented code keeps spaces", markdown: "段落\n\n    arr[0](x, y.z) $a$\n", contains: ["arr[0](x, y.z) $a$"]),
    .init(name: "code in list", markdown: "- 项\n\n  ```\n  a[0](x, y.z)\n  ```", contains: ["a[0](x, y.z)"]),
    .init(name: "inline code keeps spaces", markdown: "`arr[0](x, y.z)` 和 `$a$` 和 `==b==`",
          contains: ["<code>arr[0](x, y.z)</code>", "<code>$a$</code>", "<code>==b==</code>"]),
    .init(name: "prose call is not a link", markdown: "调用 f[0](a, b) 即可", contains: ["f[0](a, b)"], excludes: ["<a "]),
    .init(name: "no smart punctuation", markdown: "使用 --force 和 \"引号\" ...", contains: ["--force", "&quot;引号&quot; ..."]),

    // Math versus money.
    .init(name: "prices", markdown: "价格 $5 到 $10 元，或 $5和$6", contains: ["价格 $5 到 $10 元，或 $5和$6"], excludes: ["math-source", "<math"]),
    .init(name: "english prices", markdown: "It costs $5 and $x$ is free", contains: ["It costs $5 and <math"]),
    .init(name: "shell variables", markdown: "set $HOME/$USER and $PATH", excludes: ["math-source", "<math"]),
    .init(name: "math keeps markdown characters", markdown: "$a*b*c$ 与 $\\{x_1\\}$ 与 $a_1 + b_1$",
          contains: ["<mi>a</mi><mo>∗</mo><mi>b</mi><mo>∗</mo><mi>c</mi>", ">{</mo><msub><mi>x</mi><mn>1</mn></msub>", "<msub><mi>a</mi><mn>1</mn></msub><mo>+</mo>"], excludes: ["<em>"]),
    .init(name: "display math keeps backslashes", markdown: "$$\n\\foo \\\\\n- y\n$$", contains: ["<pre><code>\\foo \\\\\n- y</code>"]),
    .init(name: "quoted display math", markdown: "> $$\n> \\foo\n> b\n> $$", contains: ["<pre><code>\\foo\nb</code>"]),
    .init(name: "display math in paragraph", markdown: "其中\n$$x$$\n结束", contains: ["display=\"block\"><mrow><mi>x</mi>"]),
    .init(name: "math in table", markdown: "| a |\n|---|\n| $x$ |", contains: ["<td><math"]),
    .init(name: "escaped dollar", markdown: "\\$x$", contains: ["$x$"], excludes: ["math-source", "<math"]),

    .init(name: "math fraction", markdown: "$\\frac{a}{b} \\sqrt[3]{x} \\mathbb{R} \\text{若 } y$",
          contains: ["<mfrac><mrow><mi>a</mi></mrow><mrow><mi>b</mi></mrow></mfrac>", "<mroot>", "ℝ", "<mtext>若\u{00A0}</mtext>"]),
    .init(name: "math sum limits", markdown: "$$\\sum_{i=1}^n i$$", contains: ["<munderover><mo largeop=\"true\">∑</mo>"]),
    .init(name: "math matrix", markdown: "$$\\begin{pmatrix} 1 & 2 \\\\ 3 & 4 \\end{pmatrix}$$", contains: ["<mtr><mtd style=\"text-align: center\"><mn>3</mn>"]),
    .init(name: "math cases", markdown: "$$f = \\begin{cases} 1 & x < 0 \\\\ 2 & x \\ge 0 \\end{cases}$$", contains: ["<mo>&lt;</mo>", "<mo>≥</mo>"]),
    .init(name: "math fences", markdown: "$\\left( \\frac12 \\right]$", contains: ["<mfrac><mn>1</mn><mn>2</mn></mfrac>", "<mo stretchy=\"true\">]</mo>"]),
    .init(name: "math falls back", markdown: "$\\unknown{x}$ $\\frac{a$ $x^2^3$", contains: ["math-source\">\\unknown{x}<", "math-source\">\\frac{a<", "math-source\">x^2^3<"], excludes: ["<math"]),
    .init(name: "math is escaped", markdown: "$\\text{<img src=x onerror=evil()>}$ $\\begin{array}{c\"onx} a \\end{array}$", excludes: ["<img", "\"onx"]),

    // Code highlighting.
    .init(name: "go", markdown: "```go\nfunc main() { // hi\n s := \"a<b\" }\n```",
          contains: ["tok-keyword\">func<", "tok-comment\">// hi<", "tok-string\">&quot;a&lt;b&quot;<"]),
    .init(name: "rust lifetime", markdown: "```rust\nfn f<'a>(x: &'a str) {}\n```", contains: ["tok-keyword\">fn<", "&lt;"], excludes: ["tok-string"]),
    .init(name: "sql", markdown: "```SQL\nSelect * from t -- c\n```", contains: ["tok-keyword\">Select<", "tok-comment\">-- c<"]),
    .init(name: "diff", markdown: "```diff\n-a\n+<b>\n```", contains: ["tok-removed\">-a<", "tok-added\">+&lt;b&gt;<"]),
    .init(name: "info string", markdown: "```js {1,3}\nconst a\n```", contains: ["tok-keyword\">const<"]),

    // Highlight versus comparison.
    .init(name: "comparison", markdown: "a == b 且 c == d，x==1 && y==2", contains: ["a == b 且 c == d，x==1 &amp;&amp; y==2"], excludes: ["<mark>"]),
    .init(name: "escaped highlight", markdown: "\\==不==", excludes: ["<mark>"]),
    .init(name: "highlight with formatting", markdown: "中文==**粗**高亮==结束", contains: ["中文<mark><strong>粗</strong>高亮</mark>结束"]),

    // Emphasis beside CJK punctuation (issue #1).
    .init(name: "issue 1 bold", markdown: "**这段要加粗：**呢", contains: ["<strong>这段要加粗：</strong>呢"]),
    .init(name: "bold quotes", markdown: "他说**“你好”**然后**（注）**完", contains: ["他说<strong>“你好”</strong>然后<strong>（注）</strong>完"]),
    .init(name: "bold ascii colon", markdown: "**注意:**看这里", contains: ["<strong>注意:</strong>看这里"]),
    .init(name: "bold after punctuation", markdown: "**甲：**乙，**丙**丁：**戊**。", contains: ["<strong>甲：</strong>乙，<strong>丙</strong>丁：<strong>戊</strong>。"]),
    .init(name: "italic and nested", markdown: "*斜体：*字 **粗*斜*体：**字 ***都有：***字",
          contains: ["<em>斜体：</em>字", "<strong>粗<em>斜</em>体：</strong>字"], excludes: ["*"]),
    .init(name: "plain asterisks", markdown: "2*3*4 与 5 * 6 * 7 与 \\*\\*字：\\*\\*字", excludes: ["<strong>"]),

    // Links.
    .init(name: "url before chinese", markdown: "见 https://a.com/x，然后（https://b.com/y）继续",
          contains: ["href=\"https://a.com/x\">https://a.com/x</a>，然后（", "href=\"https://b.com/y\">https://b.com/y</a>）继续"]),
    .init(name: "url details", markdown: "(https://a.com/A_(b)) www.c.com. https://d.com/?a=1&b==2 **https://e.com**",
          contains: ["href=\"https://a.com/A_(b)\"", "href=\"http://www.c.com\">www.c.com</a>.", "a=1&amp;b==2\"", "<strong><a class=\"link-external\" href=\"https://e.com\">"]),
    .init(name: "url in label", markdown: "[mailto:a@b.c](mailto:a@b.c)", contains: ["href=\"mailto:a@b.c\""]),
    .init(name: "link with parens", markdown: "[w](https://en.org/A_(b) \"t\") [f](我的 文档/a (1).md)",
          contains: ["href=\"https://en.org/A_(b)\"", "href=\"我的%20文档/a%20(1).md\""]),
    .init(name: "toc", markdown: "[装](#安装-guide)\n\n## 安装 Guide！\n\n## 安装 Guide",
          contains: ["href=\"#安装-guide\"", "<h2 id=\"安装-guide\">", "<h2 id=\"安装-guide-1\">"]),

    // Line endings and front matter.
    .init(name: "crlf", markdown: "---\r\ntitle: a\r\n---\r\n\r\n正文[^1]\r\n\r\n[^1]: 注\r\n",
          contains: ["front-matter", "footnote-ref", "id=\"fn-1\""], excludes: ["<h2"]),
    .init(name: "leading rule", markdown: "---\n\n第一段\n\n---\n\n第二段", contains: ["<hr><p>第一段</p>"], excludes: ["front-matter"]),
    .init(name: "leading rule tight", markdown: "---\n第一段\n\n---", contains: ["第一段"], excludes: ["front-matter"]),
    .init(name: "chinese front matter", markdown: "---\n标题: 你好\n---\n正文", contains: ["front-matter"]),

    // Containers keep inline formatting.
    .init(name: "callout formatting", markdown: "> [!NOTE]\n> 看 **重点** 和 [链](https://a.com) `code`",
          contains: ["callout-note", "<strong>重点</strong>", "href=\"https://a.com\"", "<code>code</code>"], excludes: ["[!NOTE]"]),
    .init(name: "quote is not callout", markdown: "> [普通] **字**", excludes: ["callout"]),
    .init(name: "definition formatting", markdown: "**术语**\n: 有 `码` 与 **粗**", contains: ["<dt><strong>术语</strong></dt><dd>有 <code>码</code> 与 <strong>粗</strong></dd>"]),
    .init(name: "not a definition", markdown: "一\n二\n: 三", excludes: ["<dl>"]),

    // Allowlisted HTML.
    .init(name: "issue 1 color", markdown: "<font color='orange'>(ORANGE)</font>", contains: ["<font style=\"color: orange\">(ORANGE)</font>"]),
    .init(name: "span color", markdown: "x <span style=\"color:#f00;position:fixed\">红</span>", contains: ["<span style=\"color: #f00\">红</span>"], excludes: ["position"]),
    .init(name: "html block", markdown: "<div align=\"center\">\n说明 &nbsp;<b>粗</b> a &amp; b\n</div>\n\n后文",
          contains: ["<div align=\"center\">", "说明 &nbsp;<b>粗</b> a &amp; b", "</div>", "<p>后文</p>"]),
    .init(name: "details", markdown: "<details>\n<summary>展开</summary>\n\n**内容**\n\n</details>", contains: ["<summary>展开</summary>", "<strong>内容</strong>", "</details>"]),
    .init(name: "inline html", markdown: "a<br>b <kbd>⌘</kbd> H<sub>2</sub>O", contains: ["a<br>b <kbd>⌘</kbd> H<sub>2</sub>O"]),
    .init(name: "html image", markdown: "<p align=\"center\"><img src=\"no.png\" width=\"99\"></p>", contains: ["Missing image: no.png"]),
    .init(name: "unclosed inline tag", markdown: "a <b>粗\n\n后", contains: ["<b>粗</b></p><p>后"]),
    .init(name: "stray close tag", markdown: "a</b></main></p> b\n\n</div></main></body>", contains: ["<p>a b</p>"], excludes: ["</div>", "</body>", "</main>"]),
    .init(name: "less than", markdown: "1 < 2 且 a <3 b", contains: ["1 &lt; 2 且 a &lt;3 b"]),

    // Hostile input.
    .init(name: "scripts", markdown: "<div><script>evil()</script><style>x{}</style><iframe src=\"//e.com\">z</iframe>ok</div>\n\n<SCRIPT\n>evil()",
          contains: ["ok"], excludes: ["evil", "<script", "<style", "iframe", "e.com"]),
    .init(name: "event handlers", markdown: "<div onclick=\"evil()\" title='a\" onmouseover=\"evil()'>x</div>\n\n<b/onload=evil()>y</b>",
          excludes: ["onclick", "\" onmouseover", "<b"]),
    .init(name: "html unsafe links", markdown: "<a href=\"javascript:evil()\">a</a> <a href=\"java&#10;script:evil()\">b</a> <a href=\" JaVaScRiPt:evil()\">c</a> <a href=\"data:text/html,evil()\">d</a>",
          excludes: ["evil"]),
    .init(name: "markdown unsafe links", markdown: "[a](java&#10;script:evil\\(\\)) [b](vbscript:evil) <javascript:evil>", excludes: ["href=\"java", "href=\"vb"]),
    .init(name: "remote html image", markdown: "<img src=\"https://t.com/p.gif\" srcset=\"https://t.com/q.gif\">", contains: ["Remote image blocked"], excludes: ["t.com"]),
    .init(name: "css urls", markdown: "<div style=\"background:url(https://t.com/a);color:expression(evil)\">x</div>", excludes: ["t.com", "evil"]),
    .init(name: "forged markers", markdown: "\u{10FFF0}0\u{10FFF1} \u{10FFF2}x $y$", contains: ["<p>0 x <math"], excludes: ["<mark>"]),
]

func runRegressionCases(sourceURL: URL) throws -> [String] {
    var failures: [String] = []
    for test in regressionCases {
        let page = try MarkdownRenderer().render(
            RenderRequest(markdown: test.markdown, sourceFileURL: sourceURL, maxInputBytes: 2_000_000)
        ).html
        var body = page.components(separatedBy: "<body><main>")[1]
        body = bodyWithoutMeta(body.components(separatedBy: "\n</main></body>")[0])
        for text in test.contains where !body.contains(text) {
            failures.append("[\(test.name)] missing \(text)\n    got: \(body)")
        }
        for text in test.excludes where body.localizedCaseInsensitiveContains(text) {
            failures.append("[\(test.name)] unexpected \(text)\n    got: \(body)")
        }
    }
    return failures
}

private func bodyWithoutMeta(_ body: String) -> String {
    body.replacingOccurrences(of: #"(?s)<div class="reading-meta">.*?</div>"#, with: "", options: .regularExpression)
}

/// Guards against quadratic behaviour on pathological input.
func slowestStressCase(sourceURL: URL) throws -> (name: String, seconds: Double) {
    func fill(_ unit: String) -> String { String(repeating: unit, count: 200_000 / unit.utf8.count) }
    let inputs = [
        ("prose", fill("这是**中文：**内容，with `code` 和 $x_1$。\n\n")),
        ("dollars", fill("$a ")), ("double dollars", fill("$$ a\n")), ("equals", fill("==a ")),
        ("backticks", fill("`` a ` b ``` ")), ("angle", fill("<a ")), ("brackets", fill("](")),
        ("math", fill("$\\frac{a}{b}$ ")), ("nested math", "$" + String(repeating: "{", count: 1_900) + "$"),
        ("go", "```go\n" + fill("if x { 'a \"b\" } /* \n") + "```"),
        ("stars", fill("**字：")), ("html", fill("<b>x\n\n")), ("script tags", fill("<div><script>\n"))
    ]
    var slowest = ("", 0.0)
    for (name, markdown) in inputs {
        let start = Date()
        _ = try MarkdownRenderer().render(RenderRequest(markdown: markdown, sourceFileURL: sourceURL, maxInputBytes: 2_000_000))
        let seconds = Date().timeIntervalSince(start)
        if ProcessInfo.processInfo.environment["MDLOOK_TIMING"] != nil { print("\(name): \(seconds)s") }
        if seconds > slowest.1 { slowest = (name, seconds) }
    }
    return slowest
}

func checksImagesAndEncodings() throws {
    func check(_ condition: Bool, _ message: String) {
        if !condition {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let docs = folder.appendingPathComponent("docs")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    try png.write(to: folder.appendingPathComponent("上 级.png"))
    try Data("secret".utf8).write(to: folder.appendingPathComponent("fake.png"))
    try Data("secret".utf8).write(to: folder.appendingPathComponent("notes.txt"))
    let markdown = """
    ![a](../上 级.png?raw=true) <img src="../上 级.png" width="40" onerror="x">

    ![b](../fake.png) ![c](../notes.txt)
    """
    let result = try MarkdownRenderer().render(RenderRequest(
        markdown: markdown, sourceFileURL: docs.appendingPathComponent("a.md"), maxInputBytes: 9_999, embedsLocalImages: true
    ))
    check(result.attachments.count == 1, "the same image should be attached once, got \(result.attachments.count)")
    check(result.attachments.first?.data == png, "small images should be passed through")
    check(result.html.contains(#"src="mdlook-image://image-0" alt="" width="40">"#), "HTML images should be embedded with their size")
    check(result.html.components(separatedBy: "Local image: ").count == 3, "files that are not images should stay placeholders")

    let withButtons = try MarkdownRenderer().render(RenderRequest(
        markdown: "```js\na < b\n```\n\n[x](mdlook-copy:all) <a href=\"mdlook-copy:0\">y</a> <img src=\"mdlook-image://image-0\">\n\n    c",
        sourceFileURL: folder, maxInputBytes: 9_999, showsCopyButtons: true
    ))
    check(withButtons.codeBlocks == ["a < b\n", "c\n"], "copy buttons should carry the raw code, got \(withButtons.codeBlocks)")
    check(withButtons.html.components(separatedBy: "mdlook-copy:").count == 4, "documents must not be able to forge copy links")
    check(!withButtons.html.contains("src=\"mdlook-image"), "documents must not reference internal images")
    check(!result.html.contains("mdlook-copy:"), "copy buttons should be off by default")

    let text = "# 标题\n\n这是一段用来测试编码的中文内容，应当可以正常显示。"
    let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    for encoding in [String.Encoding.utf8, .utf16, gb18030] {
        check(TextDecoding.decode(text.data(using: encoding)!) == text, "could not decode \(encoding)")
    }
    check(TextDecoding.decode(Data(text.utf8) + Data([0xFF]) + Data(text.utf8))?.contains("标题") == true, "a damaged byte should not hide the file")
    check(TextDecoding.decode(Data([0x89, 0, 1, 2, 0xFF, 0, 3])) == nil, "binary data should be rejected")
}

extension RenderResult {
    /// Inlines attachments so the page can be opened outside Quick Look.
    var selfContainedHTML: String {
        attachments.reduce(html) { page, item in
            page.replacingOccurrences(
                of: "\"\(PreviewScheme.imageURL(item.id))\"",
                with: "\"data:\(item.contentType.preferredMIMEType ?? "image/png");base64,\(item.data.base64EncodedString())\""
            )
        }
    }
}
