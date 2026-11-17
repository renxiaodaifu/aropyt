import AppKit
import Testing
@testable import AropytEditor

@Suite("External file changes", .serialized) @MainActor
struct ExternalChangeTests {
    private func fixture() throws -> (MarkdownDocument, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("note.md")
        try "original".write(to: url, atomically: true, encoding: .utf8)
        let document = MarkdownDocument()
        try document.loadWorkspaceFile(at: url)
        return (document, url)
    }
    @Test func atomicReplacementIsDetectedAndCannotOverwriteUnsavedEdits() async throws {
        let (document, url) = try fixture()
        defer { document.close(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        document.updateText("local edit")
        var changes = 0
        document.onExternalChange = { changes += 1 }
        try "external edit".write(to: url, atomically: true, encoding: .utf8)
        try await waitUntil { changes > 0 }
        #expect(changes > 0)
        #expect(document.hasExternalConflict)
        #expect(document.text == "local edit")
        #expect(throws: (any Error).self) {
            try document.writeSafely(to: url, ofType: MarkdownDocument.writableTypes[0], for: .saveOperation)
        }
        #expect(try String(contentsOf: url) == "external edit")
        try document.acceptDiskVersion()
        #expect(document.text == "external edit")
        #expect(!document.isDocumentEdited)
    }
    @Test func explicitKeepAllowsSavingAndOwnWriteDoesNotConflict() throws {
        let (document, url) = try fixture()
        defer { document.close(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        document.updateText("local edit")
        try "external".write(to: url, atomically: true, encoding: .utf8)
        #expect(!document.checkExternalChange())
        document.keepCurrentVersion()
        try document.writeSafely(to: url, ofType: MarkdownDocument.writableTypes[0], for: .saveOperation)
        #expect(document.checkExternalChange())
        #expect(try String(contentsOf: url) == "local edit")
    }
    @Test func renameTracksNewPathAndDeletePreservesText() async throws {
        let (document, url) = try fixture()
        let renamed = url.deletingLastPathComponent().appendingPathComponent("renamed.md")
        defer { document.close(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.moveItem(at: url, to: renamed)
        try await waitUntil { document.fileURL == renamed }
        #expect(document.fileURL == renamed)
        try FileManager.default.removeItem(at: renamed)
        #expect(!document.checkExternalChange())
        document.keepCurrentVersion()
        #expect(document.fileURL == nil)
        #expect(document.text == "original")
        #expect(document.isDocumentEdited)
    }

    @Test func cleanOpenDocumentRefreshesAutomatically() async throws {
        let (document, url) = try fixture()
        let controller = EditorWindowController()
        document.addWindowController(controller)
        controller.setup(document: document)
        defer { document.close(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try "refreshed".write(to: url, atomically: true, encoding: .utf8)
        let deadline = ContinuousClock.now + .seconds(5)
        while document.text != "refreshed", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(document.text == "refreshed")
        #expect(!document.isDocumentEdited)
        #expect(controller.editorViewController?.mode == .preview)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(25)) }
    }

    @Test func comparisonPanesHaveReadableArea() throws {
        let view = ExternalChangeView.comparison(current: "# 笔记\n\n当前编辑内容", disk: "# 笔记\n\n磁盘版本内容") as! NSStackView
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        let panes = view.arrangedSubviews.compactMap { $0 as? NSStackView }
        #expect(panes.count == 2)
        for pane in panes {
            let scroll = try #require(pane.arrangedSubviews.last as? NSScrollView)
            #expect(scroll.frame.height > 250)
            #expect(scroll.frame.width > 300)
        }
        if let directory = ProcessInfo.processInfo.environment["AROPYT_UI_QA_DIR"],
           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try bitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("conflict.png"))
        }
    }

    @Test func savingCopyDoesNotChangeActiveFilesBaseline() throws {
        let (document, url) = try fixture()
        defer { document.close(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        document.updateText("local edits")
        let copy = url.deletingLastPathComponent().appendingPathComponent("copy.md")
        try document.writeSafely(to: copy, ofType: MarkdownDocument.writableTypes[0], for: .saveToOperation)
        #expect(document.checkExternalChange())
        #expect(try String(contentsOf: url) == "original")
        #expect(try String(contentsOf: copy) == "local edits")
    }
}
