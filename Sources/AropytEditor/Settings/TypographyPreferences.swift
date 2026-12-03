import AppKit
import Foundation
import MarkdownCore

enum EditorTypographyMode {
    case preview
    case source
}

final class TypographyPreferences {
    static let shared = TypographyPreferences()
    static let didChangeNotification = Notification.Name(
        "AropytEditor.TypographyPreferences.didChange"
    )

    static let defaultPreviewLatinFont = PreviewTypography.defaultLatinFont
    static let defaultPreviewChineseFont = PreviewTypography.defaultChineseFont
    static let defaultSourceLatinFont = "Menlo"
    static let defaultSourceChineseFont = "PingFang SC"
    static let defaultFontSize = PreviewTypography.defaultFontSize
    static let minimumFontSize = PreviewTypography.minimumFontSize
    static let maximumFontSize = PreviewTypography.maximumFontSize
    static let fontSizeStep: Double = 1

    private enum Key {
        static let previewLatinFont = "AropytEditor.typography.preview.latinFont"
        static let previewChineseFont = "AropytEditor.typography.preview.chineseFont"
        static let previewLatinFontSize = "AropytEditor.typography.preview.latinFontSize"
        static let previewChineseFontSize = "AropytEditor.typography.preview.chineseFontSize"
        static let sourceLatinFont = "AropytEditor.typography.source.latinFont"
        static let sourceChineseFont = "AropytEditor.typography.source.chineseFont"
        static let sourceLatinFontSize = "AropytEditor.typography.source.latinFontSize"
        static let sourceChineseFontSize = "AropytEditor.typography.source.chineseFontSize"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var previewLatinFont: String {
        get { fontValue(forKey: Key.previewLatinFont, default: Self.defaultPreviewLatinFont) }
        set { setFont(newValue, forKey: Key.previewLatinFont, default: Self.defaultPreviewLatinFont, oldValue: previewLatinFont) }
    }

    var previewChineseFont: String {
        get { fontValue(forKey: Key.previewChineseFont, default: Self.defaultPreviewChineseFont) }
        set { setFont(newValue, forKey: Key.previewChineseFont, default: Self.defaultPreviewChineseFont, oldValue: previewChineseFont) }
    }

    var previewLatinFontSize: Double {
        get { sizeValue(forKey: Key.previewLatinFontSize, default: Self.defaultFontSize) }
        set { setSize(newValue, forKey: Key.previewLatinFontSize, oldValue: previewLatinFontSize) }
    }

    var previewChineseFontSize: Double {
        get { sizeValue(forKey: Key.previewChineseFontSize, default: Self.defaultFontSize) }
        set { setSize(newValue, forKey: Key.previewChineseFontSize, oldValue: previewChineseFontSize) }
    }

    var sourceLatinFont: String {
        get { fontValue(forKey: Key.sourceLatinFont, default: Self.defaultSourceLatinFont) }
        set { setFont(newValue, forKey: Key.sourceLatinFont, default: Self.defaultSourceLatinFont, oldValue: sourceLatinFont) }
    }

    var sourceChineseFont: String {
        get { fontValue(forKey: Key.sourceChineseFont, default: Self.defaultSourceChineseFont) }
        set { setFont(newValue, forKey: Key.sourceChineseFont, default: Self.defaultSourceChineseFont, oldValue: sourceChineseFont) }
    }

    var sourceLatinFontSize: Double {
        get { sizeValue(forKey: Key.sourceLatinFontSize, default: Self.defaultFontSize) }
        set { setSize(newValue, forKey: Key.sourceLatinFontSize, oldValue: sourceLatinFontSize) }
    }

    var sourceChineseFontSize: Double {
        get { sizeValue(forKey: Key.sourceChineseFontSize, default: Self.defaultFontSize) }
        set { setSize(newValue, forKey: Key.sourceChineseFontSize, oldValue: sourceChineseFontSize) }
    }

    func previewTypography() -> PreviewTypography {
        let regularPS = Self.postScriptName(forFamily: previewChineseFont, bold: false)
        let boldPS = Self.postScriptName(forFamily: previewChineseFont, bold: true)
        return PreviewTypography(
            latinFont: previewLatinFont,
            chineseFont: previewChineseFont,
            chineseRegularPostScriptName: regularPS,
            chineseBoldPostScriptName: boldPS,
            latinFontSize: previewLatinFontSize,
            chineseFontSize: previewChineseFontSize
        )
    }

    /// Builds the base source editor font with a cascade fallback to the configured Chinese font.
    func makeSourceBaseFont(bold: Bool = false, italic: Bool = false) -> NSFont {
        let size = CGFloat(sourceLatinFontSize)
        let latin = Self.resolvedFont(
            family: sourceLatinFont,
            size: size,
            bold: bold,
            italic: italic,
            fallback: NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        )
        let chineseFallback = Self.resolvedFont(
            family: sourceChineseFont,
            size: CGFloat(sourceChineseFontSize),
            bold: bold,
            italic: italic,
            fallback: NSFont.systemFont(ofSize: CGFloat(sourceChineseFontSize), weight: bold ? .bold : .regular)
        )
        let descriptor = latin.fontDescriptor.addingAttributes([
            .cascadeList: [chineseFallback.fontDescriptor],
        ])
        return NSFont(descriptor: descriptor, size: size) ?? latin
    }

    /// Builds the Chinese font for source mode when Chinese and Latin sizes differ.
    func makeSourceChineseFont(bold: Bool = false, italic: Bool = false) -> NSFont {
        let size = CGFloat(sourceChineseFontSize)
        return Self.resolvedFont(
            family: sourceChineseFont,
            size: size,
            bold: bold,
            italic: italic,
            fallback: NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        )
    }

    var usesDistinctSourceChineseSize: Bool {
        abs(sourceChineseFontSize - sourceLatinFontSize) > 0.01
    }

    @discardableResult
    func adjustFontSize(for mode: EditorTypographyMode, delta: Double) -> Bool {
        switch mode {
        case .preview:
            let newLatin = PreviewTypography.clampedFontSize(previewLatinFontSize + delta)
            let newChinese = PreviewTypography.clampedFontSize(previewChineseFontSize + delta)
            guard newLatin != previewLatinFontSize || newChinese != previewChineseFontSize else {
                return false
            }
            defaults.set(newLatin, forKey: Key.previewLatinFontSize)
            defaults.set(newChinese, forKey: Key.previewChineseFontSize)
            postDidChange()
            return true
        case .source:
            let newLatin = PreviewTypography.clampedFontSize(sourceLatinFontSize + delta)
            let newChinese = PreviewTypography.clampedFontSize(sourceChineseFontSize + delta)
            guard newLatin != sourceLatinFontSize || newChinese != sourceChineseFontSize else {
                return false
            }
            defaults.set(newLatin, forKey: Key.sourceLatinFontSize)
            defaults.set(newChinese, forKey: Key.sourceChineseFontSize)
            postDidChange()
            return true
        }
    }

    func canIncreaseFontSize(for mode: EditorTypographyMode) -> Bool {
        switch mode {
        case .preview:
            return previewLatinFontSize < Self.maximumFontSize || previewChineseFontSize < Self.maximumFontSize
        case .source:
            return sourceLatinFontSize < Self.maximumFontSize || sourceChineseFontSize < Self.maximumFontSize
        }
    }

    func canDecreaseFontSize(for mode: EditorTypographyMode) -> Bool {
        switch mode {
        case .preview:
            return previewLatinFontSize > Self.minimumFontSize || previewChineseFontSize > Self.minimumFontSize
        case .source:
            return sourceLatinFontSize > Self.minimumFontSize || sourceChineseFontSize > Self.minimumFontSize
        }
    }

    @discardableResult
    func resetFontSize(for mode: EditorTypographyMode) -> Bool {
        switch mode {
        case .preview:
            guard previewLatinFontSize != Self.defaultFontSize || previewChineseFontSize != Self.defaultFontSize else {
                return false
            }
            defaults.set(Self.defaultFontSize, forKey: Key.previewLatinFontSize)
            defaults.set(Self.defaultFontSize, forKey: Key.previewChineseFontSize)
            postDidChange()
            return true
        case .source:
            guard sourceLatinFontSize != Self.defaultFontSize || sourceChineseFontSize != Self.defaultFontSize else {
                return false
            }
            defaults.set(Self.defaultFontSize, forKey: Key.sourceLatinFontSize)
            defaults.set(Self.defaultFontSize, forKey: Key.sourceChineseFontSize)
            postDidChange()
            return true
        }
    }

    func resetAll() {
        defaults.removeObject(forKey: Key.previewLatinFont)
        defaults.removeObject(forKey: Key.previewChineseFont)
        defaults.removeObject(forKey: Key.previewLatinFontSize)
        defaults.removeObject(forKey: Key.previewChineseFontSize)
        defaults.removeObject(forKey: Key.sourceLatinFont)
        defaults.removeObject(forKey: Key.sourceChineseFont)
        defaults.removeObject(forKey: Key.sourceLatinFontSize)
        defaults.removeObject(forKey: Key.sourceChineseFontSize)
        postDidChange()
    }

    private func fontValue(forKey key: String, default defaultValue: String) -> String {
        guard let stored = defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !stored.isEmpty else {
            return defaultValue
        }
        return stored
    }

    private func setFont(_ newValue: String, forKey key: String, default defaultValue: String, oldValue: String) {
        let normalized = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = normalized.isEmpty ? defaultValue : normalized
        guard effective != oldValue else { return }
        defaults.set(effective, forKey: key)
        postDidChange()
    }

    private func sizeValue(forKey key: String, default defaultValue: Double) -> Double {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return PreviewTypography.clampedFontSize(defaults.double(forKey: key))
    }

    private func setSize(_ newValue: Double, forKey key: String, oldValue: Double) {
        let clamped = PreviewTypography.clampedFontSize(newValue)
        guard clamped != oldValue else { return }
        defaults.set(clamped, forKey: key)
        postDidChange()
    }

    private func postDidChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private static func resolvedFont(
        family: String,
        size: CGFloat,
        bold: Bool,
        italic: Bool,
        fallback: NSFont
    ) -> NSFont {
        let manager = NSFontManager.shared
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        let weight = bold ? 9 : 5
        if let font = manager.font(withFamily: family, traits: traits, weight: weight, size: size) {
            return font
        }
        if let base = manager.font(withFamily: family, traits: [], weight: 5, size: size) {
            var symbolic: NSFontDescriptor.SymbolicTraits = []
            if bold { symbolic.insert(.bold) }
            if italic { symbolic.insert(.italic) }
            if !symbolic.isEmpty {
                let descriptor = base.fontDescriptor.withSymbolicTraits(symbolic)
                if let styled = NSFont(descriptor: descriptor, size: size) {
                    return styled
                }
            }
            return base
        }
        if italic {
            let descriptor = fallback.fontDescriptor.withSymbolicTraits(.italic)
            return NSFont(descriptor: descriptor, size: size) ?? fallback
        }
        return fallback
    }

    private static func postScriptName(forFamily family: String, bold: Bool) -> String? {
        let manager = NSFontManager.shared
        let traits: NSFontTraitMask = bold ? [.boldFontMask] : []
        let weight = bold ? 9 : 5
        if let font = manager.font(withFamily: family, traits: traits, weight: weight, size: 15) {
            return font.fontName
        }
        return nil
    }
}
