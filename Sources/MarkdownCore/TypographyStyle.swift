import Foundation

public struct PreviewTypography: Equatable, Sendable {
    public static let defaultLatinFont = "Avenir Next"
    public static let defaultChineseFont = "PingFang SC"
    public static let defaultFontSize: Double = 15
    public static let minimumFontSize: Double = 10
    public static let maximumFontSize: Double = 32

    public var latinFont: String
    public var chineseFont: String
    public var chineseRegularPostScriptName: String?
    public var chineseBoldPostScriptName: String?
    public var latinFontSize: Double
    public var chineseFontSize: Double

    public init(
        latinFont: String = Self.defaultLatinFont,
        chineseFont: String = Self.defaultChineseFont,
        chineseRegularPostScriptName: String? = nil,
        chineseBoldPostScriptName: String? = nil,
        latinFontSize: Double = Self.defaultFontSize,
        chineseFontSize: Double = Self.defaultFontSize
    ) {
        let trimmedLatin = latinFont.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedChinese = chineseFont.trimmingCharacters(in: .whitespacesAndNewlines)
        self.latinFont = trimmedLatin.isEmpty ? Self.defaultLatinFont : trimmedLatin
        self.chineseFont = trimmedChinese.isEmpty ? Self.defaultChineseFont : trimmedChinese
        self.chineseRegularPostScriptName = chineseRegularPostScriptName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.chineseBoldPostScriptName = chineseBoldPostScriptName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.latinFontSize = Self.clampedFontSize(latinFontSize)
        self.chineseFontSize = Self.clampedFontSize(chineseFontSize)
    }

    public static func clampedFontSize(_ size: Double) -> Double {
        let rounded = size.rounded()
        return min(max(rounded, minimumFontSize), maximumFontSize)
    }

    /// Generates the dynamic stylesheet for preview typography.
    /// Uses dedicated `@font-face` rules with `unicode-range` and `size-adjust` so Chinese
    /// characters can use an independent font family and size without modifying DOM structure.
    public func stylesheet() -> String {
        let escapedLatin = Self.cssQuotedString(latinFont)
        let escapedChinese = Self.cssQuotedString(chineseFont)
        let baseSize = latinFontSize
        let sizeAdjustPercent = (chineseFontSize / latinFontSize) * 100.0
        let sizeAdjustLiteral = String(format: "%.2f", sizeAdjustPercent)
        let codeSize = max(11.0, (baseSize - 2.0).rounded())
        let cjkFaceName = "AropytCJKFont"
        let cjkRange = "U+2E80-2EFF, U+2F00-2FDF, U+3000-303F, U+3400-4DBF, U+4E00-9FFF, U+F900-FAFF, U+FE30-FE4F, U+FF00-FFEF, U+20000-2A6DF"

        let regularSrc = Self.localFontSourceList([chineseRegularPostScriptName, chineseFont])
        let boldSrc = Self.localFontSourceList([chineseBoldPostScriptName, chineseRegularPostScriptName, chineseFont])

        return """
        @font-face {
            font-family: "\(cjkFaceName)";
            src: \(regularSrc);
            font-weight: 100 599;
            size-adjust: \(sizeAdjustLiteral)%;
            unicode-range: \(cjkRange);
        }
        @font-face {
            font-family: "\(cjkFaceName)";
            src: \(boldSrc);
            font-weight: 600 900;
            size-adjust: \(sizeAdjustLiteral)%;
            unicode-range: \(cjkRange);
        }
        body,
        .markdown-body {
            font-family: "\(cjkFaceName)", "\(escapedLatin)", "\(escapedChinese)", -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif;
            font-size: \(Int(baseSize))px;
            line-height: 1.6;
        }
        .markdown-body pre code,
        .markdown-body pre code.hljs,
        .aropyt-code-line-numbers {
            font-size: \(Int(codeSize))px;
        }
        """
    }

    private static func localFontSourceList(_ names: [String?]) -> String {
        var seen = Set<String>()
        var sources: [String] = []
        for raw in names {
            guard let raw else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            sources.append("local(\"\(cssQuotedString(trimmed))\")")
        }
        return sources.joined(separator: ", ")
    }

    private static func cssQuotedString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
