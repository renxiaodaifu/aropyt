import AppKit
import Testing
@testable import AropytEditor

@Suite("Markdown highlighter")
struct MarkdownHighlighterTests {
    @Test @MainActor func partialHighlightCoversHeadingAndLinkWithoutTouchingOtherParagraphs() {
        let text = "# Heading\nplain sentinel\n[OpenAI](openai.com)\n"
        let storage = NSTextStorage(string: text)
        let sentinelRange = (text as NSString).range(of: "plain sentinel")
        storage.addAttribute(.backgroundColor, value: NSColor.systemRed, range: sentinelRange)

        let highlighter = MarkdownHighlighter()
        let headingRange = (text as NSString).range(of: "Heading")
        let linkRange = (text as NSString).range(of: "[OpenAI]")
        highlighter.apply(to: storage, range: headingRange)
        highlighter.apply(to: storage, range: linkRange)

        #expect(storage.attribute(.foregroundColor, at: headingRange.location, effectiveRange: nil) as? NSColor == MarkdownHighlighter.Palette.heading)
        #expect(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == MarkdownHighlighter.Palette.syntax)
        #expect(storage.attribute(.link, at: linkRange.location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.backgroundColor, at: sentinelRange.location, effectiveRange: nil) as? NSColor == NSColor.systemRed)
    }

    @Test @MainActor func emphasisUsesBodyTextColorAndMutesMarkdownDelimiters() {
        let text = "plain **bold** and *italic* and `code`\n"
        let nsText = text as NSString
        let storage = NSTextStorage(string: text)

        MarkdownHighlighter().apply(to: storage)

        let boldWord = nsText.range(of: "bold")
        let boldMarker = nsText.range(of: "**")
        let italicWord = nsText.range(of: "italic")
        let codeWord = nsText.range(of: "code")
        let codeMarker = nsText.range(of: "`")

        #expect(storage.attribute(.foregroundColor, at: boldWord.location, effectiveRange: nil) as? NSColor == NSColor.textColor)
        #expect(storage.attribute(.foregroundColor, at: boldMarker.location, effectiveRange: nil) as? NSColor == MarkdownHighlighter.Palette.syntax)
        #expect(storage.attribute(.foregroundColor, at: italicWord.location, effectiveRange: nil) as? NSColor == NSColor.textColor)
        #expect(storage.attribute(.foregroundColor, at: codeWord.location, effectiveRange: nil) as? NSColor == MarkdownHighlighter.Palette.code)
        #expect(storage.attribute(.foregroundColor, at: codeMarker.location, effectiveRange: nil) as? NSColor == MarkdownHighlighter.Palette.syntax)

        let boldFont = storage.attribute(.font, at: boldWord.location, effectiveRange: nil) as? NSFont
        let italicFont = storage.attribute(.font, at: italicWord.location, effectiveRange: nil) as? NSFont
        #expect(boldFont?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect(italicFont?.fontDescriptor.symbolicTraits.contains(.italic) == true)
    }

    @Test @MainActor func paletteResolvesDistinctColorsForLightAndDarkAppearances() {
        let light = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!

        func resolve(_ color: NSColor, in appearance: NSAppearance) -> NSColor {
            var resolved = color
            appearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB) ?? color
            }
            return resolved
        }

        let dynamicColors = [
            MarkdownHighlighter.Palette.heading,
            MarkdownHighlighter.Palette.code,
            MarkdownHighlighter.Palette.link,
            MarkdownHighlighter.Palette.quote,
            MarkdownHighlighter.Palette.list,
            MarkdownHighlighter.Palette.syntax,
        ]
        for color in dynamicColors {
            #expect(resolve(color, in: light) != resolve(color, in: dark))
        }
    }

    @Test func rangeExpansionHandlesMultilinePasteAndDeletedNewline() {
        let text = "first line\nsecond line\nthird line" as NSString
        let multiline = MarkdownHighlighter.expandedHighlightRange(
            for: NSRange(location: 3, length: 15),
            in: text
        )
        #expect(text.substring(with: multiline) == "first line\nsecond line\n")

        let joined = "first linesecond line\nthird line" as NSString
        let deletion = MarkdownHighlighter.expandedHighlightRange(
            for: NSRange(location: 10, length: 0),
            in: joined
        )
        #expect(joined.substring(with: deletion) == "first linesecond line\n")
    }

    @Test @MainActor func rehighlightingRemovedLinkClearsStaleAttribute() {
        let storage = NSTextStorage(string: "plain text\n")
        let full = NSRange(location: 0, length: storage.length)
        storage.addAttribute(.link, value: URL(string: "https://example.com")!, range: full)

        MarkdownHighlighter().apply(to: storage, range: full)

        #expect(storage.attribute(.link, at: 0, effectiveRange: nil) == nil)
    }

    @Test @MainActor func localEditRangeStaysBelowFiftyMilliseconds() {
        let line = "plain text with [link](https://example.com) and **bold**\n"
        let text = String(repeating: line, count: 50_000)
        let storage = NSTextStorage(string: text)
        let target = NSRange(location: (text as NSString).length / 2, length: 1)
        let clock = ContinuousClock()

        let elapsed = clock.measure {
            MarkdownHighlighter().apply(to: storage, range: target)
        }

        #expect(elapsed < .milliseconds(50), "Local highlight took \(elapsed)")
    }

    @Test @MainActor func backgroundBatchStaysBelowOneHundredMilliseconds() {
        let line = "## heading with [link](https://example.com) and **bold**\n"
        let text = String(repeating: line, count: 3_000)
        let storage = NSTextStorage(string: text)
        let batch = NSRange(location: 0, length: min(64 * 1024, storage.length))
        let clock = ContinuousClock()

        let elapsed = clock.measure {
            MarkdownHighlighter().apply(to: storage, range: batch)
        }

        #expect(elapsed < .milliseconds(100), "64 KiB highlight batch took \(elapsed)")
    }
}
