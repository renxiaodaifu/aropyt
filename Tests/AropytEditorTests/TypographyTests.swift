import AppKit
import Foundation
import Testing
@testable import AropytEditor
@testable import MarkdownCore

@Suite("Typography and Settings Fixes")
struct TypographyTests {

    @Test func previewTypographyGeneratesIndependentChineseFontAndSizeAdjust() {
        let typography = PreviewTypography(
            latinFont: "Avenir Next",
            chineseFont: "PingFang SC",
            latinFontSize: 16,
            chineseFontSize: 18
        )
        let css = typography.stylesheet()

        #expect(css.contains(#"font-family: "AropytCJKFont", "Avenir Next", "PingFang SC""#))
        #expect(css.contains("font-size: 16px;"))
        #expect(css.contains("size-adjust: 112.50%;"))
        #expect(css.contains("unicode-range:"))
        #expect(css.contains("font-size: 14px;"))
    }

    @Test func previewTypographyClampsFontSizesToValidRange() {
        let low = PreviewTypography(latinFontSize: 2, chineseFontSize: 9)
        let high = PreviewTypography(latinFontSize: 99, chineseFontSize: 40)

        #expect(low.latinFontSize == PreviewTypography.minimumFontSize)
        #expect(low.chineseFontSize == PreviewTypography.minimumFontSize)
        #expect(high.latinFontSize == PreviewTypography.maximumFontSize)
        #expect(high.chineseFontSize == PreviewTypography.maximumFontSize)
    }

    @Test func typographyPreferencesAdjustsOnlyActiveModeAndClamps() {
        let suiteName = "AropytEditorTests.Typography.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = TypographyPreferences(defaults: defaults)
        #expect(prefs.previewLatinFont == "Avenir Next")
        #expect(prefs.previewChineseFont == "PingFang SC")
        #expect(prefs.sourceLatinFont == "Menlo")
        #expect(prefs.sourceChineseFont == "PingFang SC")
        #expect(prefs.previewLatinFontSize == 15)
        #expect(prefs.previewChineseFontSize == 15)
        #expect(prefs.sourceLatinFontSize == 15)
        #expect(prefs.sourceChineseFontSize == 15)

        prefs.previewChineseFontSize = 17
        #expect(prefs.adjustFontSize(for: .preview, delta: 1) == true)
        #expect(prefs.previewLatinFontSize == 16)
        #expect(prefs.previewChineseFontSize == 18)
        // Source mode stays untouched.
        #expect(prefs.sourceLatinFontSize == 15)
        #expect(prefs.sourceChineseFontSize == 15)

        // Clamp at lower bound.
        prefs.sourceLatinFontSize = 10
        prefs.sourceChineseFontSize = 10
        #expect(prefs.canDecreaseFontSize(for: .source) == false)
        #expect(prefs.adjustFontSize(for: .source, delta: -1) == false)

        // Clamp at upper bound.
        prefs.previewLatinFontSize = 32
        prefs.previewChineseFontSize = 32
        #expect(prefs.canIncreaseFontSize(for: .preview) == false)
        #expect(prefs.adjustFontSize(for: .preview, delta: 1) == false)

        #expect(prefs.resetFontSize(for: .preview) == true)
        #expect(prefs.previewLatinFontSize == 15)
        #expect(prefs.previewChineseFontSize == 15)
    }

    @MainActor
    @Test func sourceModeAlignsContentWidthAccountingForLineNumberRuler() {
        _ = NSApplication.shared
        let vc = SourceViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = vc
        vc.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 600)
        vc.setText("Hello world\nSecond line")
        (vc.view as? NSScrollView)?.tile()
        vc.view.layoutSubtreeIfNeeded()
        vc.viewDidLayout()

        let scrollView = vc.view as? NSScrollView
        let clipWidth = scrollView?.contentView.bounds.width ?? 0
        let clipInsets = scrollView?.contentView.contentInsets ?? NSEdgeInsets()
        let effectiveContentWidth = clipWidth - clipInsets.left - clipInsets.right
        let rulerWidth = vc.editorLineNumberRulerThickness
        #expect(rulerWidth > 0)
        #expect(abs((effectiveContentWidth + rulerWidth) - 1200) <= 2)

        let inset = vc.editorTextContainerInset.width
        let visibleTextWidth = effectiveContentWidth - inset * 2
        #expect(abs(visibleTextWidth - CGFloat(PreviewLayoutMetrics.maximumContentWidth)) <= 1)
    }

    @MainActor
    @Test func themeEnglishLanguageCardRendersFixedABCLabel() {
        let vc = ThemeTabViewController()
        _ = vc.view
        vc.view.layoutSubtreeIfNeeded()

        var allLabels: [NSTextField] = []
        func collect(_ view: NSView) {
            if let tf = view as? NSTextField { allLabels.append(tf) }
            for sub in view.subviews { collect(sub) }
        }
        collect(vc.view)

        #expect(allLabels.contains { $0.stringValue == "ABC" })
    }

    @MainActor
    @Test func aboutTabPermissionBodyLabelsWrapWithoutTruncation() {
        let vc = AboutTabViewController()
        vc.view.frame = NSRect(x: 0, y: 0, width: 560, height: 460)
        vc.view.layoutSubtreeIfNeeded()

        var wrappingLabels: [NSTextField] = []
        func collect(_ view: NSView) {
            if let tf = view as? NSTextField, tf.maximumNumberOfLines == 0, tf.font?.pointSize == 12 {
                wrappingLabels.append(tf)
            }
            for sub in view.subviews { collect(sub) }
        }
        collect(vc.view)

        #expect(wrappingLabels.count == 4)
        for label in wrappingLabels {
            #expect(label.lineBreakMode == .byWordWrapping)
            #expect(label.preferredMaxLayoutWidth > 300)
        }
    }
}
