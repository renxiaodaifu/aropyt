import AppKit
import Testing
import WebKit
import MarkdownCore
@testable import AropytEditor

@Suite("Table editing", .serialized) @MainActor
struct TableEditingTests {
    @Test func excelTextPreservesQuotedNewlinesEmptyCellsAndPipes() throws {
        let rows = try #require(TabularText.parse("Name\tValue\r\n\"two\nlines\"\t\"a|b\"\r\nempty\t\r\n"))
        #expect(rows == [["Name", "Value"], ["two\nlines", "a|b"], ["empty", ""]])
        let markdown = TabularText.markdown(rows)
        #expect(markdown.contains("two<br>lines"))
        #expect(markdown.contains("a\\|b"))
        #expect(TabularText.parse("ordinary text") == nil)
    }

    @Test func previewTableMutationsRoundTripAndUndo() async throws {
        let preview = PreviewViewController()
        var edited = ""
        preview.onMarkdownEdited = { edited = $0 }
        preview.load(markdown: "| A | B |\n| --- | --- |\n| one | two |")
        let deadline = ContinuousClock.now + .seconds(10)
        while preview.renderState != .ready {
            guard ContinuousClock.now < deadline else { throw CocoaError(.coderReadCorrupt) }
            try await Task.sleep(for: .milliseconds(20))
        }
        let web = preview.view as! WKWebView
        let window = NSWindow(contentRect: web.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func command(_ action: String) async throws {
            let result = try await web.evaluateJavaScript("document.querySelector('td,th').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true})); window.aropytTableCommand('\(action)');")
            #expect(result as? Bool == true)
            try await Task.sleep(for: .milliseconds(200))
        }
        try await command("rowAfter")
        #expect((try await web.evaluateJavaScript("document.querySelector('table').rows.length") as? Int) == 3)
        _ = try await web.evaluateJavaScript("document.execCommand('undo')")
        #expect((try await web.evaluateJavaScript("document.querySelector('table').rows.length") as? Int) == 2)
        _ = try await web.evaluateJavaScript("document.execCommand('redo')")
        #expect((try await web.evaluateJavaScript("document.querySelector('table').rows.length") as? Int) == 3)
        _ = try await web.evaluateJavaScript("document.execCommand('undo')")
        try await command("columnAfter")
        #expect((try await web.evaluateJavaScript("document.querySelector('table').rows[0].cells.length") as? Int) == 3)
        try await command("center")
        #expect(edited.contains(":-:"))
        _ = try await web.evaluateJavaScript("document.querySelector('td').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true})); window.aropytTableCommand('paste', {grid:[['a|b','two\\nlines']]});")
        try await Task.sleep(for: .milliseconds(200))
        #expect(edited.contains("a\\|b"))
        #expect(edited.contains("two<br>lines"))
        try await command("deleteRow")
        #expect((try await web.evaluateJavaScript("document.querySelector('table').rows.length") as? Int) == 1)
        try await command("deleteTable")
        #expect((try await web.evaluateJavaScript("document.querySelectorAll('table').length") as? Int) == 0)
        _ = try await web.evaluateJavaScript("window.aropytTableCommand('insert', {rows: 2, columns: 3})")
        try await Task.sleep(for: .milliseconds(200))
        #expect((try await web.evaluateJavaScript("document.querySelector('table').rows.length") as? Int) == 3)
        #expect(edited.contains("| --- | --- | --- |"))
    }
}
