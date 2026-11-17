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
        #expect(!edited.contains("\u{200B}"))
    }

    @Test func excelClipboardPrefersCellsOverImageRepresentations() async throws {
        let board = NSPasteboard(name: .init(UUID().uuidString))
        board.setString("A\tB\n1\t2", forType: .string)
        board.setString("<table><tr><td>A</td><td>B</td></tr></table>", forType: .html)
        board.setData(Data([0]), forType: .png)
        #expect(!MainViewController().pasteImage(from: board))
        let preview = PreviewViewController()
        var imageRequested = false
        preview.onPasteImageRequested = { imageRequested = true }
        preview.load(markdown: "Paste here")
        let deadline = ContinuousClock.now + .seconds(10)
        while preview.renderState != .ready, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let web = preview.view as! WKWebView
        let window = NSWindow(contentRect: web.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = web; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        _ = try await web.evaluateJavaScript("""
            const data = new DataTransfer();
            data.setData('text/plain', 'A\\tB\\n1\\t2');
            data.setData('text/html', '<table><tr><td>A</td><td>B</td></tr></table>');
            data.items.add(new File(['png'], 'cells.png', {type:'image/png'}));
            document.getElementById('content').dispatchEvent(new ClipboardEvent('paste', {clipboardData:data, bubbles:true, cancelable:true}));
            """)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!imageRequested)
        #expect((try await web.evaluateJavaScript("document.querySelectorAll('table').length") as? Int) == 1)
        _ = try await web.evaluateJavaScript("""
            const empty = document.querySelector('td'); empty.innerHTML = '<br>';
            document.getElementById('content').focus();
            const range = document.createRange(); range.selectNodeContents(empty); range.collapse(true);
            getSelection().removeAllRanges(); getSelection().addRange(range);
            const cells = new DataTransfer(); cells.setData('text/plain', 'new\\tvalues');
            empty.dispatchEvent(new ClipboardEvent('paste', {clipboardData:cells, bubbles:true, cancelable:true}));
            """)
        try await Task.sleep(for: .milliseconds(300))
        #expect((try await web.evaluateJavaScript("document.querySelectorAll('table').length") as? Int) == 1)
        #expect((try await web.evaluateJavaScript("document.querySelector('td').textContent") as? String) == "new")
    }
}
