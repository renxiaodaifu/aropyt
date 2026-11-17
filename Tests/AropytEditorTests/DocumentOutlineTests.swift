import AppKit
import Testing
import WebKit
@testable import AropytEditor
import MarkdownCore

@Suite("Document outline") @MainActor
struct DocumentOutlineTests {
    @Test func sourceHeadingsIgnoreFencesAndPreserveUnicodeOffsets() {
        let text = "😀\r\n# 中文\r\n\n```md\n# hidden\n```\n\nTitle\n====\n## Child ##\n"
        let headings = MarkdownOutline.headings(in: text)
        #expect(headings.map(\.title) == ["中文", "Title", "Child"])
        #expect(headings.map(\.level) == [1, 1, 2])
        #expect(headings[0].offset == (text as NSString).range(of: "# 中文").location)
    }

    @Test func previewOutlineReadsLiveEditedHeadingsAndNavigates() async throws {
        let preview = PreviewViewController()
        preview.load(markdown: "# Start\n\n" + String(repeating: "paragraph\n\n", count: 100) + "## End")
        let deadline = ContinuousClock.now + .seconds(10)
        while preview.renderState != .ready {
            guard ContinuousClock.now < deadline else { throw CocoaError(.coderReadCorrupt) }
            try await Task.sleep(for: .milliseconds(20))
        }
        let web = preview.view as! WKWebView
        _ = try await web.evaluateJavaScript("document.querySelector('h2').textContent = 'Edited';")
        let headings = await withCheckedContinuation { continuation in
            preview.readOutline { entries, _ in continuation.resume(returning: entries) }
        }
        #expect(headings.map(\.title) == ["Start", "Edited"])
        preview.navigateToHeading(1)
        try await Task.sleep(for: .milliseconds(100))
        #expect((try await web.evaluateJavaScript("window.scrollY") as? Double ?? 0) > 0)
    }

    @Test func standaloneOutlineCanOpenAndCollapse() {
        let document = MarkdownDocument()
        document.text = "# Test"
        let window = EditorWindowController()
        document.addWindowController(window)
        window.setup(document: document)
        window.toggleDocumentOutline(nil)
        #expect(window.contentViewController is NSSplitViewController)
        window.toggleDocumentOutline(nil)
        document.close()
    }
}
