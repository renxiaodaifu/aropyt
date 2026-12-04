import AppKit

/// 极简 Markdown 语法高亮器，基于正则。
/// 不追求完美，只是给源码模式一个可读的视觉效果。
final class MarkdownHighlighter {

    /// 克制的 GitHub / Typora 风格源码配色，按浅色 / 深色外观动态解析。
    enum Palette {
        static let heading = dynamicColor(
            light: NSColor(srgbRed: 0.020, green: 0.314, blue: 0.682, alpha: 1.0), // #0550AE
            dark:  NSColor(srgbRed: 0.475, green: 0.753, blue: 1.000, alpha: 1.0)  // #79C0FF
        )
        static let emphasis = NSColor.textColor
        static let code = dynamicColor(
            light: NSColor(srgbRed: 0.584, green: 0.220, blue: 0.000, alpha: 1.0), // #953800
            dark:  NSColor(srgbRed: 0.886, green: 0.659, blue: 0.420, alpha: 1.0)  // #E2A86B
        )
        static let link = dynamicColor(
            light: NSColor(srgbRed: 0.035, green: 0.412, blue: 0.855, alpha: 1.0), // #0969DA
            dark:  NSColor(srgbRed: 0.345, green: 0.651, blue: 1.000, alpha: 1.0)  // #58A6FF
        )
        static let quote = dynamicColor(
            light: NSColor(srgbRed: 0.341, green: 0.376, blue: 0.416, alpha: 1.0), // #57606A
            dark:  NSColor(srgbRed: 0.545, green: 0.580, blue: 0.620, alpha: 1.0)  // #8B949E
        )
        static let list = dynamicColor(
            light: NSColor(srgbRed: 0.290, green: 0.435, blue: 0.647, alpha: 1.0), // #4A6FA5
            dark:  NSColor(srgbRed: 0.482, green: 0.620, blue: 0.769, alpha: 1.0)  // #7B9EC4
        )
        static let syntax = dynamicColor(
            light: NSColor(srgbRed: 0.545, green: 0.580, blue: 0.620, alpha: 1.0), // #8B949E
            dark:  NSColor(srgbRed: 0.431, green: 0.463, blue: 0.506, alpha: 1.0)  // #6E7681
        )

        private static func dynamicColor(light: NSColor, dark: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            }
        }
    }

    private struct Rule {
        let regex: NSRegularExpression
        let color: NSColor
        let bold: Bool
        let italic: Bool
        let delimiterGroups: [Int]

        init(
            regex: NSRegularExpression,
            color: NSColor,
            bold: Bool,
            italic: Bool,
            delimiterGroups: [Int] = []
        ) {
            self.regex = regex
            self.color = color
            self.bold = bold
            self.italic = italic
            self.delimiterGroups = delimiterGroups
        }
    }

    private let rules: [Rule]
    private let cjkRegex: NSRegularExpression

    init() {
        func re(_ p: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
            return (try? NSRegularExpression(pattern: p, options: options))
                ?? NSRegularExpression()
        }

        cjkRegex = re("[\\u{2E80}-\\u{2EFF}\\u{2F00}-\\u{2FDF}\\u{3000}-\\u{303F}\\u{3400}-\\u{4DBF}\\u{4E00}-\\u{9FFF}\\u{F900}-\\u{FAFF}\\u{FE30}-\\u{FE4F}\\u{FF00}-\\u{FFEF}]+")

        rules = [
            // 标题 (# 到 ######)
            Rule(regex: re("^(#{1,6})( .*)$", options: [.anchorsMatchLines]),
                 color: Palette.heading, bold: true, italic: false, delimiterGroups: [1]),
            // 引用块
            Rule(regex: re("^(>)(.*)$", options: [.anchorsMatchLines]),
                 color: Palette.quote, bold: false, italic: true, delimiterGroups: [1]),
            // 列表项 - * + 或数字
            Rule(regex: re("^\\s*([-*+]|\\d+\\.)\\s", options: [.anchorsMatchLines]),
                 color: Palette.list, bold: true, italic: false),
            // 代码块围栏 ```
            Rule(regex: re("^```.*$", options: [.anchorsMatchLines]),
                 color: Palette.syntax, bold: false, italic: false),
            // 行内代码 `xxx`
            Rule(regex: re("(`)([^`\\n]+)(`)"),
                 color: Palette.code, bold: false, italic: false, delimiterGroups: [1, 3]),
            // 粗体 **xxx**
            Rule(regex: re("(\\*\\*)([^*\\n]+)(\\*\\*)"),
                 color: Palette.emphasis, bold: true, italic: false, delimiterGroups: [1, 3]),
            // 斜体 *xxx* (避免和粗体冲突，简单处理)
            Rule(regex: re("(?<!\\*)(\\*)([^*\\n]+)(\\*)(?!\\*)"),
                 color: Palette.emphasis, bold: false, italic: true, delimiterGroups: [1, 3]),
            // 链接 [text](url)
            Rule(regex: re("(\\[)([^\\]\\n]+)(\\]\\([^)\\n]+\\))"),
                 color: Palette.link, bold: false, italic: false, delimiterGroups: [1, 3]),
            // 图片 ![alt](url)
            Rule(regex: re("(!\\[)([^\\]\\n]*)(\\]\\([^)\\n]+\\))"),
                 color: Palette.link, bold: false, italic: false, delimiterGroups: [1, 3]),
            // 删除线 ~~xxx~~
            Rule(regex: re("(~~)([^~\\n]+)(~~)"),
                 color: Palette.quote, bold: false, italic: false, delimiterGroups: [1, 3]),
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
                guard let match else { return }
                let r = match.range
                storage.addAttribute(.foregroundColor, value: rule.color, range: r)
                if rule.bold || rule.italic {
                    let font = typography.makeSourceBaseFont(bold: rule.bold, italic: rule.italic)
                    storage.addAttribute(.font, value: font, range: r)
                }
                for groupIndex in rule.delimiterGroups where groupIndex < match.numberOfRanges {
                    let delimiterRange = match.range(at: groupIndex)
                    if delimiterRange.location != NSNotFound, delimiterRange.length > 0 {
                        storage.addAttribute(.foregroundColor, value: Palette.syntax, range: delimiterRange)
                    }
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
