import Foundation

public struct PreviewRenderConfiguration: Sendable {
    public var isLongDocument: Bool
    public var isExporting: Bool
    public var generation: Int
    public var progressText: String
    public var completeText: String
    public var convertingText: String
    public var autoSaveWarningText: String
    public var showsAutoSaveWarning: Bool
    public var supportsBackslashMathDelimiters: Bool
    public var supportsMathCodeBlocks: Bool
    public var showsCodeBlockLineNumbers: Bool
    public var wrapsCodeBlockLines: Bool
    public var imageBaseURL: String?
    public var mermaidZoomOutText: String
    public var mermaidZoomInText: String
    public var mermaidResetText: String
    public var mermaidExportText: String
    public var mermaidPanText: String
    public var typography: PreviewTypography

    public init(isLongDocument: Bool,
                isExporting: Bool = false,
                generation: Int = 1,
                progressText: String = "Rendering preview… %d of %d blocks",
                completeText: String = "Preview complete",
                convertingText: String = "Converting preview edits…",
                autoSaveWarningText: String = "On Change is active. Preview edits to this long document require repeated full-document conversion.",
                showsAutoSaveWarning: Bool = false,
                supportsBackslashMathDelimiters: Bool = false,
                supportsMathCodeBlocks: Bool = false,
                showsCodeBlockLineNumbers: Bool = true,
                wrapsCodeBlockLines: Bool = true,
                imageBaseURL: String? = nil,
                mermaidZoomOutText: String = "Zoom out",
                mermaidZoomInText: String = "Zoom in",
                mermaidResetText: String = "Reset view",
                mermaidExportText: String = "Export SVG",
                mermaidPanText: String = "Drag to pan the diagram",
                typography: PreviewTypography = PreviewTypography()) {
        self.isLongDocument = isLongDocument
        self.isExporting = isExporting
        self.generation = generation
        self.progressText = progressText
        self.completeText = completeText
        self.convertingText = convertingText
        self.autoSaveWarningText = autoSaveWarningText
        self.showsAutoSaveWarning = showsAutoSaveWarning
        self.supportsBackslashMathDelimiters = supportsBackslashMathDelimiters
        self.supportsMathCodeBlocks = supportsMathCodeBlocks
        self.showsCodeBlockLineNumbers = showsCodeBlockLineNumbers
        self.wrapsCodeBlockLines = wrapsCodeBlockLines
        self.imageBaseURL = imageBaseURL
        self.mermaidZoomOutText = mermaidZoomOutText
        self.mermaidZoomInText = mermaidZoomInText
        self.mermaidResetText = mermaidResetText
        self.mermaidExportText = mermaidExportText
        self.mermaidPanText = mermaidPanText
        self.typography = typography
    }
}

/// 纯 Swift 的 Markdown HTML 模板生成器。
///
/// 这里只负责把 markdown 字符串嵌入到一个 HTML 文档里，由 WebView 中的 marked.js
/// 真正解析，并用 KaTeX / Mermaid 渲染公式和图表。这样做的好处是渲染规则与 GFM
/// 完全一致，且离线可用。
///
/// 预览模式同时是可编辑的：`<article>` 设了 `contenteditable=true`，
/// 内嵌脚本会监听 `input` 事件，用 turndown.js 把 HTML 反向转回 markdown，
/// 再通过 `window.webkit.messageHandlers.markdownChanged` 回传 Swift 端。
public enum MarkdownRenderer {

    /// 生成完整 HTML 文档。WebView 应使用 baseURL 指向 Resources 目录，
    /// 这样 `marked.umd.js` / `highlight.min.js` / `mermaid.min.js` 等资源的相对路径
    /// 才能解析。
    public static func htmlDocument(for markdown: String) -> String {
        htmlDocument(
            for: markdown,
            configuration: PreviewRenderConfiguration(
                isLongDocument: LongDocumentPolicy.isLongDocument(markdown)
            )
        )
    }

    public static func htmlDocument(for markdown: String,
                                    configuration: PreviewRenderConfiguration) -> String {
        let payload = jsStringLiteral(markdown)
        let progressText = jsStringLiteral(configuration.progressText)
        let completeText = jsStringLiteral(configuration.completeText)
        let convertingText = jsStringLiteral(configuration.convertingText)
        let autoSaveWarningText = jsStringLiteral(configuration.autoSaveWarningText)
        let imageBaseURL = configuration.imageBaseURL.map(jsStringLiteral) ?? "null"
        let mermaidZoomOutText = jsStringLiteral(configuration.mermaidZoomOutText)
        let mermaidZoomInText = jsStringLiteral(configuration.mermaidZoomInText)
        let mermaidResetText = jsStringLiteral(configuration.mermaidResetText)
        let mermaidExportText = jsStringLiteral(configuration.mermaidExportText)
        let mermaidPanText = jsStringLiteral(configuration.mermaidPanText)
        let horizontalPadding = PreviewLayoutMetrics.horizontalPadding
        let maximumContentWidth = PreviewLayoutMetrics.maximumContentWidth
        let typographyCSS = configuration.typography.stylesheet()
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>Preview</title>
            <link rel="stylesheet" href="github-markdown.css">
            <link rel="stylesheet" href="github.min.css" media="(prefers-color-scheme: light)">
            <link rel="stylesheet" href="github-dark.min.css" media="(prefers-color-scheme: dark)">
            <link rel="stylesheet" href="katex.min.css">
            <style>
                :root { color-scheme: light dark; }
                body {
                    margin: 0;
                    padding: 24px \(horizontalPadding)px 64px \(horizontalPadding)px;
                    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif;
                    background: #ffffff;
                    color: #1f2328;
                }
                @media (prefers-color-scheme: dark) {
                    body { background: #0d1117; color: #e6edf3; }
                }
                .markdown-body {
                    box-sizing: border-box;
                    max-width: \(maximumContentWidth)px;
                    margin: 0 auto;
                    background: transparent;
                    color: inherit;
                    outline: none;
                    caret-color: auto;
                }
                .markdown-body:focus { outline: none; }
                .markdown-body img { max-width: 100%; }

                /* 代码块容器 */
                .markdown-body pre {
                    background: #f6f8fa;
                    border-radius: 6px;
                    padding: 0;
                    overflow: auto;
                }
                .markdown-body pre.aropyt-code-block {
                    align-items: stretch;
                    display: flex;
                }
                .markdown-body pre.aropyt-code-wrap {
                    overflow-x: hidden;
                }
                .markdown-body pre.aropyt-code-nowrap {
                    overflow-x: auto;
                }
                .markdown-body pre code,
                .markdown-body pre code.hljs {
                    display: block;
                    padding: 14px 16px;
                    background: transparent;
                    color: #1f2328;
                    font-size: 13px;
                    line-height: 1.5;
                    border-radius: 6px;
                }
                .markdown-body pre.aropyt-code-wrap code {
                    flex: 1 1 auto;
                    min-width: 0;
                    overflow-wrap: anywhere;
                    white-space: pre-wrap;
                }
                .markdown-body pre.aropyt-code-nowrap code {
                    flex: 1 0 auto;
                    min-width: max-content;
                    white-space: pre;
                }
                .aropyt-code-line-numbers {
                    background: #eef1f4;
                    border-right: 1px solid rgba(110,118,129,0.22);
                    box-sizing: border-box;
                    color: #8c959f;
                    flex: 0 0 auto;
                    font-family: ui-monospace, SFMono-Regular, SF Mono, Menlo, Consolas, monospace;
                    font-size: 13px;
                    line-height: 1.5;
                    padding: 14px 10px 14px 12px;
                    position: sticky;
                    left: 0;
                    text-align: right;
                    user-select: none;
                    white-space: pre;
                    z-index: 1;
                }
                .aropyt-math-metadata-sentinel { display: none; }
                /* 行内 code */
                .markdown-body code:not(pre code) {
                    background: rgba(175,184,193,0.2);
                    color: inherit;
                    padding: 2px 6px;
                    border-radius: 4px;
                    font-size: 0.9em;
                }
                /* contenteditable 下，链接默认无法点击；视觉上提示 cmd+click */
                .markdown-body a { cursor: pointer; }
                .markdown-body .katex {
                    font-size: 1.06em;
                }
                .markdown-body .katex-display {
                    overflow-x: auto;
                    overflow-y: hidden;
                    padding: 4px 0;
                }
                .markdown-body .aropyt-math-block {
                    display: block;
                    margin: 1em 0;
                    text-align: center;
                }
                .markdown-body .aropyt-math-block > .katex-display {
                    margin: 0;
                }
                .markdown-body .aropyt-mermaid {
                    border: 1px solid rgba(110,118,129,0.28);
                    border-radius: 8px;
                    display: flex;
                    flex-direction: column;
                    margin: 1em 0;
                    overflow: hidden;
                }
                .aropyt-mermaid-toolbar {
                    align-items: center;
                    background: rgba(175,184,193,0.10);
                    border-bottom: 1px solid rgba(110,118,129,0.24);
                    display: flex;
                    flex: 0 0 auto;
                    gap: 5px;
                    justify-content: flex-end;
                    min-height: 30px;
                    padding: 4px 6px;
                }
                .aropyt-mermaid-toolbar button {
                    appearance: none;
                    background: transparent;
                    border: 1px solid rgba(110,118,129,0.35);
                    border-radius: 5px;
                    color: inherit;
                    cursor: pointer;
                    font: inherit;
                    font-size: 12px;
                    line-height: 20px;
                    min-width: 26px;
                    padding: 0 7px;
                }
                .aropyt-mermaid-toolbar button:hover:not(:disabled) {
                    background: rgba(175,184,193,0.22);
                }
                .aropyt-mermaid-toolbar button:disabled {
                    cursor: default;
                    opacity: 0.4;
                }
                .aropyt-mermaid-zoom-value {
                    font-size: 12px;
                    min-width: 42px;
                    text-align: center;
                }
                .aropyt-mermaid-viewport {
                    cursor: grab;
                    height: 220px;
                    min-height: 180px;
                    overflow: hidden;
                    position: relative;
                    touch-action: none;
                    user-select: none;
                }
                .aropyt-mermaid-viewport.aropyt-is-panning { cursor: grabbing; }
                .aropyt-mermaid-canvas {
                    align-items: center;
                    display: flex;
                    height: 100%;
                    justify-content: center;
                    width: 100%;
                }
                .aropyt-mermaid-render-target {
                    align-items: center;
                    display: flex;
                    height: 100%;
                    justify-content: center;
                    width: 100%;
                }
                .markdown-body .aropyt-mermaid svg {
                    height: auto;
                    max-height: calc(100% - 24px);
                    max-width: calc(100% - 24px);
                    shape-rendering: geometricPrecision;
                    text-rendering: geometricPrecision;
                }
                #preview-status {
                    box-sizing: border-box;
                    max-width: 920px;
                    margin: 0 auto 14px auto;
                    padding: 9px 12px;
                    border: 1px solid rgba(110,118,129,0.35);
                    border-radius: 6px;
                    color: #57606a;
                    background: rgba(175,184,193,0.12);
                    font-size: 12px;
                    line-height: 1.45;
                }
                #preview-status[hidden], #preview-progress[hidden], #preview-warning[hidden] { display: none; }
                #preview-warning { color: #9a6700; }
                #preview-error { color: #cf222e; }
                .aropyt-render-batch { display: contents; }
                @media (prefers-color-scheme: dark) {
                    .markdown-body pre {
                        background: #161b22;
                    }
                    .markdown-body pre code,
                    .markdown-body pre code.hljs {
                        color: #e6edf3;
                    }
                    .markdown-body code:not(pre code) {
                        background: rgba(110,118,129,0.4);
                    }
                    .aropyt-code-line-numbers {
                        background: #1c2128;
                        border-right-color: rgba(139,148,158,0.24);
                        color: #6e7681;
                    }
                    #preview-status { color: #8c959f; }
                    #preview-warning { color: #d29922; }
                    #preview-error { color: #ff7b72; }
                    .aropyt-mermaid-toolbar { background: rgba(110,118,129,0.14); }
                }
            </style>
            <style id="aropyt-typography-style">
                \(typographyCSS)
            </style>
            <script src="marked.umd.js"></script>
            <script src="highlight.min.js"></script>
            <script src="katex.min.js"></script>
            <script src="auto-render.min.js"></script>
            <script src="turndown.js"></script>
            <script src="turndown-plugin-gfm.js"></script>
            <script src="editing-tools.js"></script>
        </head>
        <body>
            <div id="preview-status" role="status" aria-live="polite" hidden>
                <div id="preview-progress" hidden></div>
                <div id="preview-warning" hidden></div>
                <div id="preview-error" hidden></div>
            </div>
            <article id="content" class="markdown-body" contenteditable="false" spellcheck="false" tabindex="0" autofocus></article>
            <script>
                (function() {
                    var raw = \(payload);
                    var content = document.getElementById('content');
                    var statusArea = document.getElementById('preview-status');
                    var progressLabel = document.getElementById('preview-progress');
                    var warningLabel = document.getElementById('preview-warning');
                    var errorLabel = document.getElementById('preview-error');
                    var isLongDocument = \(configuration.isLongDocument ? "true" : "false");
                    var renderGeneration = \(configuration.generation);
                    var progressText = \(progressText);
                    var completeText = \(completeText);
                    var convertingText = \(convertingText);
                    var autoSaveWarningText = \(autoSaveWarningText);
                    var mermaidZoomOutText = \(mermaidZoomOutText);
                    var mermaidZoomInText = \(mermaidZoomInText);
                    var mermaidResetText = \(mermaidResetText);
                    var mermaidExportText = \(mermaidExportText);
                    var mermaidPanText = \(mermaidPanText);
                    var showsAutoSaveWarning = \(configuration.showsAutoSaveWarning ? "true" : "false");
                    var supportsBackslashMathDelimiters = \(configuration.supportsBackslashMathDelimiters ? "true" : "false");
                    var supportsMathCodeBlocks = \(configuration.supportsMathCodeBlocks ? "true" : "false");
                    var showsCodeBlockLineNumbers = \(configuration.showsCodeBlockLineNumbers ? "true" : "false");
                    var wrapsCodeBlockLines = \(configuration.wrapsCodeBlockLines ? "true" : "false");
                    var imageBaseURL = \(imageBaseURL);
                    var renderCancelled = false;
                    var renderComplete = false;
                    var isExporting = \(configuration.isExporting ? "true" : "false");
                    var exportMermaidJobs = [];
                    var protectedMathSegments = [];

                    window.__aropytRenderGeneration = renderGeneration;

                    function isCurrentRender() {
                        return !renderCancelled
                            && window.__aropytRenderGeneration === renderGeneration;
                    }

                    function updateStatusVisibility() {
                        statusArea.hidden = progressLabel.hidden
                            && warningLabel.hidden
                            && errorLabel.hidden;
                    }

                    function formatProgress(completed, total) {
                        return progressText.replace('%d', String(completed)).replace('%d', String(total));
                    }

                    function setProgress(message) {
                        progressLabel.textContent = message || '';
                        progressLabel.hidden = !message;
                        updateStatusVisibility();
                    }

                    function setError(message) {
                        errorLabel.textContent = message || '';
                        errorLabel.hidden = !message;
                        updateStatusVisibility();
                    }
                    window.aropytShowFlushError = setError;

                    window.aropytSetAutoSaveWarning = function(show, message) {
                        showsAutoSaveWarning = !!show;
                        if (message) autoSaveWarningText = message;
                        warningLabel.textContent = autoSaveWarningText;
                        warningLabel.hidden = !(isLongDocument && showsAutoSaveWarning);
                        updateStatusVisibility();
                    };
                    window.aropytSetAutoSaveWarning(showsAutoSaveWarning, autoSaveWarningText);

                    function mathKey(index) {
                        return 'AROPYTMATHSEGMENT' + index + 'END';
                    }

                    function stashMath(segment, display, sourceStart, protectedStart) {
                        var key = mathKey(protectedMathSegments.length);
                        var delimiter = 'single-dollar';
                        if (segment.startsWith('$$')) delimiter = 'double-dollar';
                        else if (segment.startsWith('\\\\[')) delimiter = 'backslash-bracket';
                        else if (segment.startsWith('\\\\(')) delimiter = 'backslash-parenthesis';
                        protectedMathSegments.push({
                            segment: segment,
                            display: display,
                            delimiter: delimiter,
                            sourceStart: sourceStart,
                            sourceEnd: sourceStart + segment.length,
                            protectedStart: protectedStart,
                            protectedEnd: protectedStart + key.length
                        });
                        return key;
                    }

                    function findBackslashDelimitedEnd(markdown, start, closeChar) {
                        for (var i = start; i < markdown.length - 1; i++) {
                            if (markdown.charCodeAt(i) === 92 && markdown.charAt(i + 1) === closeChar) {
                                return i + 2;
                            }
                        }
                        return -1;
                    }

                    function findInlineDollarEnd(markdown, start) {
                        for (var i = start; i < markdown.length; i++) {
                            var ch = markdown.charAt(i);
                            if (ch === '\\n') return -1;
                            if (ch === '$' && markdown.charAt(i - 1) !== '\\\\') {
                                return i + 1;
                            }
                        }
                        return -1;
                    }

                    function protectMathSegments(markdown) {
                        protectedMathSegments = [];
                        var output = '';
                        var i = 0;
                        while (i < markdown.length) {
                            if (markdown.startsWith('$$', i)) {
                                var displayDollarEnd = markdown.indexOf('$$', i + 2);
                                if (displayDollarEnd !== -1) {
                                    output += stashMath(
                                        markdown.slice(i, displayDollarEnd + 2),
                                        true,
                                        i,
                                        output.length
                                    );
                                    i = displayDollarEnd + 2;
                                    continue;
                                }
                            }

                            if (supportsBackslashMathDelimiters
                                && markdown.charCodeAt(i) === 92
                                && markdown.charAt(i + 1) === '[') {
                                var displayBracketEnd = findBackslashDelimitedEnd(markdown, i + 2, ']');
                                if (displayBracketEnd !== -1) {
                                    output += stashMath(
                                        markdown.slice(i, displayBracketEnd),
                                        true,
                                        i,
                                        output.length
                                    );
                                    i = displayBracketEnd;
                                    continue;
                                }
                            }

                            if (supportsBackslashMathDelimiters
                                && markdown.charCodeAt(i) === 92
                                && markdown.charAt(i + 1) === '(') {
                                var inlineParenEnd = findBackslashDelimitedEnd(markdown, i + 2, ')');
                                if (inlineParenEnd !== -1) {
                                    output += stashMath(
                                        markdown.slice(i, inlineParenEnd),
                                        false,
                                        i,
                                        output.length
                                    );
                                    i = inlineParenEnd;
                                    continue;
                                }
                            }

                            if (markdown.charAt(i) === '$'
                                && markdown.charAt(i + 1) !== '$'
                                && markdown.charAt(i - 1) !== '\\\\'
                                && markdown.charAt(i + 1) !== ' ') {
                                var inlineDollarEnd = findInlineDollarEnd(markdown, i + 1);
                                if (inlineDollarEnd !== -1 && markdown.charAt(inlineDollarEnd - 2) !== ' ') {
                                    output += stashMath(
                                        markdown.slice(i, inlineDollarEnd),
                                        false,
                                        i,
                                        output.length
                                    );
                                    i = inlineDollarEnd;
                                    continue;
                                }
                            }

                            output += markdown.charAt(i);
                            i += 1;
                        }
                        return output;
                    }

                    function originalOffsetForProtectedOffset(offset) {
                        var delta = 0;
                        for (var i = 0; i < protectedMathSegments.length; i++) {
                            var record = protectedMathSegments[i];
                            if (offset < record.protectedStart) return offset + delta;
                            if (offset <= record.protectedEnd) {
                                var protectedLength = record.protectedEnd - record.protectedStart;
                                var sourceLength = record.sourceEnd - record.sourceStart;
                                if (protectedLength <= 0) return record.sourceStart;
                                var fraction = (offset - record.protectedStart) / protectedLength;
                                return Math.round(record.sourceStart + sourceLength * fraction);
                            }
                            delta += (record.sourceEnd - record.sourceStart)
                                - (record.protectedEnd - record.protectedStart);
                        }
                        return offset + delta;
                    }

                    function escapeHtmlText(value) {
                        return value.replace(/[&<>]/g, function(ch) {
                            if (ch === '&') return '&amp;';
                            if (ch === '<') return '&lt;';
                            return '&gt;';
                        });
                    }

                    function restoreMathSegments(html) {
                        var restored = html;
                        var indexes = {};
                        var match;
                        var keyPattern = /AROPYTMATHSEGMENT(\\d+)END/g;
                        while ((match = keyPattern.exec(html)) !== null) {
                            indexes[match[1]] = true;
                        }
                        Object.keys(indexes).forEach(function(indexText) {
                            var index = Number(indexText);
                            var record = protectedMathSegments[index];
                            if (!record) return;
                            var key = mathKey(index);
                            var mathHtml = escapeHtmlText(record.segment);
                            var metadata = ' data-aropyt-math-source="'
                                + encodeURIComponent(record.segment)
                                + '" data-aropyt-math-display="'
                                + (record.display ? 'true' : 'false')
                                + '" data-aropyt-math-delimiter="'
                                + record.delimiter
                                + '"';
                            if (record.display) {
                                var blockHtml = '<div class="aropyt-math-block aropyt-math-segment"'
                                    + metadata + '>' + mathHtml + '</div>';
                                restored = restored.replaceAll('<p>' + key + '</p>', blockHtml);
                                restored = restored.replaceAll(key, blockHtml);
                            } else {
                                var inlineHtml = '<span class="aropyt-math-segment"'
                                    + metadata + '>' + mathHtml + '</span>';
                                restored = restored.replaceAll(key, inlineHtml);
                            }
                        });
                        return restored;
                    }

                    function renderMath(root) {
                        if (!window.renderMathInElement) return;
                        try {
                            var delimiters = [
                                { left: '$$', right: '$$', display: true }
                            ];
                            if (supportsBackslashMathDelimiters) {
                                delimiters.push(
                                    { left: '\\\\[', right: '\\\\]', display: true },
                                    { left: '\\\\(', right: '\\\\)', display: false }
                                );
                            }
                            delimiters.push({ left: '$', right: '$', display: false });
                            renderMathInElement(root, {
                                delimiters: delimiters,
                                throwOnError: false,
                                strict: 'ignore',
                                ignoredTags: [
                                    'script',
                                    'noscript',
                                    'style',
                                    'textarea',
                                    'pre',
                                    'code',
                                    'option'
                                ]
                            });
                        } catch (e) {
                            console.error('math render failed:', e);
                        }
                    }

                    function prepareMathCodeBlocks(root) {
                        if (!supportsMathCodeBlocks || !window.katex) return;
                        root.querySelectorAll('pre > code.language-math').forEach(function(code) {
                            var pre = code.parentElement;
                            if (!pre) return;
                            var source = code.textContent || '';
                            if (source.endsWith('\\n')) source = source.slice(0, -1);
                            var markdown = '```math\\n' + source + '\\n```';
                            var block = document.createElement('div');
                            block.className = 'aropyt-math-block aropyt-math-segment';
                            block.setAttribute('data-aropyt-math-source', encodeURIComponent(markdown));
                            block.setAttribute('data-aropyt-math-display', 'true');
                            block.setAttribute('data-aropyt-math-delimiter', 'fenced-math');
                            try {
                                katex.render(source, block, {
                                    displayMode: true,
                                    throwOnError: false,
                                    strict: 'ignore'
                                });
                            } catch (_) {
                                block.textContent = source;
                            }
                            var sentinel = document.createElement('span');
                            sentinel.className = 'aropyt-math-metadata-sentinel';
                            sentinel.setAttribute('aria-hidden', 'true');
                            sentinel.textContent = '\\u200b';
                            block.appendChild(sentinel);
                            pre.replaceWith(block);
                        });
                    }

                    function applyCodeBlockPreferences(root) {
                        function codeTextRecords(code) {
                            var walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT);
                            var records = [];
                            var total = 0;
                            var node;
                            while ((node = walker.nextNode())) {
                                var length = node.nodeValue.length;
                                records.push({ node: node, start: total, end: total + length });
                                total += length;
                            }
                            return records;
                        }

                        function codeTextPosition(records, requestedOffset) {
                            var offset = Math.max(0, requestedOffset);
                            var low = 0;
                            var high = records.length - 1;
                            while (low <= high) {
                                var middle = Math.floor((low + high) / 2);
                                var record = records[middle];
                                if (offset < record.start) high = middle - 1;
                                else if (offset > record.end) low = middle + 1;
                                else return { node: record.node, offset: offset - record.start };
                            }
                            var last = records[records.length - 1];
                            return last
                                ? { node: last.node, offset: last.node.nodeValue.length }
                                : null;
                        }

                        function visualLineCount(textRecords, start, end) {
                            if (end <= start) return 1;
                            if (textRecords.length === 0) return 1;

                            var startPosition = codeTextPosition(textRecords, start);
                            var endPosition = codeTextPosition(textRecords, end);
                            if (!startPosition || !endPosition) return 1;
                            var range = document.createRange();
                            range.setStart(startPosition.node, startPosition.offset);
                            range.setEnd(endPosition.node, endPosition.offset);
                            var tops = [];
                            Array.prototype.forEach.call(range.getClientRects(), function(rect) {
                                if (rect.width <= 0) return;
                                var top = Math.round(rect.top * 2) / 2;
                                if (tops.indexOf(top) === -1) tops.push(top);
                            });
                            return Math.max(1, tops.length);
                        }

                        function updateLineNumberGutter(pre, code, gutter) {
                            var text = code.textContent || '';
                            if (text.endsWith('\\n')) text = text.slice(0, -1);
                            var lines = text.split('\\n');
                            if (lines.length === 0) lines = [''];
                            var textRecords = wrapsCodeBlockLines ? codeTextRecords(code) : [];
                            var labels = [];
                            var offset = 0;
                            lines.forEach(function(line, index) {
                                labels.push(String(index + 1));
                                if (wrapsCodeBlockLines) {
                                    var visualLines = visualLineCount(
                                        textRecords,
                                        offset,
                                        offset + line.length
                                    );
                                    for (var extra = 1; extra < visualLines; extra++) labels.push('');
                                }
                                offset += line.length + 1;
                            });
                            gutter.textContent = labels.join('\\n');
                        }

                        root.querySelectorAll('pre').forEach(function(pre) {
                            var code = Array.prototype.find.call(pre.children, function(child) {
                                return child.nodeName === 'CODE';
                            });
                            if (!code) return;

                            pre.classList.add('aropyt-code-block');
                            pre.classList.toggle('aropyt-code-wrap', wrapsCodeBlockLines);
                            pre.classList.toggle('aropyt-code-nowrap', !wrapsCodeBlockLines);
                            if (!showsCodeBlockLineNumbers) return;

                            var gutter = document.createElement('span');
                            gutter.className = 'aropyt-code-line-numbers';
                            gutter.setAttribute('contenteditable', 'false');
                            gutter.setAttribute('aria-hidden', 'true');
                            pre.insertBefore(gutter, code);

                            var updateGutter = function() {
                                window.setTimeout(function() {
                                    if (!pre.isConnected) return;
                                    try {
                                        updateLineNumberGutter(pre, code, gutter);
                                    } catch (error) {
                                        var fallbackText = code.textContent || '';
                                        if (fallbackText.endsWith('\\n')) {
                                            fallbackText = fallbackText.slice(0, -1);
                                        }
                                        gutter.textContent = fallbackText.split('\\n').map(
                                            function(_, index) { return String(index + 1); }
                                        ).join('\\n');
                                        pre.setAttribute(
                                            'data-aropyt-line-number-error',
                                            String(error && error.message ? error.message : error)
                                        );
                                    }
                                }, 0);
                            };
                            updateGutter();
                            if (window.ResizeObserver) {
                                var resizeObserver = new ResizeObserver(updateGutter);
                                resizeObserver.observe(pre);
                                pre._aropytLineNumberResizeObserver = resizeObserver;
                            }
                            var mutationObserver = new MutationObserver(updateGutter);
                            mutationObserver.observe(code, {
                                childList: true,
                                characterData: true,
                                subtree: true
                            });
                            pre._aropytLineNumberMutationObserver = mutationObserver;
                        });
                    }

                    var mermaidObserver = null;
                    var mermaidLoadPromise = null;
                    var mermaidMinimumZoom = 0.5;
                    var mermaidMaximumZoom = 5;
                    var mermaidZoomStep = 0.25;

                    function mermaidViewBoxString(viewBox) {
                        return [viewBox.x, viewBox.y, viewBox.width, viewBox.height].join(' ');
                    }

                    function updateMermaidViewport(diagram) {
                        var state = diagram._aropytMermaidState;
                        if (!state) return;
                        if (state.svg && state.baseViewBox) {
                            var visibleWidth = state.baseViewBox.width / state.zoom;
                            var visibleHeight = state.baseViewBox.height / state.zoom;
                            var svgRect = state.svg.getBoundingClientRect();
                            var unitsPerPixelX = visibleWidth / Math.max(1, svgRect.width);
                            var unitsPerPixelY = visibleHeight / Math.max(1, svgRect.height);
                            var visibleViewBox = {
                                x: state.baseViewBox.x
                                    + (state.baseViewBox.width - visibleWidth) / 2
                                    - state.panX * unitsPerPixelX,
                                y: state.baseViewBox.y
                                    + (state.baseViewBox.height - visibleHeight) / 2
                                    - state.panY * unitsPerPixelY,
                                width: visibleWidth,
                                height: visibleHeight
                            };
                            state.svg.setAttribute('viewBox', mermaidViewBoxString(visibleViewBox));
                        }
                        state.zoomValue.textContent = Math.round(state.zoom * 100) + '%';
                        state.zoomOut.disabled = state.zoom <= mermaidMinimumZoom;
                        state.zoomIn.disabled = state.zoom >= mermaidMaximumZoom;
                        diagram.setAttribute('data-mermaid-zoom', String(state.zoom));
                        diagram.setAttribute('data-mermaid-pan-x', String(state.panX));
                        diagram.setAttribute('data-mermaid-pan-y', String(state.panY));
                    }

                    function setMermaidZoom(diagram, nextZoom) {
                        var state = diagram._aropytMermaidState;
                        if (!state) return;
                        state.zoom = Math.max(
                            mermaidMinimumZoom,
                            Math.min(mermaidMaximumZoom, Math.round(nextZoom * 100) / 100)
                        );
                        updateMermaidViewport(diagram);
                    }

                    function resetMermaidView(diagram) {
                        var state = diagram._aropytMermaidState;
                        if (!state) return;
                        state.zoom = 1;
                        state.panX = 0;
                        state.panY = 0;
                        updateMermaidViewport(diagram);
                    }

                    function serializedMermaidSVG(diagram) {
                        var svg = diagram.querySelector('.aropyt-mermaid-render-target svg');
                        if (!svg) return '';
                        var clone = svg.cloneNode(true);
                        var state = diagram._aropytMermaidState;
                        if (state && state.baseViewBox) {
                            clone.setAttribute('viewBox', mermaidViewBoxString(state.baseViewBox));
                        }
                        clone.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
                        clone.setAttribute('xmlns:xlink', 'http://www.w3.org/1999/xlink');
                        return '<?xml version="1.0" encoding="UTF-8"?>\\n'
                            + new XMLSerializer().serializeToString(clone);
                    }

                    function exportMermaidSVG(diagram) {
                        var svg = serializedMermaidSVG(diagram);
                        if (!svg) return;
                        var diagrams = Array.prototype.slice.call(
                            document.querySelectorAll('.aropyt-mermaid')
                        );
                        var index = Math.max(0, diagrams.indexOf(diagram)) + 1;
                        if (window.webkit && window.webkit.messageHandlers
                            && window.webkit.messageHandlers.exportMermaid) {
                            window.webkit.messageHandlers.exportMermaid.postMessage({
                                svg: svg,
                                suggestedName: 'mermaid-diagram-' + index + '.svg'
                            });
                        }
                    }

                    function mermaidButton(action, text, label) {
                        var button = document.createElement('button');
                        button.type = 'button';
                        button.setAttribute('data-mermaid-action', action);
                        button.setAttribute('aria-label', label);
                        button.title = label;
                        button.textContent = text;
                        return button;
                    }

                    function installMermaidInteraction(diagram) {
                        var toolbar = document.createElement('div');
                        toolbar.className = 'aropyt-mermaid-toolbar';
                        toolbar.setAttribute('role', 'toolbar');

                        var zoomOut = mermaidButton('zoom-out', '−', mermaidZoomOutText);
                        var zoomValue = document.createElement('output');
                        zoomValue.className = 'aropyt-mermaid-zoom-value';
                        zoomValue.setAttribute('aria-live', 'polite');
                        var zoomIn = mermaidButton('zoom-in', '+', mermaidZoomInText);
                        var reset = mermaidButton('reset', '↺', mermaidResetText);
                        var exportButton = mermaidButton('export-svg', 'SVG', mermaidExportText);
                        exportButton.disabled = true;
                        toolbar.append(zoomOut, zoomValue, zoomIn, reset, exportButton);

                        var viewport = document.createElement('div');
                        viewport.className = 'aropyt-mermaid-viewport';
                        viewport.setAttribute('tabindex', '0');
                        viewport.setAttribute('aria-label', mermaidPanText);
                        viewport.title = mermaidPanText;
                        var canvas = document.createElement('div');
                        canvas.className = 'aropyt-mermaid-canvas';
                        var renderTarget = document.createElement('div');
                        renderTarget.className = 'mermaid aropyt-mermaid-render-target';
                        renderTarget.textContent = diagram.getAttribute('data-mermaid-source') || '';
                        canvas.appendChild(renderTarget);
                        viewport.appendChild(canvas);
                        diagram.append(toolbar, viewport);

                        var state = {
                            zoom: 1,
                            panX: 0,
                            panY: 0,
                            panning: false,
                            pointerX: 0,
                            pointerY: 0,
                            canvas: canvas,
                            viewport: viewport,
                            renderTarget: renderTarget,
                            zoomOut: zoomOut,
                            zoomValue: zoomValue,
                            zoomIn: zoomIn,
                            exportButton: exportButton
                        };
                        diagram._aropytMermaidState = state;
                        updateMermaidViewport(diagram);

                        zoomOut.addEventListener('click', function() {
                            setMermaidZoom(diagram, state.zoom - mermaidZoomStep);
                        });
                        zoomIn.addEventListener('click', function() {
                            setMermaidZoom(diagram, state.zoom + mermaidZoomStep);
                        });
                        reset.addEventListener('click', function() {
                            resetMermaidView(diagram);
                        });
                        exportButton.addEventListener('click', function() {
                            exportMermaidSVG(diagram);
                        });

                        viewport.addEventListener('pointerdown', function(event) {
                            if (event.button !== 0) return;
                            state.panning = true;
                            state.pointerX = event.clientX;
                            state.pointerY = event.clientY;
                            viewport.classList.add('aropyt-is-panning');
                            try { viewport.setPointerCapture(event.pointerId); } catch (_) {}
                        });
                        viewport.addEventListener('pointermove', function(event) {
                            if (!state.panning) return;
                            state.panX += event.clientX - state.pointerX;
                            state.panY += event.clientY - state.pointerY;
                            state.pointerX = event.clientX;
                            state.pointerY = event.clientY;
                            updateMermaidViewport(diagram);
                            event.preventDefault();
                        });
                        function finishPan() {
                            state.panning = false;
                            viewport.classList.remove('aropyt-is-panning');
                        }
                        viewport.addEventListener('pointerup', finishPan);
                        viewport.addEventListener('pointercancel', finishPan);
                        viewport.addEventListener('lostpointercapture', finishPan);
                        viewport.addEventListener('wheel', function(event) {
                            if (!(event.ctrlKey || event.metaKey)) return;
                            setMermaidZoom(
                                diagram,
                                state.zoom + (event.deltaY < 0 ? mermaidZoomStep : -mermaidZoomStep)
                            );
                            event.preventDefault();
                        }, { passive: false });
                        viewport.addEventListener('keydown', function(event) {
                            var handled = true;
                            if (event.key === 'ArrowLeft') state.panX -= 24;
                            else if (event.key === 'ArrowRight') state.panX += 24;
                            else if (event.key === 'ArrowUp') state.panY -= 24;
                            else if (event.key === 'ArrowDown') state.panY += 24;
                            else if (event.key === '+' || event.key === '=') {
                                setMermaidZoom(diagram, state.zoom + mermaidZoomStep);
                            } else if (event.key === '-') {
                                setMermaidZoom(diagram, state.zoom - mermaidZoomStep);
                            } else if (event.key === '0') {
                                resetMermaidView(diagram);
                            } else {
                                handled = false;
                            }
                            if (handled) {
                                updateMermaidViewport(diagram);
                                event.preventDefault();
                            }
                        });
                    }

                    function finishMermaidRendering(diagrams) {
                        diagrams.forEach(function(diagram) {
                            var state = diagram._aropytMermaidState;
                            if (!state) return;
                            var svg = state.renderTarget.querySelector('svg');
                            if (!svg) return;
                            var viewBox = svg.viewBox && svg.viewBox.baseVal;
                            if (viewBox && viewBox.width > 0 && viewBox.height > 0) {
                                state.svg = svg;
                                state.baseViewBox = {
                                    x: viewBox.x,
                                    y: viewBox.y,
                                    width: viewBox.width,
                                    height: viewBox.height
                                };
                            }
                            var availableWidth = Math.max(1, state.viewport.clientWidth - 24);
                            var fittedHeight = svg.getBoundingClientRect().height;
                            if (viewBox && viewBox.width > 0 && viewBox.height > 0) {
                                fittedHeight = viewBox.height * Math.min(1, availableWidth / viewBox.width);
                            }
                            state.viewport.style.height = Math.max(
                                180,
                                Math.min(640, Math.ceil(fittedHeight + 24))
                            ) + 'px';
                            state.exportButton.disabled = false;
                            updateMermaidViewport(diagram);
                        });
                    }

                    function renderMermaid(diagrams) {
                        if (!isCurrentRender() || diagrams.length === 0 || !window.mermaid) return;

                        try {
                            var isDark = window.matchMedia
                                && window.matchMedia('(prefers-color-scheme: dark)').matches;
                            mermaid.initialize({
                                startOnLoad: false,
                                securityLevel: 'strict',
                                theme: isDark ? 'dark' : 'default'
                            });
                            var result = mermaid.run({
                                nodes: diagrams.map(function(diagram) {
                                    return diagram._aropytMermaidState.renderTarget;
                                }),
                                suppressErrors: true
                            });
                            if (result && typeof result.then === 'function') {
                                result.then(function() {
                                    finishMermaidRendering(diagrams);
                                }).catch(function(error) {
                                    console.error('mermaid render failed:', error);
                                });
                            } else {
                                finishMermaidRendering(diagrams);
                            }
                        } catch (e) {
                            console.error('mermaid render failed:', e);
                        }
                    }

                    function ensureMermaidLoaded() {
                        if (window.mermaid) return Promise.resolve();
                        if (mermaidLoadPromise) return mermaidLoadPromise;
                        mermaidLoadPromise = new Promise(function(resolve, reject) {
                            var script = document.createElement('script');
                            script.src = 'mermaid.min.js';
                            script.async = true;
                            script.onload = resolve;
                            script.onerror = function() {
                                reject(new Error('mermaid failed to load'));
                            };
                            document.head.appendChild(script);
                        });
                        return mermaidLoadPromise;
                    }

                    function renderVisibleMermaid(diagrams) {
                        if (!isCurrentRender() || diagrams.length === 0) return;
                        if (isExporting) {
                            // Export every diagram, including those outside the viewport.
                            // Serialize batches because Mermaid shares renderer state.
                            var previous = exportMermaidJobs[exportMermaidJobs.length - 1] || Promise.resolve();
                            var job = previous.then(ensureMermaidLoaded).then(function() {
                                mermaid.initialize({startOnLoad: false, securityLevel: 'strict', theme: 'default'});
                                return mermaid.run({nodes: diagrams.map(function(diagram) {
                                    return diagram._aropytMermaidState.renderTarget;
                                })});
                            });
                            job.catch(function() {}); // Report failures through the export command.
                            exportMermaidJobs.push(job);
                            return;
                        }
                        ensureMermaidLoaded().then(function() {
                            if (isCurrentRender()) renderMermaid(diagrams);
                        }).catch(function(error) {
                            console.error(error);
                        });
                    }

                    window.aropytPrepareExport = async function() {
                        if (!renderComplete) throw new Error('Document is still rendering');
                        await Promise.all(exportMermaidJobs);
                        content.querySelectorAll('.aropyt-mermaid').forEach(function(diagram) {
                            var svg = diagram.querySelector('svg');
                            if (!svg) throw new Error('Diagram did not finish rendering');
                            diagram.replaceChildren(svg);
                        });
                        await document.fonts.ready;
                        return true;
                    };

                    if (!isExporting && 'IntersectionObserver' in window) {
                        mermaidObserver = new IntersectionObserver(function(entries) {
                            var visible = [];
                            entries.forEach(function(entry) {
                                if (!entry.isIntersecting) return;
                                mermaidObserver.unobserve(entry.target);
                                visible.push(entry.target);
                            });
                            renderVisibleMermaid(visible);
                        }, { root: null, rootMargin: '480px 0px', threshold: 0.01 });
                    }

                    function prepareMermaidDiagrams(root) {
                        var diagrams = [];
                        root.querySelectorAll('pre code.language-mermaid').forEach(function(code) {
                            var pre = code.parentElement;
                            if (!pre) return;

                            var source = code.textContent || '';
                            if (source.endsWith('\\n')) source = source.slice(0, -1);

                            var diagram = document.createElement('div');
                            diagram.className = 'aropyt-mermaid';
                            diagram.setAttribute('contenteditable', 'false');
                            diagram.setAttribute('data-mermaid-source', source);
                            ['data-aropyt-source-start', 'data-aropyt-source-end'].forEach(function(name) {
                                var value = pre.getAttribute(name);
                                if (value !== null) diagram.setAttribute(name, value);
                            });
                            installMermaidInteraction(diagram);
                            pre.replaceWith(diagram);
                            diagrams.push(diagram);
                            if (mermaidObserver) {
                                mermaidObserver.observe(diagram);
                            }
                        });
                        if (!mermaidObserver) renderVisibleMermaid(diagrams);
                        return diagrams;
                    }

                    // ---------- marked: markdown -> HTML ----------
                    var allTokens = [];
                    var nextTokenIndex = 0;
                    var textEncoder = window.TextEncoder ? new TextEncoder() : null;

                    function tokenByteLength(token) {
                        var tokenRaw = token && token.raw ? token.raw : '';
                        return textEncoder ? textEncoder.encode(tokenRaw).length : tokenRaw.length;
                    }

                    function assignTokenSourceRanges(tokens) {
                        var protectedOffset = 0;
                        tokens.forEach(function(token) {
                            var tokenRaw = token && token.raw ? token.raw : '';
                            token._aropytSourceStart = originalOffsetForProtectedOffset(protectedOffset);
                            protectedOffset += tokenRaw.length;
                            token._aropytSourceEnd = originalOffsetForProtectedOffset(protectedOffset);
                        });
                    }

                    function annotateRenderedBlocks(root, tokens) {
                        var blockTokens = tokens.filter(function(token) {
                            return token && token.type !== 'space' && token.type !== 'def';
                        });
                        var elements = Array.prototype.slice.call(root.children || []);
                        if (blockTokens.length === 0 || elements.length === 0) return;

                        elements.forEach(function(element, index) {
                            var firstTokenIndex = Math.floor(index * blockTokens.length / elements.length);
                            var lastTokenIndex = Math.max(
                                firstTokenIndex,
                                Math.ceil((index + 1) * blockTokens.length / elements.length) - 1
                            );
                            var firstToken = blockTokens[Math.min(firstTokenIndex, blockTokens.length - 1)];
                            var lastToken = blockTokens[Math.min(lastTokenIndex, blockTokens.length - 1)];
                            element.setAttribute(
                                'data-aropyt-source-start',
                                String(firstToken._aropytSourceStart || 0)
                            );
                            element.setAttribute(
                                'data-aropyt-source-end',
                                String(lastToken._aropytSourceEnd || firstToken._aropytSourceStart || 0)
                            );
                        });
                    }

                    function processRenderedRoot(root) {
                        resolveLocalImageSources(root);
                        prepareMathCodeBlocks(root);
                        renderMath(root);
                        prepareMermaidDiagrams(root);
                        if (window.hljs) {
                            root.querySelectorAll('pre code').forEach(function(el) {
                                try { hljs.highlightElement(el); } catch (e) {}
                            });
                        }
                        applyCodeBlockPreferences(root);
                    }

                    function resolveLocalImageSources(root) {
                        if (!imageBaseURL) return;
                        root.querySelectorAll('img[src]').forEach(function(image) {
                            var source = image.getAttribute('src') || '';
                            if (!source || source.charAt(0) === '#') return;
                            if (/^[a-z][a-z0-9+\\-.]*:/i.test(source)) return;
                            if (source.indexOf('//') === 0) return;
                            try {
                                image.setAttribute('data-aropyt-image-source', source);
                                var resolvedSource = new URL(source, imageBaseURL);
                                resolvedSource.searchParams.set(
                                    '_aropyt_preview_revision',
                                    String(renderGeneration)
                                );
                                image.setAttribute('src', resolvedSource.href);
                            } catch (error) {}
                        });
                    }

                    function appendTokenBatch(tokens) {
                        if (!isCurrentRender() || tokens.length === 0) return;
                        if (allTokens.links) tokens.links = allTokens.links;
                        var wrapper = document.createElement('div');
                        wrapper.className = 'aropyt-render-batch';
                        wrapper.innerHTML = restoreMathSegments(marked.parser(tokens));
                        annotateRenderedBlocks(wrapper, tokens);
                        content.appendChild(wrapper);
                        processRenderedRoot(wrapper);
                    }

                    function takeTokenBatch(maxTokens, maxBytes) {
                        var batch = [];
                        var byteCount = 0;
                        while (nextTokenIndex < allTokens.length && batch.length < maxTokens) {
                            var token = allTokens[nextTokenIndex];
                            var bytes = tokenByteLength(token);
                            if (batch.length > 0 && byteCount + bytes > maxBytes) break;
                            batch.push(token);
                            byteCount += bytes;
                            nextTokenIndex += 1;
                        }
                        return batch;
                    }

                    function postPreviewState(phase, completed, total) {
                        if (!(window.webkit && window.webkit.messageHandlers
                            && window.webkit.messageHandlers.previewState)) return;
                        window.webkit.messageHandlers.previewState.postMessage({
                            phase: phase,
                            completed: completed,
                            total: total,
                            generation: renderGeneration
                        });
                    }

                    function notifyPreviewReady() {
                        if (window.webkit && window.webkit.messageHandlers
                            && window.webkit.messageHandlers.previewReady) {
                            window.webkit.messageHandlers.previewReady.postMessage({
                                generation: renderGeneration
                            });
                        }
                    }

                    function unwrapRenderBatches() {
                        content.querySelectorAll('.aropyt-render-batch').forEach(function(wrapper) {
                            while (wrapper.firstChild) {
                                wrapper.parentNode.insertBefore(wrapper.firstChild, wrapper);
                            }
                            wrapper.remove();
                        });
                    }

                    function finishRendering() {
                        if (!isCurrentRender()) return;
                        unwrapRenderBatches();
                        renderComplete = true;
                        content.setAttribute('contenteditable', 'true');
                        if (isLongDocument) {
                            setProgress(completeText);
                            postPreviewState('complete', allTokens.length, allTokens.length);
                            setTimeout(function() {
                                if (isCurrentRender()) setProgress('');
                            }, 1200);
                        }
                        notifyPreviewReady();
                    }

                    function viewportAnchorElements() {
                        return Array.prototype.filter.call(content.children, function(element) {
                            return element.hasAttribute('data-aropyt-source-start');
                        });
                    }

                    function sourceRangeForElement(element) {
                        return {
                            start: Number(element.getAttribute('data-aropyt-source-start')) || 0,
                            end: Number(element.getAttribute('data-aropyt-source-end')) || 0
                        };
                    }

                    function viewportReferenceY() {
                        return 24;
                    }

                    window.aropytViewportSourceOffset = function() {
                        var anchors = viewportAnchorElements();
                        if (anchors.length === 0) return 0;
                        var referenceY = viewportReferenceY();
                        var candidate = anchors[0];

                        for (var i = 0; i < anchors.length; i++) {
                            var rect = anchors[i].getBoundingClientRect();
                            if (rect.top <= referenceY) candidate = anchors[i];
                            if (rect.bottom > referenceY) {
                                if (rect.top <= referenceY) candidate = anchors[i];
                                break;
                            }
                        }

                        var candidateRect = candidate.getBoundingClientRect();
                        var range = sourceRangeForElement(candidate);
                        if (candidateRect.height <= 0 || range.end <= range.start) return range.start;
                        var fraction = Math.max(
                            0,
                            Math.min(1, (referenceY - candidateRect.top) / candidateRect.height)
                        );
                        return Math.round(range.start + (range.end - range.start) * fraction);
                    };

                    var pendingScrollToken = 0;

                    window.aropytScrollToSourceOffset = function(requestedOffset) {
                        var anchors = viewportAnchorElements();
                        if (anchors.length === 0) return false;
                        var offset = Math.max(0, Math.min(raw.length, Number(requestedOffset) || 0));
                        var token = ++pendingScrollToken;

                        function applyScroll() {
                            if (token !== pendingScrollToken) return false;
                            var currentAnchors = viewportAnchorElements();
                            if (currentAnchors.length === 0) return false;
                            var candidate = currentAnchors[0];
                            var range = sourceRangeForElement(candidate);

                            for (var i = 0; i < currentAnchors.length; i++) {
                                var nextRange = sourceRangeForElement(currentAnchors[i]);
                                candidate = currentAnchors[i];
                                range = nextRange;
                                if (offset <= nextRange.end) break;
                            }

                            var rect = candidate.getBoundingClientRect();
                            var fraction = range.end > range.start
                                ? Math.max(0, Math.min(1, (offset - range.start) / (range.end - range.start)))
                                : 0;
                            var documentY = window.scrollY + rect.top + rect.height * fraction;
                            var maximumY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
                            var targetY = Math.max(0, Math.min(maximumY, documentY - viewportReferenceY()));
                            window.scrollTo(0, targetY);
                            return true;
                        }

                        applyScroll();
                        if (offset > 0) {
                            setTimeout(function() {
                                if (token === pendingScrollToken && window.scrollY === 0) {
                                    applyScroll();
                                }
                            }, 30);
                        }
                        return true;
                    };

                    // Used by integration verification for documents without
                    // post-processing mutations. It does not participate in the
                    // render path and therefore cannot delay first paint.
                    window.aropytMatchesWholeRender = function() {
                        if (!renderComplete || !window.marked) return false;
                        var savedSegments = protectedMathSegments;
                        var expected = restoreMathSegments(marked.parse(protectMathSegments(raw)));
                        protectedMathSegments = savedSegments;
                        var clone = content.cloneNode(true);
                        clone.querySelectorAll('[data-aropyt-source-start]').forEach(function(element) {
                            element.removeAttribute('data-aropyt-source-start');
                            element.removeAttribute('data-aropyt-source-end');
                        });
                        return clone.innerHTML === expected;
                    };

                    function scheduleIdle(callback) {
                        if (window.requestIdleCallback) {
                            requestIdleCallback(callback, { timeout: 50 });
                        } else {
                            setTimeout(function() {
                                callback({ timeRemaining: function() { return 12; } });
                            }, 0);
                        }
                    }

                    function renderMoreTokens() {
                        if (!isCurrentRender()) return;
                        var started = performance.now();
                        do {
                            appendTokenBatch(takeTokenBatch(64, 64 * 1024));
                        } while (nextTokenIndex < allTokens.length && performance.now() - started < 12);

                        setProgress(formatProgress(nextTokenIndex, allTokens.length));
                        postPreviewState('rendering', nextTokenIndex, allTokens.length);
                        if (nextTokenIndex >= allTokens.length) {
                            finishRendering();
                        } else {
                            scheduleIdle(renderMoreTokens);
                        }
                    }

                    function startRendering() {
                        if (!window.marked) {
                            content.textContent = raw;
                            finishRendering();
                            return;
                        }

                        marked.setOptions({
                            gfm: true,
                            breaks: false,
                            headerIds: true,
                            mangle: false
                        });
                        var protectedMarkdown = protectMathSegments(raw);
                        allTokens = marked.lexer(protectedMarkdown);
                        assignTokenSourceRanges(allTokens);
                        if (!isLongDocument) {
                            content.innerHTML = restoreMathSegments(marked.parser(allTokens));
                            annotateRenderedBlocks(content, allTokens);
                            processRenderedRoot(content);
                            finishRendering();
                            return;
                        }

                        nextTokenIndex = 0;
                        setProgress(formatProgress(0, allTokens.length));
                        postPreviewState('rendering', 0, allTokens.length);
                        appendTokenBatch(takeTokenBatch(80, 64 * 1024));
                        setProgress(formatProgress(nextTokenIndex, allTokens.length));
                        postPreviewState('rendering', nextTokenIndex, allTokens.length);
                        if (nextTokenIndex >= allTokens.length) {
                            finishRendering();
                        } else {
                            scheduleIdle(renderMoreTokens);
                        }
                    }

                    // ---------- turndown: HTML -> markdown ----------
                    var turndownService = null;
                    if (window.TurndownService) {
                        turndownService = new TurndownService({
                            headingStyle: 'atx',
                            codeBlockStyle: 'fenced',
                            bulletListMarker: '-',
                            emDelimiter: '*',
                            strongDelimiter: '**'
                        });
                        if (window.turndownPluginGfm) {
                            turndownService.use(window.turndownPluginGfm.gfm);
                        }
                        turndownService.addRule('aropytTableBreak', {
                            filter: function(node) { return node.nodeName === 'BR' && !!node.closest('td,th'); },
                            replacement: function() { return '<br>'; }
                        });
                        turndownService.addRule('aropytTableCell', {
                            filter: ['th', 'td'],
                            replacement: function(text, node) {
                                text = text.trim().replace(/\\n+/g, '<br>').replace(/\\\\?\\|/g, '\\\\|');
                                return (node.cellIndex === 0 ? '| ' : ' ') + text + ' |';
                            }
                        });
                        turndownService.addRule('aropytLocalImage', {
                            filter: function(node) {
                                return node.nodeName === 'IMG';
                            },
                            replacement: function(_, node) {
                                function clean(attribute) {
                                    return attribute ? attribute.replace(/(\\n+\\s*)+/g, '\\n') : '';
                                }
                                var alt = clean(node.getAttribute('alt'));
                                var source = node.getAttribute('data-aropyt-image-source') || node.getAttribute('src') || '';
                                var title = clean(node.getAttribute('title'));
                                if (node.hasAttribute('width') || node.hasAttribute('height')) {
                                    var sized = document.createElement('img');
                                    sized.setAttribute('src', source); sized.setAttribute('alt', alt);
                                    if (title) sized.setAttribute('title', title);
                                    ['width', 'height'].forEach(function(name) {
                                        if (node.hasAttribute(name)) sized.setAttribute(name, node.getAttribute(name));
                                    });
                                    return sized.outerHTML;
                                }
                                alt = alt.replace(/\\\\/g, '\\\\\\\\').replace(/([\\[\\]])/g, '\\\\$1');
                                var destination = /[\\s()]/.test(source) ? '<' + source.replace(/>/g, '%3E') + '>' : source;
                                var titlePart = title ? ' "' + title.replace(/"/g, '\\\\"') + '"' : '';
                                return source ? '![' + alt + '](' + destination + titlePart + ')' : '';
                            }
                        });
                        function texFromKatexNode(node) {
                            var annotation = node.querySelector
                                ? node.querySelector('annotation[encoding="application/x-tex"]')
                                : null;
                            return annotation ? (annotation.textContent || '') : '';
                        }
                        turndownService.addRule('katexDisplayMath', {
                            filter: function(node) {
                                return node.nodeType === 1
                                    && node.classList
                                    && node.classList.contains('katex-display');
                            },
                            replacement: function(_, node) {
                                var tex = texFromKatexNode(node);
                                return tex ? '\\n\\n$$\\n' + tex + '\\n$$\\n\\n' : '';
                            }
                        });
                        turndownService.addRule('katexInlineMath', {
                            filter: function(node) {
                                return node.nodeType === 1
                                    && node.classList
                                    && node.classList.contains('katex')
                                    && !(node.parentElement
                                        && node.parentElement.classList
                                        && node.parentElement.classList.contains('katex-display'));
                            },
                            replacement: function(_, node) {
                                var tex = texFromKatexNode(node);
                                return tex ? '$' + tex + '$' : '';
                            }
                        });
                        turndownService.addRule('aropytMathSegment', {
                            filter: function(node) {
                                return node.nodeType === 1
                                    && node.classList
                                    && node.classList.contains('aropyt-math-segment')
                                    && node.hasAttribute('data-aropyt-math-source');
                            },
                            replacement: function(_, node) {
                                var encoded = node.getAttribute('data-aropyt-math-source') || '';
                                var source;
                                try {
                                    source = decodeURIComponent(encoded);
                                } catch (_) {
                                    source = '';
                                }
                                if (!source) return '';
                                return node.getAttribute('data-aropyt-math-display') === 'true'
                                    ? '\\n\\n' + source + '\\n\\n'
                                    : source;
                            }
                        });
                        turndownService.addRule('mermaidDiagram', {
                            filter: function(node) {
                                return node.nodeType === 1
                                    && node.classList
                                    && node.classList.contains('aropyt-mermaid');
                            },
                            replacement: function(_, node) {
                                var source = node.getAttribute('data-mermaid-source') || '';
                                return '\\n\\n```mermaid\\n' + source + '\\n```\\n\\n';
                            }
                        });
                        // 让 highlight.js 的 <span class="hljs-..."> 不污染输出
                        function directCodeChild(node) {
                            return Array.prototype.find.call(node.children || [], function(child) {
                                return child.nodeName === 'CODE';
                            }) || null;
                        }
                        turndownService.addRule('hljsCode', {
                            filter: function(node) {
                                return node.nodeName === 'PRE' && directCodeChild(node) !== null;
                            },
                            replacement: function(_, node) {
                                var code = directCodeChild(node);
                                if (!code) return '';
                                var lang = '';
                                var cls = code.getAttribute('class') || '';
                                var m = cls.match(/language-(\\S+)/);
                                if (m) lang = m[1];
                                var text = code.innerText || code.textContent || '';
                                if (text.endsWith('\\n')) text = text.slice(0, -1);
                                return '\\n\\n```' + lang + '\\n' + text + '\\n```\\n\\n';
                            }
                        });
                    }

                    // ---------- 通知 Swift 端 markdown 变化 ----------
                    var inputDebounceId = null;
                    var previewDirty = false;

                    function postDirtyState() {
                        if (window.webkit && window.webkit.messageHandlers
                            && window.webkit.messageHandlers.previewDirty) {
                            window.webkit.messageHandlers.previewDirty.postMessage(previewDirty);
                        }
                    }

                    function markPreviewDirty() {
                        if (previewDirty) return;
                        previewDirty = true;
                        postDirtyState();
                    }

                    function markdownFromContent() {
                        if (!turndownService) throw new Error('Turndown is unavailable');
                        return turndownService.turndown(content.innerHTML);
                    }

                    function postMarkdown() {
                        if (!turndownService || !previewDirty) return;
                        try {
                            var md = markdownFromContent();
                            previewDirty = false;
                            if (window.webkit && window.webkit.messageHandlers
                                && window.webkit.messageHandlers.markdownChanged) {
                                window.webkit.messageHandlers.markdownChanged.postMessage(md);
                            }
                            postDirtyState();
                        } catch (e) {
                            console.error('turndown failed:', e);
                        }
                    }
                    content.addEventListener('input', function() {
                        markPreviewDirty();
                        if (isLongDocument) return;
                        if (inputDebounceId) clearTimeout(inputDebounceId);
                        inputDebounceId = setTimeout(postMarkdown, 150);
                    });
                    content.addEventListener('paste', function(event) {
                        var items = event.clipboardData && event.clipboardData.items
                            ? Array.prototype.slice.call(event.clipboardData.items)
                            : [];
                        var containsImage = items.some(function(item) {
                            return item && item.type && item.type.indexOf('image/') === 0;
                        });
                        if (!containsImage) return;
                        event.preventDefault();
                        if (window.webkit && window.webkit.messageHandlers
                            && window.webkit.messageHandlers.pasteImage) {
                            window.webkit.messageHandlers.pasteImage.postMessage(true);
                        }
                    }, true);

                    function postFlushResult(requestID, succeeded, markdown, error) {
                        if (!(window.webkit && window.webkit.messageHandlers
                            && window.webkit.messageHandlers.previewFlushResult)) return;
                        window.webkit.messageHandlers.previewFlushResult.postMessage({
                            requestID: requestID,
                            success: succeeded,
                            markdown: markdown === null ? null : markdown,
                            error: error || ''
                        });
                    }

                    window.aropytFlushPreviewEdits = function(requestID) {
                        if (inputDebounceId) {
                            clearTimeout(inputDebounceId);
                            inputDebounceId = null;
                        }
                        if (!previewDirty) {
                            postFlushResult(requestID, true, null, '');
                            return;
                        }

                        content.setAttribute('contenteditable', 'false');
                        setError('');
                        setProgress(convertingText);
                        setTimeout(function() {
                            try {
                                var markdown = markdownFromContent();
                                previewDirty = false;
                                postDirtyState();
                                if (renderComplete) content.setAttribute('contenteditable', 'true');
                                setProgress('');
                                postFlushResult(requestID, true, markdown, '');
                            } catch (error) {
                                previewDirty = true;
                                if (renderComplete) content.setAttribute('contenteditable', 'true');
                                setProgress('');
                                setError(String(error && error.message ? error.message : error));
                                postFlushResult(
                                    requestID,
                                    false,
                                    null,
                                    String(error && error.message ? error.message : error)
                                );
                            }
                        }, 0);
                    };

                    // ---------- Cmd+Click 链接 ----------
                    // 注意：用捕获阶段（第三参数 true），抢在 contenteditable 默认行为之前处理。
                    // 同时挂 mousedown 和 click 双保险。
                    function findLinkFrom(target) {
                        if (!target) return null;
                        if (target.closest) return target.closest('a');
                        var n = target;
                        while (n && n.nodeName !== 'A') n = n.parentNode;
                        return (n && n.nodeName === 'A') ? n : null;
                    }
                    // 把可能没有 scheme 的 href 规范化为可打开的 URL。
                    // markdown 里常写 `[x](www.foo.com)` —— 没 scheme 时直接 new URL
                    // 会被当成相对路径拼到 baseURI（file://...bundle/）上，无法打开。
                    function normalizeHref(href) {
                        if (!href) return null;
                        // 已有 scheme（http: / https: / mailto: / tel: / file: 等）
                        if (/^[a-z][a-z0-9+\\-.]*:/i.test(href)) return href;
                        // 页内锚点
                        if (href.charAt(0) === '#') return null;
                        // 看起来像域名 / 协议相对，统一补 https://
                        if (href.indexOf('//') === 0) return 'https:' + href;
                        return 'https://' + href;
                    }
                    function handleLinkEvent(e) {
                        var a = findLinkFrom(e.target);
                        if (!a) return;
                        if (e.metaKey) {
                            e.preventDefault();
                            e.stopPropagation();
                            var abs = normalizeHref(a.getAttribute('href'));
                            if (!abs) return;
                            if (window.webkit && window.webkit.messageHandlers
                                && window.webkit.messageHandlers.openLink) {
                                window.webkit.messageHandlers.openLink.postMessage(abs);
                            }
                        } else if (e.type === 'click') {
                            // contenteditable 下普通点击挡住默认跳转
                            e.preventDefault();
                        }
                    }
                    // 同时挂在 document 和 content 上，capture 阶段抢在 WebKit 内部之前
                    document.addEventListener('mousedown', handleLinkEvent, true);
                    document.addEventListener('click', handleLinkEvent, true);
                    content.addEventListener('mousedown', handleLinkEvent, true);
                    content.addEventListener('click', handleLinkEvent, true);
                    content.addEventListener('auxclick', handleLinkEvent, true);

                    // ---------- 暴露给 Swift 调用的格式化命令 ----------
                    // Swift 通过 evaluateJavaScript("window.aropytApplyFormat('bold')") 调用
                    function selectedNode() {
                        var sel = window.getSelection();
                        if (!sel || sel.rangeCount === 0) return null;
                        return sel.focusNode || sel.anchorNode;
                    }
                    function asElement(node) {
                        if (!node) return null;
                        return node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
                    }
                    function closestTagFromSelection(tagName) {
                        var el = asElement(selectedNode());
                        if (!el) return null;
                        tagName = tagName.toUpperCase();
                        while (el && el !== content) {
                            if (el.tagName === tagName) return el;
                            el = el.parentElement;
                        }
                        return null;
                    }
                    function currentBlockTag() {
                        var value = '';
                        try {
                            value = document.queryCommandValue('formatBlock') || '';
                        } catch (e) {}
                        value = String(value).replace(/[<>]/g, '').toLowerCase();
                        if (value) return value;

                        var el = asElement(selectedNode());
                        while (el && el !== content) {
                            var tag = el.tagName ? el.tagName.toLowerCase() : '';
                            if (['h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'p', 'pre', 'blockquote', 'li', 'div'].indexOf(tag) !== -1) {
                                return tag;
                            }
                            el = el.parentElement;
                        }
                        return '';
                    }
                    function setBlock(tagName) {
                        document.execCommand('formatBlock', false, tagName.toUpperCase());
                    }
                    function toggleBlock(tagName) {
                        var normalized = tagName.toLowerCase();
                        setBlock(currentBlockTag() === normalized ? 'P' : tagName);
                    }
                    function toggleCodeBlock() {
                        if (currentBlockTag() === 'pre' || closestTagFromSelection('pre')) {
                            setBlock('P');
                        } else {
                            setBlock('PRE');
                        }
                    }
                    window.aropytApplyFormat = function(cmd, arg) {
                        content.focus();
                        switch (cmd) {
                            case 'bold':
                            case 'italic':
                            case 'strikethrough':
                                document.execCommand(cmd, false, null);
                                break;
                            case 'h1':
                            case 'h2':
                            case 'h3':
                                toggleBlock(cmd);
                                break;
                            case 'paragraph':
                                setBlock('P');
                                break;
                            case 'blockquote':
                                setBlock('BLOCKQUOTE');
                                break;
                            case 'ul':
                                document.execCommand('insertUnorderedList', false, null);
                                break;
                            case 'ol':
                                document.execCommand('insertOrderedList', false, null);
                                break;
                            case 'code':
                                // 行内 code：包一个 <code>
                                wrapSelection('code');
                                break;
                            case 'codeblock':
                                toggleCodeBlock();
                                break;
                            default:
                                break;
                        }
                        // 触发一次 input 让 Swift 收到更新
                        content.dispatchEvent(new Event('input', { bubbles: true }));
                    };

                    window.aropytInsertImage = function(source, resolvedSource) {
                        if (!renderComplete || !source || !resolvedSource) return false;
                        content.focus();
                        var image = document.createElement('img');
                        image.setAttribute('alt', '');
                        image.setAttribute('data-aropyt-image-source', source);
                        image.setAttribute('src', resolvedSource);

                        var selection = window.getSelection();
                        var range = selection && selection.rangeCount > 0
                            ? selection.getRangeAt(0)
                            : null;
                        var container = range ? range.commonAncestorContainer : null;
                        if (container && container.nodeType !== Node.ELEMENT_NODE) {
                            container = container.parentElement;
                        }
                        if (!range || !(container === content || content.contains(container))) {
                            range = document.createRange();
                            range.selectNodeContents(content);
                            range.collapse(false);
                        }
                        range.deleteContents();
                        range.insertNode(image);
                        range.setStartAfter(image);
                        range.collapse(true);
                        if (selection) {
                            selection.removeAllRanges();
                            selection.addRange(range);
                        }
                        content.dispatchEvent(new Event('input', { bubbles: true }));
                        return true;
                    };

                    function wrapSelection(tagName) {
                        var sel = window.getSelection();
                        if (!sel || sel.rangeCount === 0) return;
                        var range = sel.getRangeAt(0);
                        if (range.collapsed) return;
                        var el = document.createElement(tagName);
                        try {
                            range.surroundContents(el);
                        } catch (e) {
                            // 跨节点选择 fallback
                            el.appendChild(range.extractContents());
                            range.insertNode(el);
                        }
                        sel.removeAllRanges();
                        sel.addRange(range);
                    }

                    window.aropytCancelRender = function(nextGeneration) {
                        renderCancelled = true;
                        window.__aropytRenderGeneration = nextGeneration || (renderGeneration + 1);
                        if (mermaidObserver) mermaidObserver.disconnect();
                    };

                    startRendering();
                })();
            </script>
        </body>
        </html>
        """
    }

    /// 把任意字符串安全地序列化为一个 JavaScript 字符串字面量。
    /// 直接拼字符串太脆弱（反斜杠/引号/换行/U+2028 都会出问题），用 JSON 编码最稳。
    private static func jsStringLiteral(_ s: String) -> String {
        // JSONSerialization 不支持顶层字符串（早期版本），所以包成数组再切片。
        let data = (try? JSONSerialization.data(
            withJSONObject: [s],
            options: [.fragmentsAllowed]
        )) ?? Data("[\"\"]".utf8)
        guard let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        // json 形如 ["..."]，去掉两端的方括号即得字符串字面量
        var trimmed = json
        if trimmed.hasPrefix("[") { trimmed.removeFirst() }
        if trimmed.hasSuffix("]") { trimmed.removeLast() }
        // A valid JSON string can still contain `</script>`, which would close
        // this template's inline script in the HTML parser before JavaScript sees
        // it. Escaping HTML-significant scalars keeps the payload in script data.
        return trimmed
            .replacingOccurrences(of: "&", with: "\\u0026")
            .replacingOccurrences(of: "<", with: "\\u003C")
            .replacingOccurrences(of: ">", with: "\\u003E")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
