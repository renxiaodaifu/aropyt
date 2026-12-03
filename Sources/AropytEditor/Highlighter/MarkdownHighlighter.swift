import AppKit

/// 极简 Markdown 语法高亮器，基于正则。
/// 不追求完美，只是给源码模式一个可读的视觉效果。
final class MarkdownHighlighter {

    private struct Rule {
        let regex: NSRegularExpression
        let color: NSColor
        let bold: Bool
        let italic: Bool
    }

    private let rules: [Rule]
    private let cjkRegex: NSRegularExpression

    init() {
        // 颜色取自 Xcode dark theme，浅色模式下也能看
        let headingColor   = NSColor.systemBlue
        let emphasisColor  = NSColor.systemPurple
        let codeColor      = NSColor.systemPink
        let linkColor      = NSColor.systemTeal
        let quoteColor     = NSColor.systemGray
        let listColor      = NSColor.systemOrange

        func re(_ p: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
            return (try? NSRegularExpression(pattern: p, options: options))
                ?? NSRegularExpression()
        }

        cjkRegex = re("[\\u{2E80}-\\u{2EFF}\\u{2F00}-\\u{2FDF}\\u{3000}-\\u{303F}\\u{3400}-\\u{4DBF}\\u{4E00}-\\u{9FFF}\\u{F900}-\\u{FAFF}\\u{FE30}-\\u{FE4F}\\u{FF00}-\\u{FFEF}]+")

        rules = [
            // 标题 (# 到 ######)
            Rule(regex: re("^#{1,6} .*$", options: [.anchorsMatchLines]),
                 color: headingColor, bold: true, italic: false),
            // 引用块
            Rule(regex: re("^>.*$", options: [.anchorsMatchLines]),
                 color: quoteColor, bold: false, italic: true),
            // 列表项 - * + 或数字
            Rule(regex: re("^\\s*([-*+]|\\d+\\.)\\s", options: [.anchorsMatchLines]),
                 color: listColor, bold: true, italic: false),
            // 代码块围栏 ```
            Rule(regex: re("^```.*$", options: [.anchorsMatchLines]),
                 color: codeColor, bold: false, italic: false),
            // 行内代码 `xxx`
            Rule(regex: re("`[^`\\n]+`"),
                 color: codeColor, bold: false, italic: false),
            // 粗体 **xxx**
            Rule(regex: re("\\*\\*[^*\\n]+\\*\\*"),
                 color: emphasisColor, bold: true, italic: false),
            // 斜体 *xxx* (避免和粗体冲突，简单处理)
            Rule(regex: re("(?<!\\*)\\*[^*\\n]+\\*(?!\\*)"),
                 color: emphasisColor, bold: false, italic: true),
            // 链接 [text](url)
            Rule(regex: re("\\[[^\\]\\n]+\\]\\([^)\\n]+\\)"),
                 color: linkColor, bold: false, italic: false),
            // 图片 ![alt](url)
            Rule(regex: re("!\\[[^\\]\\n]*\\]\\([^)\\n]+\\)"),
                 color: linkColor, bold: false, italic: false),
            // 删除线 ~~xxx~~
            Rule(regex: re("~~[^~\\n]+~~"),
                 color: quoteColor, bold: false, italic: false),
        ]
    }

    func apply(to storage: NSTextStorage) {
        let text = storage.string
        let full = NSRange(location: 0, length: (text as NSString).length)
        apply(to: storage, range: full)
    }

    /// Applies syntax attributes only inside complete affected paragraphs.
    /// Callers reset base attributes in the same range before invoking this method.
    func apply(to storage: NSTextStorage, range requestedRange: NSRange) {
        let text = storage.string
        let nsText = text as NSString
        let range = Self.expandedHighlightRange(for: requestedRange, in: nsText)
        guard range.length > 0 else { return }

        // Clear old links in the processed range so deleting Markdown delimiters
        // cannot leave a stale clickable attribute behind.
        storage.removeAttribute(.link, range: range)

        let typography = TypographyPreferences.shared

        for rule in rules {
            rule.regex.enumerateMatches(in: text, options: [], range: range) { match, _, _ in
                guard let r = match?.range else { return }
                storage.addAttribute(.foregroundColor, value: rule.color, range: r)
                if rule.bold || rule.italic {
                    let font = typography.makeSourceBaseFont(bold: rule.bold, italic: rule.italic)
                    storage.addAttribute(.font, value: font, range: r)
                }
            }
        }

        if typography.usesDistinctSourceChineseSize {
            applyChineseFontAttributes(to: storage, in: text, range: range, typography: typography)
        }

        // 给 [text](url) 形式的链接加 .link 属性，让 NSTextView 原生支持 cmd+click。
        // 注意：这一步独立于上面的着色规则。
        applyLinkAttributes(to: storage, in: text, range: range)
    }

    private func applyChineseFontAttributes(
        to storage: NSTextStorage,
        in text: String,
        range: NSRange,
        typography: TypographyPreferences
    ) {
        cjkRegex.enumerateMatches(in: text, options: [], range: range) { match, _, _ in
            guard let matchRange = match?.range, matchRange.length > 0 else { return }
            var cursor = matchRange.location
            let end = NSMaxRange(matchRange)
            while cursor < end {
                var effective = NSRange(location: 0, length: 0)
                let existing = storage.attribute(.font, at: cursor, longestEffectiveRange: &effective, in: NSRange(location: cursor, length: end - cursor)) as? NSFont
                let spanLength = max(1, min(end, NSMaxRange(effective)) - cursor)
                let span = NSRange(location: cursor, length: spanLength)
                let traits = existing?.fontDescriptor.symbolicTraits ?? []
                let chineseFont = typography.makeSourceChineseFont(
                    bold: traits.contains(.bold),
                    italic: traits.contains(.italic)
                )
                storage.addAttribute(.font, value: chineseFont, range: span)
                cursor += spanLength
            }
        }
    }

    /// Expands edits to paragraph boundaries. This covers line joins caused by
    /// deleting a newline and whole multi-line paste regions without scanning
    /// the rest of the document.
    static func expandedHighlightRange(for requestedRange: NSRange, in text: NSString) -> NSRange {
        let length = text.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }

        let location = min(max(0, requestedRange.location), length)
        let available = max(0, length - location)
        let requestedLength = min(max(0, requestedRange.length), available)
        if location == length {
            return text.paragraphRange(for: NSRange(location: length - 1, length: 0))
        }
        return text.paragraphRange(for: NSRange(location: location, length: requestedLength))
    }

    private func applyLinkAttributes(to storage: NSTextStorage, in text: String, range: NSRange) {
        // 匹配 [text](url) ，捕获 url
        guard let linkRegex = try? NSRegularExpression(
            pattern: "\\[[^\\]\\n]+\\]\\(([^)\\n\\s]+)(?:\\s+\"[^\"]*\")?\\)"
        ) else { return }
        linkRegex.enumerateMatches(in: text, options: [], range: range) { match, _, _ in
            guard let m = match, m.numberOfRanges >= 2 else { return }
            let urlRange = m.range(at: 1)
            guard urlRange.location != NSNotFound else { return }
            var urlString = (text as NSString).substring(with: urlRange)
            // 没有 scheme 时补 https://，与预览模式 normalizeHref 逻辑一致
            if urlString.range(of: "^[a-zA-Z][a-zA-Z0-9+\\-.]*:", options: .regularExpression) == nil,
               !urlString.hasPrefix("#") {
                if urlString.hasPrefix("//") {
                    urlString = "https:" + urlString
                } else {
                    urlString = "https://" + urlString
                }
            }
            guard let url = URL(string: urlString) else { return }
            storage.addAttribute(.link, value: url, range: m.range)
        }
    }
}
