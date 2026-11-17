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
        try await Task.sleep(for: .milliseconds(500))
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
        try await Task.sleep(for: .milliseconds(500))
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
}
