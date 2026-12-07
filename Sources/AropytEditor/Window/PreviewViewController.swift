import AppKit
import WebKit
import MarkdownCore
import UniformTypeIdentifiers

/// 预览模式：WKWebView 渲染 + 可编辑（contenteditable）+ 格式化命令。
///
/// 数据流：
///   document.text  --(load)-->  WebView innerHTML
///   WebView 编辑  --(turndown JS)-->  markdownChanged 消息  --> onMarkdownEdited 回调
///
/// 防循环：`lastSentMarkdown` 记录最近一次从 WebView 收到的 markdown，
/// 当外部（document）回填的内容和它一致时跳过 reload，避免打乱光标。
final class PreviewViewController: NSViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private struct SyntaxRenderOptions: Equatable {
        let supportsBackslashMathDelimiters: Bool
        let supportsMathCodeBlocks: Bool
        let showsCodeBlockLineNumbers: Bool
        let wrapsCodeBlockLines: Bool

        init(preferences: SyntaxPreferences) {
            supportsBackslashMathDelimiters = preferences.supportsBackslashMathDelimiters
            supportsMathCodeBlocks = preferences.supportsMathCodeBlocks
            showsCodeBlockLineNumbers = preferences.showsCodeBlockLineNumbers
            wrapsCodeBlockLines = preferences.wrapsCodeBlockLines
        }
    }

    enum RenderState: Equatable {
        case idle
        case rendering(completed: Int, total: Int)
        case ready
    }

    enum FlushError: LocalizedError {
        case javaScript(String)
        case conversion(String)

        var errorDescription: String? {
            switch self {
            case .javaScript(let message), .conversion(let message):
                return message
            }
        }
    }

    private var webView: WKWebView?
    var isExportRendering = false
    private var pendingMarkdown: String?
    private var pendingDocumentURL: URL?
    private var documentSchemeHandler: PreviewDocumentSchemeHandler?
    private(set) var lastSentMarkdown: String?
    private var isReady = false
    private(set) var renderState: RenderState = .idle
    private(set) var isDirty = false
    private(set) var isFlushing = false
    private var renderGeneration = 0
    private var renderedSyntaxOptions: SyntaxRenderOptions?
    private var renderedDocumentURL: URL?
    private var renderedContentInvalidated = false
    private var syntaxPreferenceReloadPending = false
    private var hasCommittedDocument = false
    private(set) var navigationDidFinish = false
    private(set) var lastNavigationErrorDescription: String?
    private var activeFlushRequestID: String?
    private var flushCompletions: [(Result<String?, Error>) -> Void] = []
    private var pendingViewportSourceOffset: Int?

    /// 用户在预览中编辑触发的 markdown 更新回调
    var onMarkdownEdited: ((String) -> Void)?
    var onDirtyStateChanged: ((Bool) -> Void)?
    var onMermaidExportRequested: ((String, String) -> Void)?
    var onRenderReady: (() -> Void)?
    var onPasteImageRequested: (() -> Void)?
    var onInsertTableRequested: (() -> Void)?
    var onReplaceImageRequested: ((URL) -> Void)?
    private var contextHasTable = false
    private var contextImage: [String: Any]?

    var acceptsImagePaste: Bool {
        isReady && !isFlushing
    }

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let userContent = WKUserContentController()
        for name in ["markdownChanged", "openLink", "previewReady", "previewDirty",
                     "previewFlushResult", "previewState", "exportMermaid", "pasteImage", "editingContext", "pasteTable"] {
            userContent.add(WeakScriptMessageHandler(delegate: self), name: name)
        }
        config.userContentController = userContent
        config.setURLSchemeHandler(
            PreviewResourceSchemeHandler(resourceDirectory: Self.resourceBaseURL()),
            forURLScheme: PreviewResourceSchemeHandler.scheme
        )
        let documentSchemeHandler = PreviewDocumentSchemeHandler()
        config.setURLSchemeHandler(
            documentSchemeHandler,
            forURLScheme: PreviewDocumentSchemeHandler.scheme
        )
        self.documentSchemeHandler = documentSchemeHandler

        let wv = ExportMenuWebView(
            frame: NSRect(x: 0, y: 0, width: 1100, height: 720),
            configuration: config
        )
        wv.autoresizingMask = [.width, .height]
        wv.navigationDelegate = self
        wv.customizeMenu = { [weak self] menu in
            self?.appendTableMenu(to: menu)
            self?.appendImageMenu(to: menu)
        }
        if isExportRendering { wv.appearance = NSAppearance(named: .aqua) }
        wv.setValue(false, forKey: "drawsBackground") // 让系统背景透出
        self.webView = wv
        self.view = wv

        // Export snapshots keep their original preferences for the whole job.
        if !isExportRendering {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(autoSavePreferencesDidChange(_:)),
                name: AutoSavePreferences.didChangeNotification,
                object: AutoSavePreferences.shared
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(syntaxPreferencesDidChange(_:)),
                name: SyntaxPreferences.didChangeNotification,
                object: SyntaxPreferences.shared
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(typographyPreferencesDidChange(_:)),
                name: TypographyPreferences.didChangeNotification,
                object: TypographyPreferences.shared
            )
        }

        if let pending = pendingMarkdown {
            let documentURL = pendingDocumentURL
            pendingMarkdown = nil
            pendingDocumentURL = nil
            renderInternal(markdown: pending, documentURL: documentURL)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let webView {
            for name in ["markdownChanged", "openLink", "previewReady", "previewDirty",
                         "previewFlushResult", "previewState", "exportMermaid", "pasteImage", "editingContext", "pasteTable"] {
                webView.configuration.userContentController.removeScriptMessageHandler(forName: name)
            }
        }
    }

    /// 公开入口：渲染指定的 markdown。
    /// 如果 markdown 与 lastSentMarkdown 完全一致（说明这是从预览编辑回流回来的），
    /// 则跳过 reload 避免打乱光标。
    func load(markdown: String, documentURL: URL? = nil) {
        // 触发 loadView（如果尚未加载）
        _ = self.view
        guard self.webView != nil else {
            pendingMarkdown = markdown
            pendingDocumentURL = documentURL
            return
        }
        let documentURL = documentURL?.standardizedFileURL
        let syntaxOptions = SyntaxRenderOptions(preferences: SyntaxPreferences.shared)
        if !renderedContentInvalidated,
           let last = lastSentMarkdown,
           last == markdown,
           renderedSyntaxOptions == syntaxOptions,
           renderedDocumentURL == documentURL {
            return
        }
        renderInternal(markdown: markdown, documentURL: documentURL)
    }

    /// Ensures the next load rebuilds the preview even when Markdown and its URL
    /// are unchanged, such as when a referenced image was replaced on disk.
    func invalidateRenderedContent() {
        renderedContentInvalidated = true
    }

    private func renderInternal(markdown: String, documentURL: URL?) {
        guard let wv = self.webView else { return }
        renderedContentInvalidated = false
        renderGeneration &+= 1
        let generation = renderGeneration
        isReady = false
        renderState = .idle
        setDirty(false)
        lastSentMarkdown = markdown
        let syntaxOptions = SyntaxRenderOptions(preferences: SyntaxPreferences.shared)
        renderedSyntaxOptions = syntaxOptions
        renderedDocumentURL = documentURL
        let isLongDocument = LongDocumentPolicy.isLongDocument(markdown)
        let configuration = PreviewRenderConfiguration(
            isLongDocument: isLongDocument,
            isExporting: isExportRendering,
            generation: generation,
            progressText: L10n.tr("preview.render.progress", "Rendering preview… %d of %d blocks"),
            completeText: L10n.tr("preview.render.complete", "Preview complete"),
            convertingText: L10n.tr("preview.render.converting", "Converting preview edits…"),
            autoSaveWarningText: L10n.tr(
                "preview.autosave.on_change_warning",
                "On Change is active. Preview edits to this long document require repeated full-document conversion."
            ),
            showsAutoSaveWarning: AutoSavePreferences.shared.mode == .onChange,
            supportsBackslashMathDelimiters: syntaxOptions.supportsBackslashMathDelimiters,
            supportsMathCodeBlocks: syntaxOptions.supportsMathCodeBlocks,
            showsCodeBlockLineNumbers: syntaxOptions.showsCodeBlockLineNumbers,
            wrapsCodeBlockLines: syntaxOptions.wrapsCodeBlockLines,
            imageBaseURL: (
                PreviewDocumentSchemeHandler.baseURL(for: documentURL)
                    ?? PreviewDocumentSchemeHandler.rootBaseURL
            ).absoluteString,
            mermaidZoomOutText: L10n.tr("preview.mermaid.zoom_out", "Zoom out"),
            mermaidZoomInText: L10n.tr("preview.mermaid.zoom_in", "Zoom in"),
            mermaidResetText: L10n.tr("preview.mermaid.reset", "Reset view"),
            mermaidExportText: L10n.tr("preview.mermaid.export_svg", "Export SVG"),
            mermaidPanText: L10n.tr("preview.mermaid.pan", "Drag to pan the diagram"),
            typography: TypographyPreferences.shared.previewTypography()
        )
        let html = MarkdownRenderer.htmlDocument(for: markdown, configuration: configuration)
        let baseURL = PreviewResourceSchemeHandler.baseURL
        let loadHTML = { [weak self, weak wv] in
            guard let self, let wv, generation == self.renderGeneration else { return }
            self.hasCommittedDocument = false
            self.navigationDidFinish = false
            self.lastNavigationErrorDescription = nil
            wv.loadHTMLString(html, baseURL: baseURL)
        }
        guard hasCommittedDocument else {
            loadHTML()
            return
        }
        wv.evaluateJavaScript(
            "window.aropytCancelRender && window.aropytCancelRender(\(generation))"
        ) { _, _ in
            loadHTML()
        }
    }

    private static func resourceBaseURL() -> URL {
        AppResources.resourceDirectory
    }

    /// 应用一个格式化命令（由 toolbar / 菜单调用）。
    /// 命令名见 MarkdownRenderer 内 `aropytApplyFormat` 的 switch。
    func applyFormat(_ command: String) {
        guard let wv = self.webView, isReady else { return }
        let escaped = command.replacingOccurrences(of: "'", with: "\\'")
        wv.evaluateJavaScript("window.aropytApplyFormat && window.aropytApplyFormat('\(escaped)')",
                              completionHandler: nil)
    }

    func insertImage(markdownSource: String, localFileURL: URL) {
        guard let webView, acceptsImagePaste,
              let resolvedURL = PreviewDocumentSchemeHandler.url(for: localFileURL)
        else { return }
        let sourceLiteral = Self.javaScriptStringLiteral(markdownSource)
        let resolvedLiteral = Self.javaScriptStringLiteral(resolvedURL.absoluteString)
        webView.evaluateJavaScript(
            "window.aropytInsertImage && window.aropytInsertImage(\(sourceLiteral), \(resolvedLiteral))"
        )
    }

    func selectedText(completion: @escaping (String?) -> Void) {
        guard isReady, let webView else {
            completion(nil)
            return
        }
        webView.evaluateJavaScript("""
            (function() {
                var content = document.getElementById('content');
                var selection = window.getSelection();
                if (!content || !selection || selection.rangeCount === 0 || selection.isCollapsed) {
                    return null;
                }
                var range = selection.getRangeAt(0);
                var container = range.commonAncestorContainer;
                if (container.nodeType !== Node.ELEMENT_NODE) container = container.parentElement;
                if (!(container === content || content.contains(container))) return null;
                return selection.toString();
            })();
            """) { value, error in
            guard error == nil, let text = value as? String, !text.isEmpty else {
                completion(nil)
                return
            }
            completion(text)
        }
    }

    func tableCommand(_ action: String, arguments: [String: Any] = [:]) {
        guard acceptsImagePaste else { return }
        webView?.callAsyncJavaScript("return window.aropytTableCommand(action, args);",
            arguments: ["action": action, "args": arguments], in: nil, in: .page) { [weak self] result in
                if case .success(let value) = result, value as? Bool == true { return }
                guard let self, let window = self.view.window else { return }
                let alert = NSAlert()
                alert.messageText = L10n.tr("table.edit_failed", "Select a cell in a simple table and try again.")
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
    }

    func replaceImage(markdownSource: String, localFileURL: URL) {
        guard let resolved = PreviewDocumentSchemeHandler.url(for: localFileURL) else { return }
        imageCommand("replace", arguments: ["source": markdownSource, "resolved": resolved.absoluteString])
    }

    func imageCommand(_ action: String, arguments: [String: Any] = [:]) {
        guard acceptsImagePaste else { return }
        webView?.callAsyncJavaScript("return window.aropytImageCommand(action, args);",
            arguments: ["action": action, "args": arguments], in: nil, in: .page) { [weak self] result in
                if case .success(let value) = result, value as? Bool == true { return }
                guard let self, let window = self.view.window else { return }
                let alert = NSAlert(); alert.messageText = L10n.tr("image.edit.failed", "Select an image and try again. Width must be 1–10000 pixels.")
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
    }

    private func appendImageMenu(to menu: NSMenu) {
        if let old = menu.items.first(where: { $0.identifier?.rawValue == "editor-image" }) {
            let index = menu.index(of: old); menu.removeItem(old)
            if index > 0, menu.items[index - 1].isSeparatorItem { menu.removeItem(at: index - 1) }
        }
        guard contextImage != nil else { return }
        let parent = NSMenuItem(title: L10n.tr("image.edit.title", "Image"), action: nil, keyEquivalent: "")
        parent.identifier = .init("editor-image")
        parent.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        let submenu = NSMenu(); submenu.autoenablesItems = false
        for (action, fallback) in [("width", "Set Display Width…"), ("reset", "Original Size"), ("alt", "Edit Alternative Text…"),
                                  ("replace", "Replace Image…"), ("open", "Open Original"), ("reveal", "Show in Finder"),
                                  ("copy", "Copy Image Path"), ("delete", "Remove Image Reference")] {
            let item = NSMenuItem(title: L10n.tr("image.edit." + action, fallback), action: #selector(performImageMenuAction(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = action
            item.isEnabled = acceptsImagePaste && (action != "reveal" || contextImageURL?.isFileURL == true)
            if action == "open" { item.isEnabled = contextImageURL.map { ["file", "http", "https"].contains($0.scheme ?? "") } ?? false }
            submenu.addItem(item)
        }
        parent.submenu = submenu; menu.addItem(.separator()); menu.addItem(parent)
    }

    private var contextImageURL: URL? {
        guard let string = contextImage?["resolved"] as? String, let url = URL(string: string) else { return nil }
        return url.scheme == PreviewDocumentSchemeHandler.scheme ? URL(fileURLWithPath: url.path) : url
    }

    @objc private func performImageMenuAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? String, let contextImage else { return }
        switch action {
        case "width", "alt":
            let title = action == "width" ? L10n.tr("image.edit.width", "Set Display Width…") : L10n.tr("image.edit.alt", "Edit Alternative Text…")
            let value = contextImage[action] as? String ?? ""
            EditorInputPanel.show(window: view.window, title: title, fields: [(title, value)]) { [weak self] values in
                guard let value = values?.first else { return }
                self?.imageCommand(action, arguments: [action: value])
            }
        case "replace":
            let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]
            panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
            guard let window = view.window else { return }
            panel.beginSheetModal(for: window) { [weak self] response in
                if response == .OK, let url = panel.url { self?.onReplaceImageRequested?(url) }
            }
        case "open": if let url = contextImageURL { NSWorkspace.shared.open(url) }
        case "reveal": if let url = contextImageURL, url.isFileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case "copy":
            let path = contextImageURL?.isFileURL == true ? contextImageURL!.path : contextImage["source"] as? String ?? ""
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(path, forType: .string)
        default: imageCommand(action)
        }
    }

    private func appendTableMenu(to menu: NSMenu) {
        if let old = menu.items.first(where: { $0.identifier?.rawValue == "editor-table" }) {
            let index = menu.index(of: old)
            menu.removeItem(old)
            if index > 0, menu.items[index - 1].isSeparatorItem { menu.removeItem(at: index - 1) }
        }
        let parent = NSMenuItem(title: L10n.tr("table.title", "Table"), action: nil, keyEquivalent: "")
        parent.identifier = NSUserInterfaceItemIdentifier("editor-table")
        parent.image = NSImage(systemSymbolName: "tablecells", accessibilityDescription: nil)
        let submenu = NSMenu()
        let insert = NSMenuItem(title: L10n.tr("table.insert", "Insert Table…"), action: #selector(requestInsertTable(_:)), keyEquivalent: "")
        insert.target = self; insert.isEnabled = acceptsImagePaste
        submenu.addItem(insert)
        submenu.autoenablesItems = false
        if contextHasTable {
            submenu.addItem(.separator())
            for (action, fallback) in [("rowBefore", "Insert Row Above"), ("rowAfter", "Insert Row Below"),
                ("deleteRow", "Delete Row"), ("columnBefore", "Insert Column Left"), ("columnAfter", "Insert Column Right"),
                ("deleteColumn", "Delete Column"), ("left", "Align Left"), ("center", "Align Center"), ("right", "Align Right"), ("deleteTable", "Delete Table")] {
                let item = NSMenuItem(title: L10n.tr("table." + action, fallback), action: #selector(performTableMenuAction(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = action; item.isEnabled = acceptsImagePaste
                submenu.addItem(item)
            }
        }
        parent.submenu = submenu
        menu.addItem(.separator()); menu.addItem(parent)
    }
    @objc private func requestInsertTable(_ sender: Any?) { onInsertTableRequested?() }
    @objc private func performTableMenuAction(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? String { tableCommand(action) }
    }

    func navigateToHeading(_ index: Int) {
        guard isReady else { return }
        webView?.evaluateJavaScript("document.querySelectorAll('#content h1,#content h2,#content h3,#content h4,#content h5,#content h6')[\(index)]?.scrollIntoView({block:'start'})")
    }

    func readOutline(completion: @escaping ([MarkdownHeading], Int?) -> Void) {
        guard isReady, let webView else { completion([], nil); return }
        webView.evaluateJavaScript("""
            (() => {
                const headings = Array.from(document.querySelectorAll('#content h1,#content h2,#content h3,#content h4,#content h5,#content h6'));
                let active = -1;
                headings.forEach((h, i) => { if (h.getBoundingClientRect().top <= 40) active = i; });
                return {headings: headings.map(h => ({title:h.textContent, level:Number(h.tagName.slice(1))})), active};
            })()
            """) { result, _ in
                let state = result as? [String: Any]
                let headings = (state?["headings"] as? [[String: Any]] ?? []).compactMap { item -> MarkdownHeading? in
                    guard let title = item["title"] as? String, let level = item["level"] as? Int else { return nil }
                    return MarkdownHeading(title: title, level: level, offset: 0)
                }
                let active = state?["active"] as? Int ?? -1
                completion(headings, active >= 0 ? active : nil)
            }
    }

    /// Searches the rendered document text using WebKit's page-find engine.
    /// An initial search resets the page selection so incremental query changes
    /// consistently start from the beginning of the preview. WebKit does not
    /// report a match count, so the selected DOM range is compared with the
    /// rendered text to derive the current index and total.
    func find(query: String,
              direction: DocumentFindDirection,
              completion: @escaping (DocumentFindResult?) -> Void) {
        guard !query.isEmpty, isReady, let webView else {
            completion(nil)
            return
        }

        let performFind = {
            let configuration = WKFindConfiguration()
            configuration.backwards = direction == .previous
            configuration.caseSensitive = false
            configuration.wraps = true
            webView.find(query, configuration: configuration) { result in
                guard result.matchFound else {
                    completion(DocumentFindResult(currentIndex: nil, totalMatches: 0))
                    return
                }
                self.findResultForCurrentSelection(query: query, completion: completion)
            }
        }

        guard direction == .initial else {
            performFind()
            return
        }
        webView.evaluateJavaScript("""
            (function() {
                var root = document.getElementById('content');
                var selection = window.getSelection();
                if (!root || !selection) return;
                var range = document.createRange();
                range.selectNodeContents(root);
                range.collapse(true);
                selection.removeAllRanges();
                selection.addRange(range);
            })();
            """) { _, _ in
            performFind()
        }
    }

    private func findResultForCurrentSelection(
        query: String,
        completion: @escaping (DocumentFindResult?) -> Void
    ) {
        guard let webView else {
            completion(nil)
            return
        }
        let queryLiteral = Self.javaScriptStringLiteral(query)
        webView.evaluateJavaScript("""
            (function(query) {
                var content = document.getElementById('content');
                var selection = window.getSelection();
                if (!content || !selection || !query) return null;

                var needle = query.toLocaleLowerCase();
                function countMatches(text) {
                    var haystack = String(text || '').toLocaleLowerCase();
                    var count = 0;
                    var offset = 0;
                    while ((offset = haystack.indexOf(needle, offset)) !== -1) {
                        count += 1;
                        offset += needle.length;
                    }
                    return count;
                }

                var total = countMatches(content.textContent);
                if (selection.rangeCount === 0) {
                    return { currentIndex: total > 0 ? 0 : null, totalMatches: total };
                }

                var selectedRange = selection.getRangeAt(0);
                var container = selectedRange.commonAncestorContainer;
                if (container.nodeType !== Node.ELEMENT_NODE) container = container.parentElement;
                if (!(container === content || content.contains(container))) {
                    return { currentIndex: total > 0 ? 0 : null, totalMatches: total };
                }

                var prefixRange = document.createRange();
                prefixRange.selectNodeContents(content);
                prefixRange.setEnd(selectedRange.startContainer, selectedRange.startOffset);
                var currentIndex = countMatches(prefixRange.toString());
                if (total > 0) currentIndex = Math.min(currentIndex, total - 1);
                return {
                    currentIndex: total > 0 ? currentIndex : null,
                    totalMatches: total
                };
            })(\(queryLiteral));
            """) { value, error in
            guard
                error == nil,
                let values = value as? [String: Any],
                let total = values["totalMatches"] as? NSNumber
            else {
                completion(nil)
                return
            }
            let current = (values["currentIndex"] as? NSNumber)?.intValue
            completion(DocumentFindResult(
                currentIndex: current,
                totalMatches: total.intValue
            ))
        }
    }

    func replaceCurrent(query: String,
                        with replacement: String,
                        completion: @escaping (DocumentReplaceResult?) -> Void) {
        guard !query.isEmpty, isReady, webView != nil else {
            completion(nil)
            return
        }

        replaceSelectedText(query: query, with: replacement) { [weak self] replaced in
            guard let self else { return }
            if replaced {
                self.finishPreviewReplacement(count: 1, query: query, completion: completion)
                return
            }
            self.find(query: query, direction: .initial) { [weak self] result in
                guard let self else { return }
                guard result?.found == true else {
                    completion(DocumentReplaceResult(replacements: 0, findResult: result))
                    return
                }
                self.replaceSelectedText(query: query, with: replacement) { [weak self] replaced in
                    guard let self else { return }
                    guard replaced else {
                        completion(DocumentReplaceResult(replacements: 0, findResult: result))
                        return
                    }
                    self.finishPreviewReplacement(count: 1, query: query, completion: completion)
                }
            }
        }
    }

    func replaceAll(query: String,
                    with replacement: String,
                    completion: @escaping (DocumentReplaceResult?) -> Void) {
        guard !query.isEmpty, isReady, let webView else {
            completion(nil)
            return
        }
        let queryLiteral = Self.javaScriptStringLiteral(query)
        let replacementLiteral = Self.javaScriptStringLiteral(replacement)
        webView.evaluateJavaScript("""
            (function(query, replacement) {
                var content = document.getElementById('content');
                var selection = window.getSelection();
                if (!content || !selection || !query) return 0;

                var start = document.createRange();
                start.selectNodeContents(content);
                start.collapse(true);
                selection.removeAllRanges();
                selection.addRange(start);

                function selectionIsInsideContent() {
                    if (!selection.rangeCount) return false;
                    var node = selection.getRangeAt(0).commonAncestorContainer;
                    if (node.nodeType !== Node.ELEMENT_NODE) node = node.parentElement;
                    return node === content || content.contains(node);
                }

                function replaceSelection() {
                    var range = selection.getRangeAt(0);
                    var node = document.createTextNode(replacement);
                    range.deleteContents();
                    range.insertNode(node);
                    range.setStartAfter(node);
                    range.collapse(true);
                    selection.removeAllRanges();
                    selection.addRange(range);
                }

                var count = 0;
                while (window.find(query, false, false, false, false, false, false)) {
                    if (!selectionIsInsideContent()) break;
                    replaceSelection();
                    count += 1;
                    if (count >= 1000000) break;
                }
                if (count > 0) {
                    content.dispatchEvent(new Event('input', { bubbles: true }));
                }
                return count;
            })(\(queryLiteral), \(replacementLiteral));
            """) { [weak self] value, error in
            guard let self else { return }
            guard error == nil, let count = value as? Int else {
                completion(nil)
                return
            }
            self.finishPreviewReplacement(count: count, query: query, completion: completion)
        }
    }

    private func replaceSelectedText(query: String,
                                     with replacement: String,
                                     completion: @escaping (Bool) -> Void) {
        guard let webView else {
            completion(false)
            return
        }
        let queryLiteral = Self.javaScriptStringLiteral(query)
        let replacementLiteral = Self.javaScriptStringLiteral(replacement)
        webView.evaluateJavaScript("""
            (function(query, replacement) {
                var content = document.getElementById('content');
                var selection = window.getSelection();
                if (!content || !selection || selection.rangeCount === 0) return false;
                var range = selection.getRangeAt(0);
                var container = range.commonAncestorContainer;
                if (container.nodeType !== Node.ELEMENT_NODE) container = container.parentElement;
                if (!(container === content || content.contains(container))) return false;
                if (selection.toString().toLocaleLowerCase() !== query.toLocaleLowerCase()) return false;

                var node = document.createTextNode(replacement);
                range.deleteContents();
                range.insertNode(node);
                range.setStartAfter(node);
                range.collapse(true);
                selection.removeAllRanges();
                selection.addRange(range);
                content.dispatchEvent(new Event('input', { bubbles: true }));
                return true;
            })(\(queryLiteral), \(replacementLiteral));
            """) { value, error in
            completion(error == nil && (value as? Bool) == true)
        }
    }

    private func finishPreviewReplacement(
        count: Int,
        query: String,
        completion: @escaping (DocumentReplaceResult?) -> Void
    ) {
        find(query: query, direction: .next) { result in
            completion(DocumentReplaceResult(replacements: count, findResult: result))
        }
    }

    /// Reads the UTF-16 Markdown offset aligned with the top of the preview
    /// viewport. The page derives it from source ranges attached to rendered
    /// top-level blocks.
    func viewportSourceOffset(completion: @escaping (Int?) -> Void) {
        guard let webView else {
            completion(nil)
            return
        }
        webView.evaluateJavaScript(
            "window.aropytViewportSourceOffset ? window.aropytViewportSourceOffset() : null"
        ) { value, error in
            guard error == nil, let number = value as? NSNumber else {
                completion(nil)
                return
            }
            completion(number.intValue)
        }
    }

    /// Restores a UTF-16 Markdown viewport offset. Requests made while a new
    /// preview is rendering are retained and applied as soon as previewReady is
    /// received, preventing the initial load from resetting the position.
    func scrollToSourceOffset(_ offset: Int) {
        pendingViewportSourceOffset = max(0, offset)
        applyPendingViewportSourceOffsetIfPossible()
    }

    private func applyPendingViewportSourceOffsetIfPossible() {
        guard isReady, navigationDidFinish, let webView, let offset = pendingViewportSourceOffset else { return }
        webView.evaluateJavaScript(
            "window.aropytScrollToSourceOffset && window.aropytScrollToSourceOffset(\(offset))"
        ) { [weak self] _, error in
            guard let self, error == nil, self.pendingViewportSourceOffset == offset else { return }
            self.pendingViewportSourceOffset = nil
        }
    }

    /// Converts pending DOM edits back to Markdown. Concurrent callers share one
    /// conversion so mode switches and overlapping save requests cannot race.
    func flushPreviewEdits(completion: @escaping (Result<String?, Error>) -> Void) {
        guard isDirty else {
            completion(.success(nil))
            return
        }
        flushCompletions.append(completion)
        guard !isFlushing else { return }
        guard let webView else {
            finishFlush(.failure(FlushError.javaScript("Preview WebView is unavailable")))
            return
        }

        isFlushing = true
        let requestID = UUID().uuidString
        activeFlushRequestID = requestID
        let literal = Self.javaScriptStringLiteral(requestID)
        webView.evaluateJavaScript("window.aropytFlushPreviewEdits && window.aropytFlushPreviewEdits(\(literal))") {
            [weak self] _, error in
            guard let self, let error, self.activeFlushRequestID == requestID else { return }
            self.showLocalizedFlushError(reason: error.localizedDescription)
            self.finishFlush(.failure(FlushError.javaScript(error.localizedDescription)))
        }
    }

    private func finishFlush(_ result: Result<String?, Error>) {
        activeFlushRequestID = nil
        isFlushing = false
        if case .success = result {
            setDirty(false)
        }
        let completions = flushCompletions
        flushCompletions.removeAll()
        completions.forEach { $0(result) }
    }

    private func setDirty(_ dirty: Bool) {
        guard isDirty != dirty else { return }
        isDirty = dirty
        onDirtyStateChanged?(dirty)
    }

    private func showLocalizedFlushError(reason: String?) {
        let message: String
        if let reason, !reason.isEmpty {
            message = L10n.tr(
                "preview.flush.error_with_reason",
                "Could not convert Preview edits back to Markdown: %@. Your edits remain in Preview and the older Markdown was not saved.",
                reason
            )
        } else {
            message = L10n.tr(
                "preview.flush.error",
                "Could not convert Preview edits back to Markdown. Your edits remain in Preview and the older Markdown was not saved."
            )
        }
        let literal = Self.javaScriptStringLiteral(message)
        webView?.evaluateJavaScript("window.aropytShowFlushError && window.aropytShowFlushError(\(literal))")
    }

    @objc private func autoSavePreferencesDidChange(_ notification: Notification) {
        let enabled = AutoSavePreferences.shared.mode == .onChange
        let message = L10n.tr(
            "preview.autosave.on_change_warning",
            "On Change is active. Preview edits to this long document require repeated full-document conversion."
        )
        let literal = Self.javaScriptStringLiteral(message)
        webView?.evaluateJavaScript(
            "window.aropytSetAutoSaveWarning && window.aropytSetAutoSaveWarning(\(enabled), \(literal))"
        )
    }

    @objc private func syntaxPreferencesDidChange(_ notification: Notification) {
        guard !isDirty, !isFlushing, let markdown = lastSentMarkdown else {
            syntaxPreferenceReloadPending = true
            return
        }
        syntaxPreferenceReloadPending = false
        renderInternal(markdown: markdown, documentURL: renderedDocumentURL)
    }

    private func applyPendingSyntaxPreferenceIfPossible() {
        guard syntaxPreferenceReloadPending,
              !isDirty,
              !isFlushing,
              let markdown = lastSentMarkdown
        else { return }
        syntaxPreferenceReloadPending = false
        renderInternal(markdown: markdown, documentURL: renderedDocumentURL)
    }

    private static func javaScriptStringLiteral(_ string: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [string], options: [.fragmentsAllowed]))
            ?? Data("[\"\"]".utf8)
        guard var json = String(data: data, encoding: .utf8) else { return "\"\"" }
        if json.hasPrefix("[") { json.removeFirst() }
        if json.hasSuffix("]") { json.removeLast() }
        return json
    }

    private func handleMermaidExport(svg: String, suggestedName: String) {
        guard svg.contains("<svg") else { return }

        let safeName = URL(fileURLWithPath: suggestedName).lastPathComponent
        let fallbackName = safeName.isEmpty ? "mermaid-diagram.svg" : safeName
        let exportName = fallbackName.lowercased().hasSuffix(".svg")
            ? fallbackName
            : fallbackName + ".svg"
        if let onMermaidExportRequested {
            onMermaidExportRequested(svg, exportName)
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = exportName
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try svg.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                self?.showMermaidExportError(error)
            }
        }
        if let window = view.window {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private func showMermaidExportError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr(
            "preview.mermaid.export_error.title",
            "Could Not Export SVG"
        )
        alert.informativeText = L10n.tr(
            "preview.mermaid.export_error.body",
            "The Mermaid diagram could not be saved: %@",
            error.localizedDescription
        )
        if let window = view.window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        switch message.name {
        case "editingContext":
            contextHasTable = (message.body as? [String: Any])?["table"] as? Bool ?? false
            contextImage = (message.body as? [String: Any])?["image"] as? [String: Any]
        case "pasteTable":
            guard acceptsImagePaste, let body = message.body as? [String: Any],
                  let text = body["text"] as? String, let grid = TabularText.parse(text) else { return }
            if body["inTable"] as? Bool == true { tableCommand("paste", arguments: ["grid": grid]) }
            else {
                webView?.callAsyncJavaScript("return window.aropytInsertGrid(grid);", arguments: ["grid": grid], in: nil, in: .page, completionHandler: nil)
            }
        case "markdownChanged":
            guard let md = message.body as? String else { return }
            lastSentMarkdown = md
            setDirty(false)
            onMarkdownEdited?(md)
            applyPendingSyntaxPreferenceIfPossible()
        case "openLink":
            guard let s = message.body as? String,
                  let url = URL(string: s) else { return }
            NSWorkspace.shared.open(url)
        case "exportMermaid":
            guard
                let body = message.body as? [String: Any],
                let svg = body["svg"] as? String,
                let suggestedName = body["suggestedName"] as? String
            else { return }
            handleMermaidExport(svg: svg, suggestedName: suggestedName)
        case "pasteImage":
            guard acceptsImagePaste else { return }
            onPasteImageRequested?()
        case "previewReady":
            if let body = message.body as? [String: Any],
               let generation = body["generation"] as? Int,
               generation != renderGeneration {
                return
            }
            isReady = true
            webView?.evaluateJavaScript("window.aropytImageResizeLabel = \(Self.javaScriptStringLiteral(L10n.tr("image.edit.resize_handle", "Drag to resize image")))")
            renderState = .ready
            applyPendingViewportSourceOffsetIfPossible()
            onRenderReady?()
        case "previewDirty":
            guard let dirty = message.body as? Bool else { return }
            setDirty(dirty)
        case "previewState":
            guard
                let body = message.body as? [String: Any],
                let generation = body["generation"] as? Int,
                generation == renderGeneration,
                let phase = body["phase"] as? String
            else { return }
            if phase == "complete" {
                renderState = .ready
            } else {
                renderState = .rendering(
                    completed: body["completed"] as? Int ?? 0,
                    total: body["total"] as? Int ?? 0
                )
            }
        case "previewFlushResult":
            guard
                let body = message.body as? [String: Any],
                let requestID = body["requestID"] as? String,
                requestID == activeFlushRequestID,
                let success = body["success"] as? Bool
            else { return }
            if success {
                let markdown = body["markdown"] as? String
                if let markdown { lastSentMarkdown = markdown }
                finishFlush(.success(markdown))
                applyPendingSyntaxPreferenceIfPossible()
            } else {
                let reason = body["error"] as? String ?? ""
                showLocalizedFlushError(reason: reason)
                finishFlush(.failure(FlushError.conversion(reason)))
            }
        default:
            break
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hasCommittedDocument = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        navigationDidFinish = true
        if !isExportRendering {
            applyTypographyStyle()
        }
        applyPendingViewportSourceOffsetIfPossible()
    }

    @objc private func typographyPreferencesDidChange(_ notification: Notification) {
        applyTypographyStyle()
    }

    func applyTypographyStyle() {
        guard let webView, navigationDidFinish else { return }
        let css = TypographyPreferences.shared.previewTypography().stylesheet()
        guard let encoded = try? JSONEncoder().encode(css),
              let literal = String(data: encoded, encoding: .utf8) else {
            return
        }
        let script = """
        (() => {
            let style = document.getElementById('aropyt-typography-style');
            if (!style) {
                style = document.createElement('style');
                style.id = 'aropyt-typography-style';
                document.head.appendChild(style);
            }
            style.textContent = \(literal);
        })();
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!,
                 withError error: Error) {
        lastNavigationErrorDescription = error.localizedDescription
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        lastNavigationErrorDescription = error.localizedDescription
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // contenteditable 下点击链接默认不会触发 navigation，但保险起见拦截一下
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}

private final class PreviewDocumentSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "aropyt-document"
    static let rootBaseURL = URL(string: "\(scheme)://local/")!

    static func baseURL(for documentURL: URL?) -> URL? {
        guard let documentURL else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "local"
        var directoryPath = documentURL.deletingLastPathComponent().standardizedFileURL.path
        if !directoryPath.hasSuffix("/") {
            directoryPath += "/"
        }
        components.path = directoryPath
        return components.url
    }

    static func url(for fileURL: URL) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "local"
        components.path = fileURL.standardizedFileURL.path
        return components.url
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard
            let requestURL = urlSchemeTask.request.url,
            requestURL.scheme == Self.scheme,
            requestURL.host == "local"
        else {
            fail(urlSchemeTask, code: NSURLErrorBadURL)
            return
        }

        let fileURL = URL(fileURLWithPath: requestURL.path).resolvingSymlinksInPath()
        guard let mimeType = Self.imageMIMEType(for: fileURL.pathExtension) else {
            fail(urlSchemeTask, code: NSURLErrorNoPermissionsToReadFile)
            return
        }

        do {
            let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
            let response = URLResponse(
                url: requestURL,
                mimeType: mimeType,
                expectedContentLength: data.count,
                textEncodingName: nil
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask, code: Int) {
        task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
    }

    private static func imageMIMEType(for pathExtension: String) -> String? {
        guard let type = UTType(filenameExtension: pathExtension), type.conforms(to: .image) else {
            return nil
        }
        return type.preferredMIMEType ?? "application/octet-stream"
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

private final class PreviewResourceSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "aropyt-resource"
    static let baseURL = URL(string: "\(scheme)://local/")!

    private let resourceDirectory: URL

    init(resourceDirectory: URL) {
        self.resourceDirectory = resourceDirectory.resolvingSymlinksInPath()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let requestURL = urlSchemeTask.request.url else {
            fail(urlSchemeTask, code: NSURLErrorBadURL)
            return
        }

        let relativePath = requestURL.path.removingPercentEncoding?
            .trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        guard !relativePath.isEmpty, !relativePath.split(separator: "/").contains("..") else {
            fail(urlSchemeTask, code: NSURLErrorBadURL)
            return
        }

        let fileURL = resourceDirectory.appendingPathComponent(relativePath).resolvingSymlinksInPath()
        let rootPath = resourceDirectory.path.hasSuffix("/")
            ? resourceDirectory.path
            : resourceDirectory.path + "/"
        guard fileURL.path.hasPrefix(rootPath) else {
            fail(urlSchemeTask, code: NSURLErrorNoPermissionsToReadFile)
            return
        }

        do {
            let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
            let response = URLResponse(
                url: requestURL,
                mimeType: Self.mimeType(for: fileURL.pathExtension),
                expectedContentLength: data.count,
                textEncodingName: Self.textEncoding(for: fileURL.pathExtension)
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask, code: Int) {
        task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
    }

    private static func mimeType(for pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "js": return "text/javascript"
        case "css": return "text/css"
        case "woff2": return "font/woff2"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        default: return "application/octet-stream"
        }
    }

    private static func textEncoding(for pathExtension: String) -> String? {
        switch pathExtension.lowercased() {
        case "js", "css", "svg": return "utf-8"
        default: return nil
        }
    }
}
