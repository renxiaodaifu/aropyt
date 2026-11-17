import AppKit
import Testing
import WebKit
@testable import AropytEditor

@Suite("Preview image editing", .serialized) @MainActor
struct PreviewImageEditingTests {
    @Test func imageWidthAltReplacementRemovalAndUndoRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: root.appendingPathComponent("one.png"))
        try data.write(to: root.appendingPathComponent("two.png"))
        let preview = PreviewViewController()
        var edited = ""
        preview.onMarkdownEdited = { edited = $0 }
        preview.load(markdown: "before ![original](one.png) after", documentURL: root.appendingPathComponent("note.md"))
        try await ready(preview)
        let web = preview.view as! WKWebView
        let window = NSWindow(contentRect: web.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = web; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func command(_ action: String, _ args: [String: Any] = [:]) async throws {
            let result = try await web.callAsyncJavaScript("""
                document.querySelector('img').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true}));
                return window.aropytImageCommand(action, args);
                """, arguments: ["action": action, "args": args], in: nil, contentWorld: .page)
            #expect(result as? Bool == true)
            try await Task.sleep(for: .milliseconds(200))
        }
        try await command("width", ["width": 120])
        #expect(edited.contains("width=\"120\""))
        #expect(edited.contains("src=\"one.png\""))
        #expect(!edited.contains("aropyt-document:"))
        let size = try await web.evaluateJavaScript("[document.querySelector('img').width, document.querySelector('img').height]") as? [Int]
        #expect(size == [120, 60])
        try await command("alt", ["alt": "[caption] & 中文"])
        #expect(edited.contains("[caption] &amp; 中文"))
        let beforeReplace = edited
        try await command("replace", ["source": "two.png", "resolved": root.appendingPathComponent("two.png").absoluteString])
        #expect(edited.contains("two.png"))
        #expect(edited.contains("width=\"120\""))
        _ = try await web.evaluateJavaScript("document.execCommand('undo')")
        try await Task.sleep(for: .milliseconds(200))
        #expect(edited == beforeReplace)
        let persisted = edited
        preview.load(markdown: persisted + "\n", documentURL: root.appendingPathComponent("note.md"))
        try await ready(preview)
        #expect((try await web.evaluateJavaScript("document.querySelector('img').getAttribute('width')") as? String) == "120")
        let html = try await DocumentExporter().renderHTML(markdown: persisted, documentURL: root.appendingPathComponent("note.md"), title: "Image")
        #expect(html.contains("width=\"120\""))
        #expect(html.contains("data:image/png;base64,"))
        try await command("reset")
        #expect(!edited.contains("width="))
        #expect(edited.contains("\\[caption\\]"))
        try await command("delete")
        #expect(!edited.contains("one.png"))
        #expect(edited.contains("before")); #expect(edited.contains("after"))
        #expect(!edited.contains("\u{200B}"))
        #expect(try Data(contentsOf: root.appendingPathComponent("one.png")) == data)
    }

    @Test func resizeHandleUsesSamePersistedCommand() async throws {
        let preview = PreviewViewController()
        preview.load(markdown: "![x](data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=)")
        try await ready(preview)
        let web = preview.view as! WKWebView
        _ = try await web.evaluateJavaScript("document.querySelector('img').click()")
        #expect((try await web.evaluateJavaScript("document.getElementById('aropyt-image-resize-handle').hidden") as? Bool) == false)
        #expect((try await web.evaluateJavaScript("document.getElementById('content').contains(document.getElementById('aropyt-image-resize-handle'))") as? Bool) == false)
        #expect((try await web.evaluateJavaScript("window.aropytImageCommand('width', {width:-1})") as? Bool) == false)
    }
    private func ready(_ preview: PreviewViewController) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while preview.renderState != .ready {
            guard ContinuousClock.now < deadline else { throw CocoaError(.coderReadCorrupt) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
