import AppKit
import Foundation
import Testing
import WebKit
@testable import AropytEditor
@testable import MarkdownCore

@Suite("Preview integration", .serialized)
@MainActor
struct PreviewIntegrationTests {
    private struct Snapshot: Sendable {
        let h1Count: Int
        let h2Count: Int
        let firstHeading: String
        let lastHeading: String
        let editable: String
        let batchWrapperCount: Int
        let matchesWholeRender: Bool
    }

    @Test func rendersTwoMegabyteFiftyThousandLineDocumentProgressively() async throws {
        _ = NSApplication.shared
        let filler = String(repeating: "x", count: 34)
        let markdown = (0..<50_000)
            .map { "## Item \($0) \(filler)" }
            .joined(separator: "\n")
        #expect(LongDocumentPolicy.lineCount(in: markdown) == 50_000)
        #expect(markdown.utf8.count >= 2_000_000)

        let controller = PreviewViewController()
        _ = controller.view
        let started = ContinuousClock.now
        controller.load(markdown: markdown)

        let firstBatchElapsed = try await waitForFirstBatch(controller, started: started)
        #expect(firstBatchElapsed < .seconds(1))
        try await waitUntilReady(controller, timeout: .seconds(30))

        let snapshot = try await snapshot(from: controller.view as! WKWebView)
        #expect(snapshot.h2Count == 50_000)
        #expect(snapshot.firstHeading.hasPrefix("Item 0 "))
        #expect(snapshot.lastHeading.hasPrefix("Item 49999 "))
        #expect(snapshot.editable == "true")
        #expect(snapshot.batchWrapperCount == 0)
        #expect(snapshot.matchesWholeRender)
    }

    @Test func newerRenderGenerationPreventsOldBatchesFromAppending() async throws {
        _ = NSApplication.shared
        let oldMarkdown = (0..<12_000).map { "## Old \($0)" }.joined(separator: "\n")
        let controller = PreviewViewController()
        _ = controller.view

        controller.load(markdown: oldMarkdown)
        controller.load(markdown: "# Replacement")
        try await waitUntilReady(controller, timeout: .seconds(10))

        let snapshot = try await snapshot(from: controller.view as! WKWebView)
        #expect(snapshot.h1Count == 1)
        #expect(snapshot.h2Count == 0)
        #expect(snapshot.firstHeading == "Replacement")
    }

    @Test func longPreviewDefersTurndownUntilExplicitFlush() async throws {
        _ = NSApplication.shared
        let markdown = String(repeating: "long preview text ", count: 35_000)
        #expect(LongDocumentPolicy.isLongDocument(markdown))

        let controller = PreviewViewController()
        var realtimeMarkdown: String?
        controller.onMarkdownEdited = { realtimeMarkdown = $0 }
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(10))

        let webView = controller.view as! WKWebView
        try await runJavaScript(
            "document.getElementById('content').insertAdjacentHTML('beforeend', '<p>edited marker</p>');"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: webView
        )
        try await Task.sleep(for: .milliseconds(250))
        #expect(realtimeMarkdown == nil)
        #expect(controller.isDirty)

        let flushed = try await withCheckedThrowingContinuation { continuation in
            controller.flushPreviewEdits { result in
                continuation.resume(with: result)
            }
        }
        #expect(flushed?.contains("edited marker") == true)
        #expect(!controller.isDirty)
    }

    @Test func ordinaryPreviewKeepsRealtimeTurndownBehavior() async throws {
        _ = NSApplication.shared
        let controller = PreviewViewController()
        var realtimeMarkdown: String?
        controller.onMarkdownEdited = { realtimeMarkdown = $0 }
        _ = controller.view
        controller.load(markdown: "initial")
        try await waitUntilReady(controller, timeout: .seconds(10))

        let dependencies = try await javaScriptString(
            "typeof marked + '|' + typeof TurndownService + '|' + document.baseURI",
            in: controller.view as! WKWebView
        )
        #expect(dependencies.hasPrefix("object|function|"), "\(dependencies)")
        try await runJavaScript(
            "document.getElementById('content').innerHTML = '<p>changed normally</p>';"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: controller.view as! WKWebView
        )
        try await Task.sleep(for: .milliseconds(300))

        #expect(realtimeMarkdown?.contains("changed normally") == true)
        #expect(!controller.isDirty)
    }

    @Test func relativeImageLoadsBesideMarkdownDocument() async throws {
        _ = NSApplication.shared
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let assetsURL = directoryURL.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(
            at: assetsURL,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let imageURL = assetsURL.appendingPathComponent("pixel.png")
        let png = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        try png.write(to: imageURL)
        let documentURL = directoryURL.appendingPathComponent("note.md")

        let controller = PreviewViewController()
        var convertedMarkdown: String?
        controller.onMarkdownEdited = { convertedMarkdown = $0 }
        _ = controller.view
        controller.load(
            markdown: "![](assets/pixel.png)",
            documentURL: documentURL
        )
        try await waitUntilReady(controller, timeout: .seconds(10))
        let source = try await waitForLoadedImage(in: controller.view as! WKWebView)

        #expect(source.hasPrefix("aropyt-document://local/"), "\(source)")
        #expect(source.contains("/assets/pixel.png"), "\(source)")

        try await runJavaScript(
            "document.getElementById('content').append(document.createTextNode(' edited'));"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: controller.view as! WKWebView
        )
        try await waitForCondition(timeout: .seconds(2)) { convertedMarkdown != nil }
        let converted = try #require(convertedMarkdown)
        #expect(converted.contains("![](assets/pixel.png)"), "\(converted)")
        #expect(!converted.contains("aropyt-document://"), "\(converted)")
    }

    @Test func commandReloadRefreshesChangedLocalImageWithSameName() async throws {
        _ = NSApplication.shared
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let imageURL = directoryURL.appendingPathComponent("pixel.png")
        try pngData(width: 1).write(to: imageURL, options: .atomic)
        let documentURL = directoryURL.appendingPathComponent("note.md")
        let markdown = "![](pixel.png)"
        try markdown.write(to: documentURL, atomically: true, encoding: .utf8)

        let document = MarkdownDocument()
        document.fileURL = documentURL
        document.fileType = "net.daringfireball.markdown"
        document.text = markdown
        let main = MainViewController()
        main.document = document
        _ = main.view
        main.reloadFromDocument()
        let preview = try #require(
            main.children.compactMap { $0 as? PreviewViewController }.first
        )
        try await waitUntilReady(preview, timeout: .seconds(10))
        let firstSource = try await waitForLoadedImage(
            in: preview.view as! WKWebView,
            expectedWidth: 1
        )

        try pngData(width: 2).write(to: imageURL, options: .atomic)
        main.reloadDocument(nil)
        try await waitUntilReady(preview, timeout: .seconds(10))
        let reloadedSource = try await waitForLoadedImage(
            in: preview.view as! WKWebView,
            expectedWidth: 2
        )

        #expect(firstSource != reloadedSource)
        #expect(reloadedSource.contains("_aropyt_preview_revision="), "\(reloadedSource)")
        #expect(document.text == markdown)
    }

    @Test func reloadDocumentPreservesMappedPreviewViewport() async throws {
        _ = NSApplication.shared
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aropyt-preview-reload-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let original = (0..<220)
            .map { index in "## Preview Section \(index)\nParagraph text for section \(index).\n\n" }
            .joined()
        try original.write(to: fileURL, atomically: true, encoding: .utf8)

        let document = MarkdownDocument()
        document.fileURL = fileURL
        document.fileType = "net.daringfireball.markdown"
        document.text = original

        let main = MainViewController()
        main.document = document
        _ = main.view
        main.reloadFromDocument()
        let preview = try #require(
            main.children.compactMap { $0 as? PreviewViewController }.first
        )
        try await waitUntilReady(preview, timeout: .seconds(10))

        let originalAnchor = (original as NSString).range(of: "## Preview Section 120").location
        preview.scrollToSourceOffset(originalAnchor)
        try await waitForViewport(preview, near: originalAnchor, tolerance: 180)

        let prepended = "# Added Above\n" + String(repeating: "Prepended paragraph.\n\n", count: 12)
        let updated = prepended + original
        try updated.write(to: fileURL, atomically: true, encoding: .utf8)

        main.reloadDocument(nil)
        try await waitForCondition(timeout: .seconds(10)) { document.text == updated }
        try await waitUntilReady(preview, timeout: .seconds(10))

        let expectedAnchor = (updated as NSString).range(of: "## Preview Section 120").location
        try await waitForViewport(preview, near: expectedAnchor, tolerance: 180)
    }

    @Test func previewRoundTripPreservesDollarMathFromMetadata() async throws {
        _ = NSApplication.shared
        let preferences = SyntaxPreferences.shared
        let oldValue = preferences.supportsBackslashMathDelimiters
        preferences.supportsBackslashMathDelimiters = false
        defer { preferences.supportsBackslashMathDelimiters = oldValue }

        let markdown = #"""
        Before [literal]

        $$
        x^2 + y^2
        $$

        Inline $z + 1$.
        """#
        let controller = PreviewViewController()
        var convertedMarkdown: String?
        controller.onMarkdownEdited = { convertedMarkdown = $0 }
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(10))
        let webView = controller.view as! WKWebView

        let metadata = try await javaScriptString("""
            Array.from(document.querySelectorAll('.aropyt-math-segment')).map(function(node) {
                return [
                    decodeURIComponent(node.getAttribute('data-aropyt-math-source') || ''),
                    node.getAttribute('data-aropyt-math-display'),
                    node.getAttribute('data-aropyt-math-delimiter')
                ].join('|');
            }).join(';;');
            """, in: webView)
        #expect(metadata.contains("$$\nx^2 + y^2\n$$|true|double-dollar"), "\(metadata)")
        #expect(metadata.contains("$z + 1$|false|single-dollar"), "\(metadata)")

        try await runJavaScript(
            "document.querySelector('p').append(document.createTextNode(' edited'));"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: webView
        )
        try await waitForCondition(timeout: .seconds(2)) { convertedMarkdown != nil }

        let converted = try #require(convertedMarkdown)
        #expect(converted.contains("$$\nx^2 + y^2\n$$"), "\(converted)")
        #expect(converted.contains("$z + 1$"), "\(converted)")

        let reloaded = PreviewViewController()
        _ = reloaded.view
        reloaded.load(markdown: converted)
        try await waitUntilReady(reloaded, timeout: .seconds(10))
        let reloadedCounts = try await javaScriptString("""
            [
                document.querySelectorAll('.aropyt-math-segment[data-aropyt-math-display="true"]').length,
                document.querySelectorAll('.aropyt-math-segment[data-aropyt-math-display="false"]').length,
                document.getElementById('content').textContent.includes('[literal]')
            ].join('|');
            """, in: reloaded.view as! WKWebView)
        #expect(reloadedCounts == "1|1|true", "\(reloadedCounts)")
    }

    @Test func backslashMathDelimitersFollowSyntaxPreference() async throws {
        _ = NSApplication.shared
        let preferences = SyntaxPreferences.shared
        let oldValue = preferences.supportsBackslashMathDelimiters
        preferences.supportsBackslashMathDelimiters = false
        defer { preferences.supportsBackslashMathDelimiters = oldValue }

        let markdown = #"Escaped \[plain words\] and \(more words\)."#
        let controller = PreviewViewController()
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(10))
        let webView = controller.view as! WKWebView

        let disabledState = try await javaScriptString("""
            [
                document.querySelectorAll('.katex').length,
                document.getElementById('content').textContent.includes('[plain words]'),
                document.getElementById('content').textContent.includes('(more words)')
            ].join('|');
            """, in: webView)
        #expect(disabledState == "0|true|true", "\(disabledState)")

        preferences.supportsBackslashMathDelimiters = true
        try await waitUntilReady(controller, timeout: .seconds(10))
        let enabledState = try await javaScriptString("""
            [
                document.querySelectorAll('.katex-display').length,
                document.querySelectorAll('.aropyt-math-segment[data-aropyt-math-delimiter="backslash-bracket"]').length,
                document.querySelectorAll('.aropyt-math-segment[data-aropyt-math-delimiter="backslash-parenthesis"]').length
            ].join('|');
            """, in: webView)
        #expect(enabledState == "1|1|1", "\(enabledState)")
    }

    @Test func mathCodeBlocksFollowPreferenceAndRoundTrip() async throws {
        _ = NSApplication.shared
        let preferences = SyntaxPreferences.shared
        let oldMathCodeBlocks = preferences.supportsMathCodeBlocks
        let oldLineNumbers = preferences.showsCodeBlockLineNumbers
        let oldLineWrapping = preferences.wrapsCodeBlockLines
        preferences.supportsMathCodeBlocks = false
        preferences.showsCodeBlockLineNumbers = true
        preferences.wrapsCodeBlockLines = true
        defer {
            preferences.supportsMathCodeBlocks = oldMathCodeBlocks
            preferences.showsCodeBlockLineNumbers = oldLineNumbers
            preferences.wrapsCodeBlockLines = oldLineWrapping
        }

        let markdown = """
        Before

        ```math
        x^2 + y^2
        ```

        After
        """
        let controller = PreviewViewController()
        var convertedMarkdown: String?
        controller.onMarkdownEdited = { convertedMarkdown = $0 }
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(10))
        let webView = controller.view as! WKWebView

        let disabledState = try await javaScriptString("""
            [
                document.querySelectorAll('pre > code.language-math').length,
                document.querySelectorAll('[data-aropyt-math-delimiter="fenced-math"]').length,
                document.querySelectorAll('.aropyt-code-line-numbers').length
            ].join('|');
            """, in: webView)
        #expect(disabledState == "1|0|1", "\(disabledState)")

        preferences.supportsMathCodeBlocks = true
        try await waitUntilReady(controller, timeout: .seconds(10))
        let enabledState = try await javaScriptString("""
            (function() {
                var block = document.querySelector('[data-aropyt-math-delimiter="fenced-math"]');
                return [
                    document.querySelectorAll('pre > code.language-math').length,
                    block ? decodeURIComponent(block.getAttribute('data-aropyt-math-source') || '') : '',
                    block ? block.querySelectorAll('.katex-display').length : 0
                ].join('|');
            })();
            """, in: webView)
        #expect(enabledState.contains("0|```math\nx^2 + y^2\n```|1"), "\(enabledState)")

        try await runJavaScript(
            "document.querySelector('p').append(document.createTextNode(' edited'));"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: webView
        )
        try await waitForCondition(timeout: .seconds(2)) { convertedMarkdown != nil }
        #expect(convertedMarkdown?.contains("```math\nx^2 + y^2\n```") == true)
    }

    @Test func codeBlockLineNumbersAndWrappingFollowPreferences() async throws {
        _ = NSApplication.shared
        let preferences = SyntaxPreferences.shared
        let oldMathCodeBlocks = preferences.supportsMathCodeBlocks
        let oldLineNumbers = preferences.showsCodeBlockLineNumbers
        let oldLineWrapping = preferences.wrapsCodeBlockLines
        preferences.supportsMathCodeBlocks = false
        preferences.showsCodeBlockLineNumbers = true
        preferences.wrapsCodeBlockLines = true
        defer {
            preferences.supportsMathCodeBlocks = oldMathCodeBlocks
            preferences.showsCodeBlockLineNumbers = oldLineNumbers
            preferences.wrapsCodeBlockLines = oldLineWrapping
        }

        let longLine = String(repeating: "abcdefghij", count: 120)
        let markdown = "```swift\nfirst\n\(longLine)\nthird\n```"
        let controller = PreviewViewController()
        var convertedMarkdown: String?
        controller.onMarkdownEdited = { convertedMarkdown = $0 }
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(10))
        let webView = controller.view as! WKWebView
        let gutterReady = try await waitForJavaScriptBoolean(
            "(document.querySelector('.aropyt-code-line-numbers')?.textContent || '').length > 0",
            in: webView,
            timeout: .seconds(2)
        )
        #expect(gutterReady)

        let defaultState = try await javaScriptString("""
            (function() {
                var pre = document.querySelector('pre');
                var code = pre.querySelector('code');
                var gutter = pre.querySelector('.aropyt-code-line-numbers');
                var labels = gutter ? gutter.textContent.split('\\n') : [];
                return [
                    labels.filter(Boolean).join(','),
                    labels.length > 3,
                    pre.classList.contains('aropyt-code-wrap'),
                    getComputedStyle(code).whiteSpace,
                    getComputedStyle(pre).overflowX,
                    pre.scrollWidth <= pre.clientWidth,
                    pre.getAttribute('data-aropyt-line-number-error') || ''
                ].join('|');
            })();
            """, in: webView)
        #expect(defaultState == "1,2,3|true|true|pre-wrap|hidden|true|", "\(defaultState)")

        preferences.showsCodeBlockLineNumbers = false
        preferences.wrapsCodeBlockLines = false
        try await waitUntilReady(controller, timeout: .seconds(10))
        let disabledState = try await javaScriptString("""
            (function() {
                var pre = document.querySelector('pre');
                var code = pre.querySelector('code');
                return [
                    pre.querySelectorAll('.aropyt-code-line-numbers').length,
                    pre.classList.contains('aropyt-code-nowrap'),
                    getComputedStyle(code).whiteSpace,
                    getComputedStyle(pre).overflowX,
                    pre.scrollWidth > pre.clientWidth
                ].join('|');
            })();
            """, in: webView)
        #expect(disabledState == "0|true|pre|auto|true", "\(disabledState)")

        try await runJavaScript(
            "document.getElementById('content').append(document.createTextNode(' edited'));"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: webView
        )
        try await waitForCondition(timeout: .seconds(2)) { convertedMarkdown != nil }
        #expect(convertedMarkdown?.contains("```swift\nfirst\n\(longLine)\nthird\n```") == true)
    }

    @Test func highlightedCodeDoesNotCreatePhantomWrappedLineNumbers() async throws {
        _ = NSApplication.shared
        let preferences = SyntaxPreferences.shared
        let oldLineNumbers = preferences.showsCodeBlockLineNumbers
        let oldLineWrapping = preferences.wrapsCodeBlockLines
        preferences.showsCodeBlockLineNumbers = true
        preferences.wrapsCodeBlockLines = true
        defer {
            preferences.showsCodeBlockLineNumbers = oldLineNumbers
            preferences.wrapsCodeBlockLines = oldLineWrapping
        }

        let markdown = """
        ```shell
        mkfifo s1 s2
        cat $1 |
          tr "[:lower:]" "[:upper:]" |
          sort > s1 &
        cat $1 ||
          tr "[:upper:]" "[:lower:]" |
          sort > s2 &
        diff -B s1 s2
        rm s1 s2
        ```
        """
        let controller = PreviewViewController()
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(10))
        let webView = controller.view as! WKWebView
        let gutterReady = try await waitForJavaScriptBoolean(
            "(document.querySelector('.aropyt-code-line-numbers')?.textContent || '').length > 0",
            in: webView,
            timeout: .seconds(2)
        )
        #expect(gutterReady)

        let labels = try await javaScriptString("""
            document.querySelector('.aropyt-code-line-numbers').textContent
                .split('\\n').join(',');
            """, in: webView)
        #expect(labels == "1,2,3,4,5,6,7,8,9", "\(labels)")
    }

    @Test func searchesRenderedPreviewAndMovesBetweenMatches() async throws {
        _ = NSApplication.shared
        let controller = PreviewViewController()
        _ = controller.view
        controller.load(markdown: "# Alpha heading\n\nBody alpha text")
        try await waitUntilReady(controller, timeout: .seconds(10))

        let first = await withCheckedContinuation { continuation in
            controller.find(query: "alpha", direction: .initial) {
                continuation.resume(returning: $0)
            }
        }
        #expect(first == DocumentFindResult(currentIndex: 0, totalMatches: 2))
        let firstSelection = try await javaScriptString(
            "window.getSelection().toString()",
            in: controller.view as! WKWebView
        )
        #expect(firstSelection.lowercased() == "alpha")

        let second = await withCheckedContinuation { continuation in
            controller.find(query: "alpha", direction: .next) {
                continuation.resume(returning: $0)
            }
        }
        #expect(second == DocumentFindResult(currentIndex: 1, totalMatches: 2))
        let secondSelection = try await javaScriptString(
            "window.getSelection().toString()",
            in: controller.view as! WKWebView
        )
        #expect(secondSelection.lowercased() == "alpha")

        let missing = await withCheckedContinuation { continuation in
            controller.find(query: "not present", direction: .initial) {
                continuation.resume(returning: $0)
            }
        }
        #expect(missing?.found == false)
    }

    @Test func commandFindUsesSelectedPreviewAndSourceText() async throws {
        _ = NSApplication.shared
        let document = MarkdownDocument()
        document.text = "# Alpha heading\n\nBody alpha text"
        let main = MainViewController()
        main.document = document
        _ = main.view
        main.reloadFromDocument()

        let preview = try #require(
            main.children.compactMap { $0 as? PreviewViewController }.first
        )
        try await waitUntilReady(preview, timeout: .seconds(10))
        try await runJavaScript("""
            (function() {
                var node = document.querySelector('p').firstChild;
                var offset = node.nodeValue.toLocaleLowerCase().indexOf('alpha');
                var range = document.createRange();
                range.setStart(node, offset);
                range.setEnd(node, offset + 5);
                var selection = window.getSelection();
                selection.removeAllRanges();
                selection.addRange(range);
            })();
            """, in: preview.view as! WKWebView)

        main.showFind(nil)
        try await waitForCondition(timeout: .seconds(3)) {
            main.currentFindQuery == "alpha"
                && main.currentFindResultDescription == "1 / 2"
        }

        main.toggleMode(nil)
        try await waitForCondition(timeout: .seconds(3)) { main.mode == .source }
        let source = try #require(
            main.children.compactMap { $0 as? SourceViewController }.first
        )
        let secondAlpha = (source.currentText as NSString).range(
            of: "alpha",
            options: [.caseInsensitive, .backwards]
        )
        source.setEditorSelectedRange(secondAlpha)

        main.showFind(nil)

        #expect(main.currentFindQuery == "alpha")
        #expect(main.currentFindResultDescription == "2 / 2")
    }

    @Test func replacesCurrentAndAllRemainingRenderedPreviewMatches() async throws {
        _ = NSApplication.shared
        let controller = PreviewViewController()
        var latestMarkdown: String?
        controller.onMarkdownEdited = { latestMarkdown = $0 }
        _ = controller.view
        controller.load(markdown: "Alpha alpha ALPHA")
        try await waitUntilReady(controller, timeout: .seconds(10))

        _ = await withCheckedContinuation { continuation in
            controller.find(query: "alpha", direction: .initial) {
                continuation.resume(returning: $0)
            }
        }
        let current = await withCheckedContinuation { continuation in
            controller.replaceCurrent(query: "alpha", with: "Beta") {
                continuation.resume(returning: $0)
            }
        }
        #expect(current?.replacements == 1)

        let remaining = await withCheckedContinuation { continuation in
            controller.replaceAll(query: "alpha", with: "Gamma") {
                continuation.resume(returning: $0)
            }
        }
        #expect(remaining?.replacements == 2)

        try await waitForCondition(timeout: .seconds(3)) {
            latestMarkdown == "Beta Gamma Gamma"
        }
        let renderedText = try await javaScriptString(
            "document.getElementById('content').textContent",
            in: controller.view as! WKWebView
        )
        #expect(renderedText.trimmingCharacters(in: .whitespacesAndNewlines) == "Beta Gamma Gamma")

        controller.load(markdown: "a a")
        try await waitUntilReady(controller, timeout: .seconds(10))
        let expanding = await withCheckedContinuation { continuation in
            controller.replaceAll(query: "a", with: "aa") {
                continuation.resume(returning: $0)
            }
        }
        #expect(expanding?.replacements == 2)
        let expandedText = try await javaScriptString(
            "document.getElementById('content').textContent",
            in: controller.view as! WKWebView
        )
        #expect(expandedText.trimmingCharacters(in: .whitespacesAndNewlines) == "aa aa")
    }

    @Test func keepsComplexBlockBoundariesAndLazilyRendersMermaid() async throws {
        _ = NSApplication.shared
        let prefix = (0..<78).map { "## Prefix \($0)" }.joined(separator: "\n")
        let tail = String(repeating: "tail filler ", count: 50_000)
        let markdown = """
        \(prefix)
        - alpha
        - beta
        - gamma

        | Left | Right |
        | --- | ---: |
        | A | B |

        ```swift
        let answer = 42
        ```

        Math: $x^2 + y^2$

        ```mermaid
        graph TD
          A --> B
        ```

        \(tail)
        """
        #expect(LongDocumentPolicy.isLongDocument(markdown))

        let controller = PreviewViewController()
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(15))
        let webView = controller.view as! WKWebView

        let result = try await javaScriptString("""
            (function() {
                var diagram = document.querySelector('.aropyt-mermaid');
                return [
                    document.querySelectorAll('li').length,
                    document.querySelectorAll('table tbody tr').length,
                    document.querySelector('pre code.language-swift').textContent.trim(),
                    document.querySelectorAll('.katex').length,
                    diagram ? diagram.getAttribute('data-mermaid-source') : ''
                ].join('|');
            })();
            """, in: webView)
        #expect(result.hasPrefix("3|1|let answer = 42|"), "\(result)")
        #expect(result.contains("|graph TD"), "\(result)")
        let parts = result.split(separator: "|", omittingEmptySubsequences: false)
        #expect((Int(parts[3]) ?? 0) > 0)

        try await runJavaScript(
            "document.querySelector('.aropyt-mermaid').scrollIntoView({block:'center'});",
            in: webView
        )
        let mermaidRendered = try await waitForJavaScriptBoolean(
            "!!document.querySelector('.aropyt-mermaid svg')",
            in: webView,
            timeout: .seconds(10)
        )
        #expect(mermaidRendered)
    }

    @Test func mermaidUsesVectorViewBoxZoomPanAndSVGExport() async throws {
        _ = NSApplication.shared
        let markdown = """
        ```mermaid
        graph LR
          Alpha --> Beta
        ```
        """
        let controller = PreviewViewController()
        var exportedSVG: String?
        var exportedName: String?
        var convertedMarkdown: String?
        controller.onMermaidExportRequested = { svg, name in
            exportedSVG = svg
            exportedName = name
        }
        controller.onMarkdownEdited = { convertedMarkdown = $0 }
        _ = controller.view
        controller.load(markdown: markdown)
        try await waitUntilReady(controller, timeout: .seconds(10))
        let webView = controller.view as! WKWebView
        let rendered = try await waitForJavaScriptBoolean(
            "!!document.querySelector('.aropyt-mermaid svg')",
            in: webView,
            timeout: .seconds(10)
        )
        #expect(rendered)

        let interaction = try await javaScriptString("""
            (function() {
                var diagram = document.querySelector('.aropyt-mermaid');
                var zoomOut = diagram.querySelector('[data-mermaid-action="zoom-out"]');
                var zoomIn = diagram.querySelector('[data-mermaid-action="zoom-in"]');
                var reset = diagram.querySelector('[data-mermaid-action="reset"]');
                var viewport = diagram.querySelector('.aropyt-mermaid-viewport');
                var canvas = diagram.querySelector('.aropyt-mermaid-canvas');
                var svg = diagram.querySelector('svg');
                function currentViewBox() {
                    var box = svg.viewBox.baseVal;
                    return {x: box.x, y: box.y, width: box.width, height: box.height};
                }
                function nearlyEqual(left, right) {
                    return Math.abs(left - right) < 0.001;
                }
                var baseViewBox = currentViewBox();
                for (var i = 0; i < 30; i += 1) zoomOut.click();
                var minimum = diagram.getAttribute('data-mermaid-zoom');
                var minimumDisabled = zoomOut.disabled;
                var minimumViewBox = currentViewBox();
                for (var j = 0; j < 30; j += 1) zoomIn.click();
                var maximum = diagram.getAttribute('data-mermaid-zoom');
                var maximumDisabled = zoomIn.disabled;
                var maximumViewBox = currentViewBox();
                viewport.dispatchEvent(new PointerEvent('pointerdown', {
                    bubbles: true, pointerId: 7, clientX: 20, clientY: 30
                }));
                viewport.dispatchEvent(new PointerEvent('pointermove', {
                    bubbles: true, pointerId: 7, clientX: 65, clientY: 80
                }));
                viewport.dispatchEvent(new PointerEvent('pointerup', {
                    bubbles: true, pointerId: 7, clientX: 65, clientY: 80
                }));
                var panX = diagram.getAttribute('data-mermaid-pan-x');
                var panY = diagram.getAttribute('data-mermaid-pan-y');
                var pannedViewBox = currentViewBox();
                reset.click();
                var resetViewBox = currentViewBox();
                return [
                    minimum === '0.5',
                    minimumDisabled,
                    nearlyEqual(minimumViewBox.width, baseViewBox.width * 2)
                        && nearlyEqual(minimumViewBox.height, baseViewBox.height * 2),
                    maximum === '5',
                    maximumDisabled,
                    nearlyEqual(maximumViewBox.width, baseViewBox.width / 5)
                        && nearlyEqual(maximumViewBox.height, baseViewBox.height / 5),
                    panX === '45',
                    panY === '50',
                    pannedViewBox.x < maximumViewBox.x,
                    pannedViewBox.y < maximumViewBox.y,
                    canvas.style.transform === ''
                        && getComputedStyle(canvas).transform === 'none',
                    diagram.getAttribute('data-mermaid-zoom') === '1',
                    diagram.getAttribute('data-mermaid-pan-x') === '0'
                        && diagram.getAttribute('data-mermaid-pan-y') === '0',
                    nearlyEqual(resetViewBox.x, baseViewBox.x)
                        && nearlyEqual(resetViewBox.y, baseViewBox.y)
                        && nearlyEqual(resetViewBox.width, baseViewBox.width)
                        && nearlyEqual(resetViewBox.height, baseViewBox.height),
                    diagram.querySelector('.aropyt-mermaid-zoom-value').textContent === '100%'
                ].join('|');
            })();
            """, in: webView)
        let expectedInteraction = Array(repeating: "true", count: 15).joined(separator: "|")
        #expect(interaction == expectedInteraction, "\(interaction)")

        try await runJavaScript(
            "document.querySelector('[data-mermaid-action=\"export-svg\"]').click();",
            in: webView
        )
        try await waitForCondition(timeout: .seconds(2)) { exportedSVG != nil }
        #expect(exportedName == "mermaid-diagram-1.svg")
        #expect(exportedSVG?.hasPrefix("<?xml version=\"1.0\"") == true)
        #expect(exportedSVG?.contains("<svg") == true)
        #expect(exportedSVG?.contains("Alpha") == true)
        #expect(exportedSVG?.contains("Beta") == true)

        try await runJavaScript(
            "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: webView
        )
        try await waitForCondition(timeout: .seconds(2)) { convertedMarkdown != nil }
        #expect(convertedMarkdown?.contains("```mermaid\ngraph LR\n  Alpha --> Beta\n```") == true)
    }

    @Test func switchingToSourceFlushesLongPreviewAndSavesInNeverMode() async throws {
        _ = NSApplication.shared
        let preferences = AutoSavePreferences.shared
        let oldMode = preferences.mode
        preferences.mode = .never
        defer { preferences.mode = oldMode }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AropytEditor-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let markdown = String(repeating: "source switch text ", count: 32_000)
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)

        let document = MarkdownDocument()
        document.fileURL = fileURL
        document.fileType = "net.daringfireball.markdown"
        document.text = markdown
        let main = MainViewController()
        main.document = document
        _ = main.view
        main.reloadFromDocument()
        guard let preview = main.children.compactMap({ $0 as? PreviewViewController }).first else {
            Issue.record("Preview controller was not embedded")
            return
        }
        try await waitUntilReady(preview, timeout: .seconds(10))

        try await runJavaScript(
            "document.getElementById('content').insertAdjacentHTML('beforeend', '<p>source switch marker</p>');"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: preview.view as! WKWebView
        )
        try await waitForCondition(timeout: .seconds(2)) { preview.isDirty }

        main.toggleMode(nil)
        try await waitForCondition(timeout: .seconds(10)) { main.mode == .source }
        try await waitForCondition(timeout: .seconds(10)) {
            (try? String(contentsOf: fileURL, encoding: .utf8).contains("source switch marker")) == true
        }
        #expect(document.text.contains("source switch marker"))
    }

    @Test func commandSaveFlushesLongPreviewBeforeWritingDisk() async throws {
        _ = NSApplication.shared
        let preferences = AutoSavePreferences.shared
        let oldMode = preferences.mode
        preferences.mode = .never
        defer { preferences.mode = oldMode }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AropytEditor-save-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let markdown = String(repeating: "command save text ", count: 32_000)
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        let (document, main, preview) = try await makeLongDocumentEditor(
            markdown: markdown,
            fileURL: fileURL
        )

        try await runJavaScript(
            "document.getElementById('content').insertAdjacentHTML('beforeend', '<p>command save marker</p>');"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: preview.view as! WKWebView
        )
        try await waitForCondition(timeout: .seconds(2)) { preview.isDirty }

        main.saveDocument(nil)
        try await waitForCondition(timeout: .seconds(10)) {
            (try? String(contentsOf: fileURL, encoding: .utf8).contains("command save marker")) == true
        }
        #expect(document.text.contains("command save marker"))
    }

    @Test func failedFlushStopsClosePreparationAndKeepsOldMarkdown() async throws {
        _ = NSApplication.shared
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AropytEditor-close-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let markdown = String(repeating: "close safety text ", count: 32_000)
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        let (document, main, preview) = try await makeLongDocumentEditor(
            markdown: markdown,
            fileURL: fileURL
        )
        let webView = preview.view as! WKWebView

        try await runJavaScript(
            "document.getElementById('content').insertAdjacentHTML('beforeend', '<p>must stay in DOM</p>');"
                + "document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));",
            in: webView
        )
        try await waitForCondition(timeout: .seconds(2)) { preview.isDirty }
        try await runJavaScript("""
            window.aropytFlushPreviewEdits = function(requestID) {
                window.webkit.messageHandlers.previewFlushResult.postMessage({
                    requestID: requestID,
                    success: false,
                    markdown: null,
                    error: 'injected conversion failure'
                });
            };
            true;
            """, in: webView)

        let mayClose = await withCheckedContinuation { continuation in
            main.prepareToClose { continuation.resume(returning: $0) }
        }
        #expect(!mayClose)
        #expect(preview.isDirty)
        #expect(!document.text.contains("must stay in DOM"))
        #expect((try? String(contentsOf: fileURL, encoding: .utf8).contains("must stay in DOM")) != true)
    }

    @Test func modeSwitchSynchronizesViewportInBothDirections() async throws {
        _ = NSApplication.shared
        let markdown = (0..<12_000)
            .map { index in
                let math = index.isMultiple(of: 400) ? " $x_{\(index)}$" : ""
                return "## Viewport anchor \(index) — 中文 👋\(math)\n"
            }
            .joined()
        #expect(LongDocumentPolicy.isLongDocument(markdown))

        let document = MarkdownDocument()
        document.text = markdown
        let main = MainViewController()
        main.document = document
        _ = main.view
        main.reloadFromDocument()
        guard let preview = main.children.compactMap({ $0 as? PreviewViewController }).first else {
            throw IntegrationError.missingPreviewController
        }
        try await waitUntilReady(preview, timeout: .seconds(15))

        let firstTarget = (markdown as NSString).range(of: "## Viewport anchor 7600").location
        preview.scrollToSourceOffset(firstTarget)
        try await waitForViewport(preview, near: firstTarget, tolerance: 180)

        main.toggleMode(nil)
        try await waitForCondition(timeout: .seconds(10)) { main.mode == .source }
        guard let source = main.children.compactMap({ $0 as? SourceViewController }).first else {
            throw IntegrationError.missingSourceController
        }
        try await waitForSourceViewport(source, near: firstTarget, tolerance: 180)

        let secondTarget = (markdown as NSString).range(of: "## Viewport anchor 2400").location
        source.scrollToSourceOffset(secondTarget)
        try await waitForSourceViewport(source, near: secondTarget, tolerance: 180)

        main.toggleMode(nil)
        try await waitForCondition(timeout: .seconds(10)) { main.mode == .preview }
        try await waitForViewport(preview, near: secondTarget, tolerance: 180)
    }

    @Test func ordinaryDocumentModeSwitchAlsoSynchronizesViewport() async throws {
        _ = NSApplication.shared
        let markdown = (0..<300)
            .map { "## Ordinary viewport \($0) — 中文 👋\n" }
            .joined()
        #expect(!LongDocumentPolicy.isLongDocument(markdown))

        let document = MarkdownDocument()
        document.text = markdown
        let main = MainViewController()
        main.document = document
        _ = main.view
        main.reloadFromDocument()
        guard let preview = main.children.compactMap({ $0 as? PreviewViewController }).first else {
            throw IntegrationError.missingPreviewController
        }
        try await waitUntilReady(preview, timeout: .seconds(10))

        let previewTarget = (markdown as NSString).range(of: "## Ordinary viewport 220").location
        preview.scrollToSourceOffset(previewTarget)
        try await waitForViewport(preview, near: previewTarget, tolerance: 120)
        main.toggleMode(nil)
        try await waitForCondition(timeout: .seconds(5)) { main.mode == .source }
        guard let source = main.children.compactMap({ $0 as? SourceViewController }).first else {
            throw IntegrationError.missingSourceController
        }
        try await waitForSourceViewport(source, near: previewTarget, tolerance: 120)

        let sourceTarget = (markdown as NSString).range(of: "## Ordinary viewport 80").location
        source.scrollToSourceOffset(sourceTarget)
        try await waitForSourceViewport(source, near: sourceTarget, tolerance: 120)
        main.toggleMode(nil)
        try await waitForCondition(timeout: .seconds(5)) { main.mode == .preview }
        try await waitForViewport(preview, near: sourceTarget, tolerance: 120)
    }

    private func waitForFirstBatch(_ controller: PreviewViewController,
                                   started: ContinuousClock.Instant) async throws -> Duration {
        while started.duration(to: .now) < .seconds(10) {
            switch controller.renderState {
            case .rendering(let completed, _) where completed > 0:
                return started.duration(to: .now)
            case .ready:
                return started.duration(to: .now)
            default:
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        throw IntegrationError.timeout("first preview batch")
    }

    private func waitUntilReady(_ controller: PreviewViewController,
                                timeout: Duration) async throws {
        let clock = ContinuousClock()
        let started = clock.now
        while started.duration(to: clock.now) < timeout {
            if controller.renderState == .ready { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        let readyState = try? await javaScriptString("document.readyState + '|' + document.title", in: controller.view as! WKWebView)
        throw IntegrationError.timeout(
            "complete preview; navigationFinished=\(controller.navigationDidFinish); "
                + "navigationError=\(controller.lastNavigationErrorDescription ?? "none"); "
                + "document=\(readyState ?? "unavailable")"
        )
    }

    private func snapshot(from webView: WKWebView) async throws -> Snapshot {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript("""
                (function() {
                    var headings = document.querySelectorAll('h1, h2');
                    return [
                        document.querySelectorAll('h1').length,
                        document.querySelectorAll('h2').length,
                        headings.length ? headings[0].textContent : '',
                        headings.length ? headings[headings.length - 1].textContent : '',
                        document.getElementById('content').getAttribute('contenteditable') || '',
                        document.querySelectorAll('.aropyt-render-batch').length,
                        window.aropytMatchesWholeRender ? window.aropytMatchesWholeRender() : false
                    ];
                })();
                """) { value, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let values = value as? [Any], values.count == 7 else {
                    continuation.resume(throwing: IntegrationError.invalidJavaScriptResult)
                    return
                }
                continuation.resume(returning: Snapshot(
                    h1Count: values[0] as? Int ?? 0,
                    h2Count: values[1] as? Int ?? 0,
                    firstHeading: values[2] as? String ?? "",
                    lastHeading: values[3] as? String ?? "",
                    editable: values[4] as? String ?? "",
                    batchWrapperCount: values[5] as? Int ?? -1,
                    matchesWholeRender: values[6] as? Bool ?? false
                ))
            }
        }
    }

    private func runJavaScript(_ script: String, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            webView.evaluateJavaScript(script) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func waitForJavaScriptBoolean(_ script: String,
                                          in webView: WKWebView,
                                          timeout: Duration) async throws -> Bool {
        let clock = ContinuousClock()
        let started = clock.now
        while started.duration(to: clock.now) < timeout {
            let value: Bool = try await withCheckedThrowingContinuation { continuation in
                webView.evaluateJavaScript(script) { value, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: value as? Bool ?? false)
                    }
                }
            }
            if value { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private func waitForViewport(_ preview: PreviewViewController,
                                 near expectedOffset: Int,
                                 tolerance: Int) async throws {
        let clock = ContinuousClock()
        let started = clock.now
        var lastOffset: Int?
        while started.duration(to: clock.now) < .seconds(5) {
            let offset = await withCheckedContinuation { continuation in
                preview.viewportSourceOffset { continuation.resume(returning: $0) }
            }
            lastOffset = offset
            if let offset, abs(offset - expectedOffset) <= tolerance { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw IntegrationError.timeout(
            "preview viewport near \(expectedOffset); last offset \(String(describing: lastOffset))"
        )
    }

    private func waitForSourceViewport(_ source: SourceViewController,
                                       near expectedOffset: Int,
                                       tolerance: Int) async throws {
        let clock = ContinuousClock()
        let started = clock.now
        var lastOffset = source.viewportSourceOffset()
        while started.duration(to: clock.now) < .seconds(5) {
            lastOffset = source.viewportSourceOffset()
            if abs(lastOffset - expectedOffset) <= tolerance { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw IntegrationError.timeout(
            "source viewport near \(expectedOffset); last offset \(lastOffset)"
        )
    }

    private func waitForLoadedImage(in webView: WKWebView,
                                    expectedWidth: Int = 1) async throws -> String {
        let clock = ContinuousClock()
        let started = clock.now
        var lastState = ""
        while started.duration(to: clock.now) < .seconds(5) {
            lastState = try await javaScriptString(
                "var image = document.querySelector('img');"
                    + " image ? [image.complete, image.naturalWidth, image.src].join('|') : '';",
                in: webView
            )
            let parts = lastState.split(separator: "|", maxSplits: 2).map(String.init)
            if parts.count == 3, parts[0] == "true", parts[1] == String(expectedWidth) {
                return parts[2]
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw IntegrationError.timeout("local image load; last state \(lastState)")
    }

    private func pngData(width: Int) throws -> Data {
        let representation = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let color = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        for x in 0..<width {
            representation.setColor(color, atX: x, y: 0)
        }
        return try #require(representation.representation(using: .png, properties: [:]))
    }

    private func makeLongDocumentEditor(markdown: String,
                                        fileURL: URL) async throws
        -> (MarkdownDocument, MainViewController, PreviewViewController) {
        let document = MarkdownDocument()
        document.fileURL = fileURL
        document.fileType = "net.daringfireball.markdown"
        document.text = markdown
        let main = MainViewController()
        main.document = document
        _ = main.view
        main.reloadFromDocument()
        guard let preview = main.children.compactMap({ $0 as? PreviewViewController }).first else {
            throw IntegrationError.missingPreviewController
        }
        try await waitUntilReady(preview, timeout: .seconds(10))
        return (document, main, preview)
    }

    private func waitForCondition(timeout: Duration,
                                  condition: @escaping @MainActor () -> Bool) async throws {
        let clock = ContinuousClock()
        let started = clock.now
        while started.duration(to: clock.now) < timeout {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw IntegrationError.timeout("condition")
    }

    private func javaScriptString(_ script: String, in webView: WKWebView) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(script) { value, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: value as? String ?? "")
                }
            }
        }
    }

    private enum IntegrationError: Error {
        case timeout(String)
        case invalidJavaScriptResult
        case missingPreviewController
        case missingSourceController
    }
}
