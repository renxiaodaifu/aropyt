import AppKit
import MarkdownCore
import Testing
@testable import AropytEditor

@Suite("Document reload")
@MainActor
struct DocumentReloadTests {
    @Test func reloadsCleanDocumentFromDisk() throws {
        _ = NSApplication.shared
        let fileURL = temporaryMarkdownURL()
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try "updated on disk".write(to: fileURL, atomically: true, encoding: .utf8)

        let document = MarkdownDocument()
        document.fileURL = fileURL
        document.fileType = "net.daringfireball.markdown"
        document.text = "original contents"

        try document.reloadFromDisk()

        #expect(document.text == "updated on disk")
        #expect(!document.isDocumentEdited)
        #expect(document.undoManager?.canUndo != true)
    }

    @Test func refusesToOverwriteUnsavedChanges() throws {
        _ = NSApplication.shared
        let fileURL = temporaryMarkdownURL()
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try "updated on disk".write(to: fileURL, atomically: true, encoding: .utf8)

        let document = MarkdownDocument()
        document.fileURL = fileURL
        document.fileType = "net.daringfireball.markdown"
        document.text = "original contents"
        document.updateText("unsaved local edit", actionName: "Edit")

        #expect(throws: MarkdownDocument.ReloadFromDiskError.unsavedChanges) {
            try document.reloadFromDisk()
        }
        #expect(document.text == "unsaved local edit")
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "updated on disk")
    }

    @Test func refusesUntitledDocument() {
        _ = NSApplication.shared
        let document = MarkdownDocument()

        #expect(throws: MarkdownDocument.ReloadFromDiskError.noFileURL) {
            try document.reloadFromDisk()
        }
    }

    @Test func sourceOffsetMapperTracksOffsetsAcrossEdits() {
        let original = """
        # Intro
        First paragraph.

        ## Middle
        Keep this anchor line intact.

        ## Footer
        Ending paragraph.
        """
        let anchorRange = (original as NSString).range(of: "anchor")

        // Edit after anchor keeps offset unchanged.
        let editedAfter = original.replacingOccurrences(of: "Ending paragraph.", with: "Much longer ending paragraph!\nMore lines.")
        #expect(SourceOffsetMapper.mapRange(anchorRange, from: original, to: editedAfter) == anchorRange)

        // Edit before anchor shifts offset by UTF-16 delta (including emoji).
        let insertedPrefix = "Added heading 🚀\nWith extra line.\n\n"
        let editedBefore = insertedPrefix + original
        let expectedBeforeRange = (editedBefore as NSString).range(of: "anchor")
        #expect(SourceOffsetMapper.mapRange(anchorRange, from: original, to: editedBefore) == expectedBeforeRange)

        // Edits both before and after anchor keep middle line anchored.
        let editedBoth = insertedPrefix + editedAfter
        let expectedBothRange = (editedBoth as NSString).range(of: "anchor")
        #expect(SourceOffsetMapper.mapRange(anchorRange, from: original, to: editedBoth) == expectedBothRange)

        // Edge cases: empty texts and identical texts.
        #expect(SourceOffsetMapper.mapOffset(42, from: original, to: "") == 0)
        #expect(SourceOffsetMapper.mapOffset(42, from: "", to: original) == 0)
        #expect(SourceOffsetMapper.mapOffset(anchorRange.location, from: original, to: original) == anchorRange.location)
    }

    @Test func sourceModeReloadPreservesMappedViewportAndSelection() async throws {
        _ = NSApplication.shared
        let fileURL = temporaryMarkdownURL()
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let original = (0..<200)
            .map { index in "## Section \(index)\nParagraph body for section \(index) with enough text.\n\n" }
            .joined()
        try original.write(to: fileURL, atomically: true, encoding: .utf8)

        let document = MarkdownDocument()
        document.fileURL = fileURL
        document.fileType = "net.daringfireball.markdown"
        document.text = original

        let main = MainViewController()
        main.document = document
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 500),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = main
        defer { window.close() }
        main.reloadFromDocument()

        // Switch to source mode and scroll to a middle section.
        main.toggleMode(nil)
        let deadline = ContinuousClock.now + .seconds(5)
        while main.mode != .source, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(main.mode == .source)
        main.view.layoutSubtreeIfNeeded()

        let source = try #require(main.children.compactMap { $0 as? SourceViewController }.first)
        let viewportAnchor = (original as NSString).range(of: "## Section 120").location
        let selectionRange = (original as NSString).range(of: "section 122")
        source.setEditorSelectedRange(selectionRange)
        source.scrollToSourceOffset(viewportAnchor)
        try await Task.sleep(for: .milliseconds(80))

        let offsetBeforeReload = source.viewportSourceOffset()
        #expect(
            abs(offsetBeforeReload - viewportAnchor) < 120,
            "before reload: offset=\(offsetBeforeReload), anchor=\(viewportAnchor)"
        )

        // Modify the top of the file on disk (far from the current cursor/viewport).
        let prepended = "# Newly Prepended Header\n" + String(repeating: "Extra intro line.\n", count: 15) + "\n"
        let updated = prepended + original
        try updated.write(to: fileURL, atomically: true, encoding: .utf8)

        main.reloadDocument(nil)
        try await Task.sleep(for: .milliseconds(80))

        #expect(document.text == updated)
        let expectedViewport = (updated as NSString).range(of: "## Section 120").location
        let expectedSelection = (updated as NSString).range(of: "section 122")
        #expect(source.editorSelectedRange == expectedSelection)
        #expect(abs(source.viewportSourceOffset() - expectedViewport) < 120)
    }

    private func temporaryMarkdownURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AropytEditor-reload-\(UUID().uuidString).md")
    }
}
