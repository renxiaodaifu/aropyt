import AppKit
import PDFKit
import Testing
import WebKit
@testable import AropytEditor

@Suite("Document export", .serialized)
@MainActor
struct DocumentExportTests {
    @Test func defaultDestinationUsesMarkdownDirectoryAndStem() {
        let source = URL(fileURLWithPath: "/tmp/中文目录/note.v2.md")
        #expect(DocumentExportFormat.pdf.suggestedURL(for: source, title: "ignored").path == "/tmp/中文目录/note.v2.pdf")
        #expect(DocumentExportFormat.html.suggestedURL(for: source, title: "ignored").path == "/tmp/中文目录/note.v2.html")
        #expect(DocumentExportFormat.html.suggestedURL(for: nil, title: "Untitled").lastPathComponent == "Untitled.html")
    }

    @Test func shortcutDefaultsPersistenceAndExistingCommandE() throws {
        let suite = "export-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = ShortcutManager(userDefaults: defaults)
        #expect(manager.shortcut(for: .exportPDF) == KeyboardShortcut(keyEquivalent: "e", modifiers: .command))
        #expect(manager.shortcut(for: .exportHTML).keyEquivalent.isEmpty)
        let custom = KeyboardShortcut(keyEquivalent: "e", modifiers: [.command, .shift])
        manager.updateShortcut(for: .exportHTML, to: custom)
        #expect(ShortcutManager(userDefaults: defaults).shortcut(for: .exportHTML) == custom)
        #expect(manager.conflictDescription(for: custom, excluding: .exportPDF) != nil)
        defaults.set(try JSONEncoder().encode(["bold": ShortcutAction.exportPDF.defaultShortcut]), forKey: "AropytEditor.shortcuts")
        let migrated = ShortcutManager(userDefaults: defaults)
        #expect(migrated.shortcut(for: .bold) == ShortcutAction.exportPDF.defaultShortcut)
        #expect(migrated.shortcut(for: .exportPDF).keyEquivalent.isEmpty)
    }

    @Test func contextMenuPreservesExistingItemsAndAddsBothFormatsOnce() throws {
        _ = NSApplication.shared
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: nil, keyEquivalent: "")
        DocumentExportMenu.append(to: menu)
        DocumentExportMenu.append(to: menu)
        #expect(menu.items.count == 3)
        let submenu = try #require(menu.items.last?.submenu)
        #expect(submenu.items.map(\.action) == [#selector(MainViewController.exportPDF(_:)), #selector(MainViewController.exportHTML(_:))])
    }

    @Test func standaloneHTMLIncludesMathOffscreenDiagramsAndEmbeddedImages() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("图片.png"))
        let markdown = "# 中文导出\n\n公式 $x^2$\n\n![图片](图片.png)\n\n```swift\nlet answer = 42\n```\n\n"
            + String(repeating: "正文内容\n\n", count: 100)
            + "```mermaid\ngraph TD\n A[开始] --> B[完成]\n```\n\n最后一段\n\n`(prefers-color-scheme: dark)`"
        let html = try await DocumentExporter().renderHTML(markdown: markdown,
            documentURL: directory.appendingPathComponent("笔记.md"), title: "中文 <笔记>")
        #expect(html.contains("data:image/png;base64,"))
        #expect(html.contains("data:font/woff2;base64,"))
        #expect(html.contains("katex"))
        #expect(html.contains("<svg"))
        #expect(html.contains("hljs-keyword"))
        #expect(html.contains("最后一段"))
        #expect(html.contains("<code>(prefers-color-scheme: dark)</code>"))
        #expect(html.contains("<title>中文 &lt;笔记&gt;</title>"))
        #expect(!html.contains("<script"))
        #expect(!html.contains("contenteditable="))
        #expect(!html.contains("aropyt-document://"))
        #expect(!html.contains("aropyt-resource://"))
        let web = WKWebView()
        web.loadHTMLString(html, baseURL: nil)
        try await Task.sleep(for: .seconds(1))
        let loaded = try await web.callAsyncJavaScript("await document.fonts.ready; return document.images[0].naturalWidth;", arguments: [:], in: nil, contentWorld: .page) as? Int
        #expect(loaded == 16)
    }

    @Test func longDocumentExportsLastBlock() async throws {
        let markdown = String(repeating: "paragraph\n\n", count: 5_100) + "# FINAL_EXPORT_MARKER"
        let html = try await DocumentExporter().renderHTML(markdown: markdown, documentURL: nil, title: "Long")
        #expect(html.contains("<h1>FINAL_EXPORT_MARKER</h1>"))
        #expect(html.components(separatedBy: "<p>paragraph</p>").count == 5_101)
    }

    @Test func missingLocalImageDoesNotOverwriteExistingOutput() async throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".html")
        try Data("existing".utf8).write(to: destination)
        defer { try? FileManager.default.removeItem(at: destination) }
        do {
            try await DocumentExporter().write(markdown: "![missing](missing-\(UUID()).png)",
                documentURL: URL(fileURLWithPath: "/tmp/note.md"), title: "Missing", format: .html, to: destination)
            Issue.record("Expected missing image failure")
        } catch {
            #expect(try String(contentsOf: destination) == "existing")
        }
    }

    @Test func pdfContainsMultipleA4PagesAndFinalText() async throws {
        _ = NSApplication.shared
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: destination) }
        let markdown = "# 导出验证 Export\n\n中文与公式 $E=mc^2$\n\n"
            + "| 项目 | 内容 |\n| --- | --- |\n| PDF | 自动分页 |\n\n"
            + "```mermaid\ngraph LR\n A[开始] --> B[完成]\n```\n\n"
            + (1...100).map { "第\($0)段：中文内容与 English text，用于验证页面边距及分页。\n\n" }.joined()
            + "```swift\n" + (1...90).map { "let value\($0) = \($0)" }.joined(separator: "\n")
            + "\n```\n\nFINALPDFMARKER"
        try await DocumentExporter().write(markdown: markdown, documentURL: nil,
            title: "Export", format: .pdf, to: destination)
        let pdf = try #require(PDFDocument(url: destination))
        #expect(pdf.pageCount > 1)
        #expect(pdf.string?.contains("FINALPDFMARKER") == true)
        #expect(pdf.string?.contains("value90") == true)
        let bounds = try #require(pdf.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(bounds.width - 595.28) < 2)
        #expect(abs(bounds.height - 841.89) < 2)
        if let qa = ProcessInfo.processInfo.environment["AROPYT_EXPORT_QA_DIR"] {
            let directory = URL(fileURLWithPath: qa)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(contentsOf: destination).write(to: directory.appendingPathComponent("export.pdf"))
            for index in 0..<pdf.pageCount {
                let image = pdf.page(at: index)!.thumbnail(of: NSSize(width: 900, height: 1273), for: .mediaBox)
                let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
                try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("page-\(index + 1).png"))
            }
        }
    }

    @Test func snapshotIncludesUnsavedSourceAndDirtyPreviewEdits() async throws {
        _ = NSApplication.shared
        let document = MarkdownDocument()
        document.text = "# Original"
        let main = MainViewController()
        main.document = document
        _ = main.view
        main.toggleMode(nil)
        try await waitUntil { main.mode == .source }
        let source = try #require(main.children.compactMap { $0 as? SourceViewController }.first)
        source.setText("# Unsaved source")
        let sourceSnapshot = await withCheckedContinuation { continuation in
            main.prepareExportSnapshot { continuation.resume(returning: $0) }
        }
        #expect(sourceSnapshot == "# Unsaved source")

        source.setText(String(repeating: "long text ", count: 54_000))
        main.toggleMode(nil)
        let preview = try #require(main.children.compactMap { $0 as? PreviewViewController }.first)
        try await waitUntil { preview.renderState == .ready }
        let web = preview.view as! WKWebView
        _ = try await web.evaluateJavaScript("""
            document.getElementById('content').insertAdjacentHTML('beforeend', '<p>UNSAVEDPREVIEW</p>');
            document.getElementById('content').dispatchEvent(new Event('input', {bubbles:true}));
            """)
        try await waitUntil { preview.isDirty }
        #expect(!document.text.contains("UNSAVEDPREVIEW"))
        let previewSnapshot = await withCheckedContinuation { continuation in
            main.prepareExportSnapshot { continuation.resume(returning: $0) }
        }
        #expect(previewSnapshot?.contains("UNSAVEDPREVIEW") == true)
        #expect(!preview.isDirty)
        #expect(document.fileURL == nil)
    }

    @Test func cancelledExportLeavesExistingFileUnchanged() async throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".html")
        try Data("existing".utf8).write(to: destination)
        defer { try? FileManager.default.removeItem(at: destination) }
        let task = Task { @MainActor in
            try await DocumentExporter().write(markdown: "# Cancel", documentURL: nil,
                                               title: "Cancel", format: .html, to: destination)
        }
        task.cancel()
        do { try await task.value; Issue.record("Expected cancellation") }
        catch { #expect(error is CancellationError) }
        #expect(try String(contentsOf: destination) == "existing")
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw CocoaError(.coderReadCorrupt) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
