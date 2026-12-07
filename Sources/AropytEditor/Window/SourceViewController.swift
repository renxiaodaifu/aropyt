import AppKit
import MarkdownCore

/// 源码模式：NSTextView + 简单正则语法高亮。
final class SourceViewController: NSViewController, NSTextViewDelegate {

    static let minimumHorizontalTextInset = CGFloat(PreviewLayoutMetrics.horizontalPadding)
    static let horizontalTextInset = minimumHorizontalTextInset
    static let lineHeightMultiple: CGFloat = 1.2

    /// 不要用 lazy var：在 loadView 中通过 helper 创建 NSTextView 后，
    /// 容易出现 scrollView 持有的实例和 self 属性不是同一个的诡异情况。
    /// 改用普通可选属性，loadView 中显式赋值。
    private var textView: NSTextView?
    private var scrollView: NSScrollView?
    private var lineNumberRulerView: SourceLineNumberRulerView?
    private let highlighter = MarkdownHighlighter()
    private let highlightBatchSize = 64 * 1024
    private var highlightGeneration = 0
    private var backgroundHighlightOffset: Int?
    private var pendingEditedRange: NSRange?
    private var pendingReplacementLength = 0
    private var pendingUTF8ByteDelta = 0
    private var pendingLineBreakDelta = 0
    private var isApplyingHighlight = false
    private var currentUTF8ByteCount = 0
    private var currentLineBreakCount = 0
    private var usesProgressiveHighlighting = false

    /// 文本变化回调（用户编辑触发）
    var onTextChanged: ((String) -> Void)?
    var onPasteImage: (() -> Bool)?

    var currentText: String {
        return textView?.string ?? ""
    }

    var editorSelectedRange: NSRange {
        _ = view
        return textView?.selectedRange() ?? NSRange(location: 0, length: 0)
    }

    var editorSelectedText: String? {
        _ = view
        guard let textView else { return nil }
        let range = textView.selectedRange()
        let text = textView.string as NSString
        guard range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        return text.substring(with: range)
    }

    var editorUndoManager: UndoManager? {
        _ = view
        return textView?.undoManager
    }

    func setEditorSelectedRange(_ range: NSRange) {
        _ = view
        textView?.setSelectedRange(range)
    }

    func insertEditorText(_ text: String) {
        _ = view
        textView?.insertText(text, replacementRange: editorSelectedRange)
    }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.translatesAutoresizingMaskIntoConstraints = true

        let contentSize = scroll.contentSize
        let tv = ImagePasteTextView(frame: NSRect(x: 0, y: 0,
                                                  width: contentSize.width,
                                                  height: contentSize.height))
        tv.onPasteImage = { [weak self] in self?.onPasteImage?() ?? false }
        // NSTextView 必备配置 —— 不设这几项可能整片空白
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                            height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.containerSize = NSSize(width: contentSize.width,
                                                 height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainerInset = NSSize(width: Self.minimumHorizontalTextInset, height: 0)
        tv.layoutManager?.allowsNonContiguousLayout = true

        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.usesFontPanel = false
        let baseFont = TypographyPreferences.shared.makeSourceBaseFont()
        tv.font = baseFont
        tv.textColor = NSColor.textColor
        tv.backgroundColor = NSColor.textBackgroundColor
        tv.insertionPointColor = NSColor.textColor
        let paragraphStyle = Self.makeParagraphStyle()
        tv.defaultParagraphStyle = paragraphStyle
        tv.typingAttributes[.font] = baseFont
        tv.typingAttributes[.paragraphStyle] = paragraphStyle
        tv.delegate = self

        scroll.documentView = tv
        let lineNumberRuler = SourceLineNumberRulerView(scrollView: scroll)
        lineNumberRuler.clientView = tv
        lineNumberRuler.onThicknessChanged = { [weak self] in
            self?.updateHorizontalTextInset()
        }
        scroll.verticalRulerView = lineNumberRuler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        self.textView = tv
        self.scrollView = scroll
        self.lineNumberRulerView = lineNumberRuler
        self.view = scroll

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(typographyPreferencesDidChange(_:)),
            name: TypographyPreferences.didChangeNotification,
            object: TypographyPreferences.shared
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func typographyPreferencesDidChange(_ notification: Notification) {
        applyTypographyPreferences()
    }

    func applyTypographyPreferences() {
        guard let tv = textView else { return }
        let baseFont = TypographyPreferences.shared.makeSourceBaseFont()
        tv.font = baseFont
        tv.typingAttributes[.font] = baseFont
        let current = tv.string
        if !current.isEmpty {
            startInitialHighlighting(for: current)
        }
        lineNumberRulerView?.needsDisplay = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateHorizontalTextInset()
        lineNumberRulerView?.needsDisplay = true
    }

    var editorTextContainerInset: NSSize {
        _ = view
        return textView?.textContainerInset ?? .zero
    }

    var editorLineFragmentPadding: CGFloat {
        _ = view
        return textView?.textContainer?.lineFragmentPadding ?? 0
    }

    var editorShowsLineNumbers: Bool {
        _ = view
        return scrollView?.hasVerticalRuler == true
            && scrollView?.rulersVisible == true
            && scrollView?.verticalRulerView != nil
    }

    var editorLineNumberRulerThickness: CGFloat {
        _ = view
        return lineNumberRulerView?.ruleThickness ?? 0
    }

    var editorParagraphLineHeightMultiple: CGFloat {
        _ = view
        guard
            let storage = textView?.textStorage,
            storage.length > 0,
            let style = storage.attribute(
                .paragraphStyle,
                at: 0,
                effectiveRange: nil
            ) as? NSParagraphStyle
        else {
            return textView?.defaultParagraphStyle?.lineHeightMultiple ?? 0
        }
        return style.lineHeightMultiple
    }

    static func horizontalTextInset(for viewportWidth: CGFloat) -> CGFloat {
        CGFloat(PreviewLayoutMetrics.horizontalContentInset(for: Double(viewportWidth)))
    }

    private func updateHorizontalTextInset() {
        guard let textView else { return }
        let effectiveWidth: CGFloat
        if let scrollView, scrollView.contentView.bounds.width > 0 {
            let insets = scrollView.contentView.contentInsets
            effectiveWidth = max(0, scrollView.contentView.bounds.width - insets.left - insets.right)
        } else {
            effectiveWidth = view.bounds.width
        }
        let inset = Self.horizontalTextInset(for: effectiveWidth)
        guard textView.textContainerInset.width != inset else { return }
        textView.textContainerInset = NSSize(width: inset, height: 0)
    }

    private static func makeParagraphStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = lineHeightMultiple
        return style
    }

    /// 由外部（document 加载完成、模式切换）调用，强制设置内容并触发高亮。
    func setText(_ s: String) {
        _ = self.view
        updateHorizontalTextInset()
        guard let tv = textView else { return }
        if tv.string != s {
            tv.string = s
        }
        startInitialHighlighting(for: s)
    }

    /// Searches the entire Markdown source, selects the requested match, and
    /// wraps at either end of the document.
    func find(query: String, direction: DocumentFindDirection) -> DocumentFindResult? {
        guard let textView, !query.isEmpty else { return nil }
        let text = textView.string as NSString
        let queryLength = (query as NSString).length
        guard queryLength > 0, queryLength <= text.length else {
            return DocumentFindResult(currentIndex: nil, totalMatches: 0)
        }

        typealias Match = (range: NSRange, index: Int)
        let selection = textView.selectedRange()
        var firstMatch: Match?
        var lastMatch: Match?
        var selectedMatch: Match?
        var firstInitialMatch: Match?
        var firstNextMatch: Match?
        var lastPreviousMatch: Match?
        var totalMatches = 0
        var searchLocation = 0
        while searchLocation <= text.length - queryLength {
            let searchRange = NSRange(location: searchLocation, length: text.length - searchLocation)
            let range = text.range(of: query, options: [.caseInsensitive], range: searchRange)
            guard range.location != NSNotFound else { break }
            let match = Match(range: range, index: totalMatches)
            firstMatch = firstMatch ?? match
            lastMatch = match
            if range == selection { selectedMatch = match }
            if firstInitialMatch == nil, NSMaxRange(range) > selection.location {
                firstInitialMatch = match
            }
            if firstNextMatch == nil, range.location >= NSMaxRange(selection) {
                firstNextMatch = match
            }
            if NSMaxRange(range) <= selection.location {
                lastPreviousMatch = match
            }
            totalMatches += 1
            searchLocation = NSMaxRange(range)
        }
        guard let firstMatch, let lastMatch else {
            return DocumentFindResult(currentIndex: nil, totalMatches: 0)
        }

        let match: Match
        switch direction {
        case .initial:
            match = selectedMatch ?? firstInitialMatch ?? firstMatch
        case .next:
            match = firstNextMatch ?? firstMatch
        case .previous:
            match = lastPreviousMatch ?? lastMatch
        }

        textView.setSelectedRange(match.range)
        textView.scrollRangeToVisible(match.range)
        textView.showFindIndicator(for: match.range)
        return DocumentFindResult(currentIndex: match.index, totalMatches: totalMatches)
    }

    func replaceCurrent(query: String, with replacement: String) -> DocumentReplaceResult? {
        guard let textView, !query.isEmpty else { return nil }
        var range = textView.selectedRange()
        let source = textView.string as NSString
        let selectionMatches = range.length > 0
            && source.substring(with: range).compare(query, options: [.caseInsensitive]) == .orderedSame
        if !selectionMatches {
            guard find(query: query, direction: .initial)?.found == true else {
                return DocumentReplaceResult(
                    replacements: 0,
                    findResult: DocumentFindResult(currentIndex: nil, totalMatches: 0)
                )
            }
            range = textView.selectedRange()
        }

        textView.insertText(replacement, replacementRange: range)
        return DocumentReplaceResult(
            replacements: 1,
            findResult: find(query: query, direction: .next)
        )
    }

    func replaceAll(query: String, with replacement: String) -> DocumentReplaceResult? {
        guard let textView, !query.isEmpty else { return nil }
        let updated = NSMutableString(string: textView.string)
        let replacements = updated.replaceOccurrences(
            of: query,
            with: replacement,
            options: [.caseInsensitive],
            range: NSRange(location: 0, length: updated.length)
        )
        guard replacements > 0 else {
            return DocumentReplaceResult(
                replacements: 0,
                findResult: DocumentFindResult(currentIndex: nil, totalMatches: 0)
            )
        }

        let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
        textView.insertText(updated as String, replacementRange: fullRange)
        return DocumentReplaceResult(
            replacements: replacements,
            findResult: find(query: query, direction: .initial)
        )
    }

    func focusEditor() {
        view.window?.makeFirstResponder(textView)
    }

    /// Returns the UTF-16 source offset currently aligned with the top of the
    /// visible source viewport. NSTextView and JavaScript strings both use this
    /// coordinate system, so no lossy Unicode conversion is needed.
    func viewportSourceOffset() -> Int {
        guard
            let textView,
            let scrollView,
            let layoutManager = textView.layoutManager,
            let textContainer = textView.textContainer,
            layoutManager.numberOfGlyphs > 0
        else { return 0 }

        let visibleRect = scrollView.contentView.bounds
        layoutManager.ensureLayout(forBoundingRect: visibleRect, in: textContainer)
        let origin = textView.textContainerOrigin
        let containerPoint = NSPoint(
            x: max(0, visibleRect.minX - origin.x),
            y: max(0, visibleRect.minY - origin.y)
        )
        let glyphIndex = min(
            layoutManager.glyphIndex(for: containerPoint, in: textContainer),
            max(0, layoutManager.numberOfGlyphs - 1)
        )
        return min(layoutManager.characterIndexForGlyph(at: glyphIndex), textView.textStorage?.length ?? 0)
    }

    /// Aligns a UTF-16 source offset with the top of the source viewport without
    /// changing the user's selection.
    func scrollToSourceOffset(_ requestedOffset: Int) {
        updateHorizontalTextInset()
        performScrollToSourceOffset(requestedOffset)
        // NSTextView may update its document height after the current run-loop
        // turn when it has just been embedded or received new text. Reapply once
        // after layout settles so the clip view does not clamp to the old height.
        DispatchQueue.main.async { [weak self] in
            self?.performScrollToSourceOffset(requestedOffset)
        }
    }

    private func performScrollToSourceOffset(_ requestedOffset: Int) {
        guard
            let textView,
            let scrollView,
            let layoutManager = textView.layoutManager,
            let textContainer = textView.textContainer,
            let storage = textView.textStorage,
            storage.length > 0
        else { return }

        let offset = min(max(0, requestedOffset), storage.length - 1)
        let characterRange = NSRange(location: offset, length: 1)
        let layoutRange = usesProgressiveHighlighting
            ? characterRange
            : NSRange(location: 0, length: offset + 1)
        layoutManager.ensureGlyphs(forCharacterRange: layoutRange)
        layoutManager.ensureLayout(forCharacterRange: layoutRange)
        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: characterRange,
            actualCharacterRange: nil
        )
        let glyphRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        let target = NSPoint(
            x: scrollView.contentView.bounds.minX,
            y: max(0, glyphRect.minY + textView.textContainerOrigin.y)
        )
        scrollView.contentView.scroll(to: target)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func startInitialHighlighting(for text: String) {
        highlightGeneration &+= 1
        let generation = highlightGeneration
        guard let storage = textView?.textStorage else { return }
        currentUTF8ByteCount = text.utf8.count
        currentLineBreakCount = Self.lineBreakCount(in: text)
        lineNumberRulerView?.update(lineCount: text.isEmpty ? 1 : currentLineBreakCount + 1)
        usesProgressiveHighlighting = LongDocumentPolicy.isLongDocument(
            utf8ByteCount: currentUTF8ByteCount,
            lineCount: text.isEmpty ? 0 : currentLineBreakCount + 1
        )
        resetBaseAttributes(in: NSRange(location: 0, length: storage.length))

        if !usesProgressiveHighlighting {
            backgroundHighlightOffset = nil
            applyHighlighting(in: NSRange(location: 0, length: storage.length))
            return
        }

        backgroundHighlightOffset = 0
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.highlightGeneration else { return }
            self.highlightVisibleRange()
            self.scheduleHighlightBatch(from: 0, generation: generation)
        }
    }

    private func applyHighlighting(in requestedRange: NSRange) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let range = MarkdownHighlighter.expandedHighlightRange(
            for: requestedRange,
            in: storage.string as NSString
        )
        guard range.length > 0 else { return }
        isApplyingHighlight = true
        storage.beginEditing()
        resetBaseAttributes(in: range)
        highlighter.apply(to: storage, range: range)
        storage.endEditing()
        isApplyingHighlight = false
    }

    private func resetBaseAttributes(in range: NSRange) {
        guard let storage = textView?.textStorage, range.length > 0 else { return }
        storage.removeAttribute(.foregroundColor, range: range)
        storage.removeAttribute(.font, range: range)
        storage.removeAttribute(.link, range: range)
        storage.addAttribute(
            .font,
            value: TypographyPreferences.shared.makeSourceBaseFont(),
            range: range
        )
        storage.addAttribute(
            .paragraphStyle,
            value: Self.makeParagraphStyle(),
            range: range
        )
        storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: range)
    }

    private func highlightVisibleRange() {
        guard
            let tv = textView,
            let scrollView,
            let layoutManager = tv.layoutManager,
            let textContainer = tv.textContainer
        else { return }

        let glyphRange = layoutManager.glyphRange(
            forBoundingRect: scrollView.contentView.bounds,
            in: textContainer
        )
        var characterRange = layoutManager.characterRange(
            forGlyphRange: glyphRange,
            actualGlyphRange: nil
        )
        let lower = max(0, characterRange.location - 4_096)
        let upper = min(tv.textStorage?.length ?? 0, NSMaxRange(characterRange) + 4_096)
        characterRange = NSRange(location: lower, length: max(0, upper - lower))
        applyHighlighting(in: characterRange)
    }

    private func scheduleHighlightBatch(from offset: Int, generation: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard
                generation == self.highlightGeneration,
                let storage = self.textView?.textStorage,
                self.backgroundHighlightOffset == offset,
                offset < storage.length
            else {
                if generation == self.highlightGeneration,
                   offset >= (self.textView?.textStorage?.length ?? 0) {
                    self.backgroundHighlightOffset = nil
                }
                return
            }

            let length = min(self.highlightBatchSize, storage.length - offset)
            let requested = NSRange(location: offset, length: length)
            let expanded = MarkdownHighlighter.expandedHighlightRange(
                for: requested,
                in: storage.string as NSString
            )
            self.applyHighlighting(in: expanded)
            let nextOffset = max(offset + length, NSMaxRange(expanded))
            if nextOffset < storage.length {
                self.backgroundHighlightOffset = nextOffset
                self.scheduleHighlightBatch(from: nextOffset, generation: generation)
            } else {
                self.backgroundHighlightOffset = nil
            }
        }
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        guard let tv = textView else { return }
        onTextChanged?(tv.string)
        highlightGeneration &+= 1
        let wasProgressive = usesProgressiveHighlighting
        let replacementLength = pendingReplacementLength
        let editedRange = pendingEditedRange ?? tv.selectedRange()
        let utf16Delta = replacementLength - editedRange.length
        pendingEditedRange = nil
        pendingReplacementLength = 0
        currentUTF8ByteCount = max(0, currentUTF8ByteCount + pendingUTF8ByteDelta)
        currentLineBreakCount = max(0, currentLineBreakCount + pendingLineBreakDelta)
        pendingUTF8ByteDelta = 0
        pendingLineBreakDelta = 0
        lineNumberRulerView?.update(
            lineCount: tv.string.isEmpty ? 1 : currentLineBreakCount + 1
        )
        usesProgressiveHighlighting = LongDocumentPolicy.isLongDocument(
            utf8ByteCount: currentUTF8ByteCount,
            lineCount: tv.string.isEmpty ? 0 : currentLineBreakCount + 1
        )
        let storageLength = tv.textStorage?.length ?? 0
        let affected = NSRange(
            location: min(editedRange.location, storageLength),
            length: replacementLength
        )
        applyHighlighting(in: affected)

        if usesProgressiveHighlighting, let oldOffset = backgroundHighlightOffset {
            let adjustedOffset: Int
            if editedRange.location < oldOffset {
                adjustedOffset = max(0, oldOffset + utf16Delta)
            } else {
                adjustedOffset = oldOffset
            }
            backgroundHighlightOffset = min(adjustedOffset, storageLength)
            let generation = highlightGeneration
            scheduleHighlightBatch(from: backgroundHighlightOffset ?? 0, generation: generation)
        } else if wasProgressive && !usesProgressiveHighlighting && backgroundHighlightOffset != nil {
            backgroundHighlightOffset = nil
            applyHighlighting(in: NSRange(location: 0, length: storageLength))
        }
    }

    func textView(_ textView: NSTextView,
                  shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        guard !isApplyingHighlight else { return true }
        pendingEditedRange = affectedCharRange
        let replacement = replacementString ?? ""
        pendingReplacementLength = (replacement as NSString).length
        let oldText = textView.string as NSString
        let removed = oldText.substring(with: affectedCharRange)
        pendingUTF8ByteDelta = replacement.utf8.count - removed.utf8.count
        let contextStart = max(0, affectedCharRange.location - 1)
        let contextEnd = min(oldText.length, NSMaxRange(affectedCharRange) + 1)
        let oldContextRange = NSRange(location: contextStart, length: contextEnd - contextStart)
        let oldContext = oldText.substring(with: oldContextRange)
        let prefixRange = NSRange(
            location: contextStart,
            length: affectedCharRange.location - contextStart
        )
        let suffixRange = NSRange(
            location: NSMaxRange(affectedCharRange),
            length: contextEnd - NSMaxRange(affectedCharRange)
        )
        let newContext = oldText.substring(with: prefixRange)
            + replacement
            + oldText.substring(with: suffixRange)
        pendingLineBreakDelta = Self.lineBreakCount(in: newContext)
            - Self.lineBreakCount(in: oldContext)
        return true
    }

    private static func lineBreakCount(in text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var count = 0
        var previousWasCarriageReturn = false
        for byte in text.utf8 {
            if byte == 0x0D {
                count += 1
                previousWasCarriageReturn = true
            } else {
                if byte == 0x0A, !previousWasCarriageReturn { count += 1 }
                previousWasCarriageReturn = false
            }
        }
        return count
    }

    /// 只有 Cmd+Click 才打开链接，普通点击仅移动光标。
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard NSEvent.modifierFlags.contains(.command) else { return true }
        if let url = link as? URL {
            NSWorkspace.shared.open(url)
            return true
        }
        if let s = link as? String, let url = URL(string: s) {
            NSWorkspace.shared.open(url)
            return true
        }
        return false
    }
}

private final class ImagePasteTextView: NSTextView {
    var onPasteImage: (() -> Bool)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        DocumentExportMenu.append(to: menu)
        MenuLocalization.localize(menu)
        return menu
    }

    override func paste(_ sender: Any?) {
        if let html = NSPasteboard.general.string(forType: .html), html.range(of: "<table", options: .caseInsensitive) != nil,
           let text = NSPasteboard.general.string(forType: .string), let grid = TabularText.parse(text) {
            insertText(TabularText.markdown(grid), replacementRange: selectedRange())
            return
        }
        guard onPasteImage?() != true else { return }
        super.paste(sender)
    }
}

/// A source-only gutter that renders logical Markdown line numbers without
/// adding them to the text view's storage.
private final class SourceLineNumberRulerView: NSRulerView {
    private static let labelFont = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.smallSystemFontSize,
        weight: .regular
    )
    private static let minimumThickness: CGFloat = 38
    private static let horizontalPadding: CGFloat = 8

    private var lineCount = 1
    private var boundsObserver: NSObjectProtocol?
    var onThicknessChanged: (() -> Void)?

    init(scrollView: NSScrollView) {
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        ruleThickness = Self.thickness(for: lineCount)
        // NSRulerView is not guaranteed to invalidate itself when the clip
        // view scrolls. Without an explicit invalidation AppKit may reuse the
        // old ruler bitmap, leaving stale line numbers behind the newly
        // exposed rows.
        scrollView.contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            self?.needsDisplay = true
        }
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
        }
    }

    override var isFlipped: Bool { true }

    func update(lineCount: Int) {
        let newLineCount = max(1, lineCount)
        self.lineCount = newLineCount
        let newThickness = Self.thickness(for: newLineCount)
        if ruleThickness != newThickness {
            ruleThickness = newThickness
            needsDisplay = true
            enclosingScrollView?.tile()
            onThicknessChanged?()
        } else {
            needsDisplay = true
        }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        // AppKit can pass a dirty rect wider than the ruler without clipping
        // drawing to its bounds. Keep the background from covering the editor.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        NSColor.controlBackgroundColor.setFill()
        // Clear the complete gutter on every pass. During a scroll AppKit can
        // copy the previous backing-store contents and only expose a narrow
        // dirty strip; clearing just `rect` then leaves old labels visible.
        bounds.fill()

        guard
            let textView = clientView as? NSTextView,
            let layoutManager = textView.layoutManager,
            let textContainer = textView.textContainer,
            let scrollView = textView.enclosingScrollView
        else {
            drawSeparator()
            return
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.labelFont,
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let source = textView.string as NSString
        let visibleRect = textView.convert(
            scrollView.contentView.bounds,
            from: scrollView.contentView
        )
        let containerRect = visibleRect.offsetBy(
            dx: -textView.textContainerOrigin.x,
            dy: -textView.textContainerOrigin.y
        )
        layoutManager.ensureLayout(forBoundingRect: containerRect, in: textContainer)
        let glyphRange = layoutManager.glyphRange(
            forBoundingRect: containerRect,
            in: textContainer
        )

        var glyphIndex = glyphRange.location
        let glyphEnd = NSMaxRange(glyphRange)
        guard glyphIndex < glyphEnd else {
            drawExtraLineNumberIfNeeded(
                textView: textView,
                layoutManager: layoutManager,
                source: source,
                attributes: attributes,
                visibleRect: visibleRect
            )
            drawSeparator()
            return
        }

        var characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        var lineNumber = lineNumber(before: characterIndex, in: source)
        while glyphIndex < glyphEnd {
            var effectiveGlyphRange = NSRange(location: 0, length: 0)
            let lineRect = layoutManager.lineFragmentUsedRect(
                forGlyphAt: glyphIndex,
                effectiveRange: &effectiveGlyphRange
            )
            guard effectiveGlyphRange.length > 0 else { break }

            let characterRange = layoutManager.characterRange(
                forGlyphRange: effectiveGlyphRange,
                actualGlyphRange: nil
            )
            characterIndex = characterRange.location
            let startsLogicalLine = characterIndex == 0
                || isLineBreak(source.character(at: characterIndex - 1))
            if startsLogicalLine {
                drawLineNumber(
                    lineNumber,
                    in: lineRect,
                    textView: textView,
                    attributes: attributes
                )
            }

            lineNumber += lineBreakCount(in: source, range: characterRange)
            let nextGlyphIndex = NSMaxRange(effectiveGlyphRange)
            guard nextGlyphIndex > glyphIndex else { break }
            glyphIndex = nextGlyphIndex
        }

        drawExtraLineNumberIfNeeded(
            textView: textView,
            layoutManager: layoutManager,
            source: source,
            attributes: attributes,
            visibleRect: visibleRect
        )
        drawSeparator()
    }

    private static func thickness(for lineCount: Int) -> CGFloat {
        let digits = max(1, String(lineCount).count)
        let sample = String(repeating: "8", count: digits) as NSString
        let width = sample.size(withAttributes: [.font: labelFont]).width
        return max(minimumThickness, ceil(width) + horizontalPadding * 2)
    }

    private func drawLineNumber(
        _ number: Int,
        in lineRect: NSRect,
        textView: NSTextView,
        attributes: [NSAttributedString.Key: Any]
    ) {
        let label = String(number) as NSString
        let labelSize = label.size(withAttributes: attributes)
        let x = bounds.width - labelSize.width - Self.horizontalPadding
        // TextKit returns document coordinates. Convert them to the fixed
        // ruler so labels follow the viewport when the text view scrolls.
        let rulerRect = convert(
            lineRect.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y),
            from: textView
        )
        let y = rulerRect.minY + max(0, (rulerRect.height - labelSize.height) / 2)
        label.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
    }

    private func drawExtraLineNumberIfNeeded(
        textView: NSTextView,
        layoutManager: NSLayoutManager,
        source: NSString,
        attributes: [NSAttributedString.Key: Any],
        visibleRect: NSRect
    ) {
        guard source.length == 0 || isLineBreak(source.character(at: source.length - 1)) else {
            return
        }
        let measuredLineRect = layoutManager.extraLineFragmentRect
        let extraLineRect = measuredLineRect.height > 0
            ? measuredLineRect
            : NSRect(
                x: 0,
                y: 0,
                width: textView.bounds.width,
                height: textView.font.map {
                    max(1, $0.ascender - $0.descender + $0.leading)
                } ?? NSFont.systemFontSize
            )
        let y = extraLineRect.minY + textView.textContainerOrigin.y
        guard y + extraLineRect.height >= visibleRect.minY,
              y <= NSMaxY(visibleRect) else {
            return
        }
        drawLineNumber(
            lineNumber(before: source.length, in: source),
            in: extraLineRect,
            textView: textView,
            attributes: attributes
        )
    }

    private func drawSeparator() {
        NSColor.separatorColor.setStroke()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.minY))
        path.line(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.maxY))
        path.lineWidth = 1
        path.stroke()
    }

    private func lineNumber(before location: Int, in source: NSString) -> Int {
        1 + lineBreakCount(
            in: source,
            range: NSRange(location: 0, length: min(max(0, location), source.length))
        )
    }

    private func lineBreakCount(in source: NSString, range: NSRange) -> Int {
        guard range.length > 0 else { return 0 }
        let end = min(source.length, NSMaxRange(range))
        var count = 0
        var previousWasCarriageReturn = range.location > 0
            && source.character(at: range.location - 1) == 13
        for index in range.location..<end {
            let character = source.character(at: index)
            if character == 13 {
                count += 1
                previousWasCarriageReturn = true
            } else {
                if character == 10, !previousWasCarriageReturn {
                    count += 1
                }
                previousWasCarriageReturn = false
            }
        }
        return count
    }

    private func isLineBreak(_ character: unichar) -> Bool {
        character == 10 || character == 13
    }
}
