import AppKit
import WebKit
import UniformTypeIdentifiers

enum DocumentExportFormat: String {
    case pdf, html

    var contentType: UTType { self == .pdf ? .pdf : .html }

    func suggestedURL(for documentURL: URL?, title: String) -> URL {
        if let documentURL {
            return documentURL.deletingPathExtension().appendingPathExtension(rawValue)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(title).appendingPathExtension(rawValue)
    }
}

/// Each export owns its renderer, so it cannot move the editor's caret or viewport.
@MainActor
final class DocumentExporter {
    private let preview = PreviewViewController()

    func renderHTML(markdown: String, documentURL: URL?, title: String) async throws -> String {
        try Task.checkCancellation()
        preview.isExportRendering = true
        let webView = preview.view as! WKWebView
        webView.frame.size = NSSize(width: 794, height: 1123)
        preview.load(markdown: markdown, documentURL: documentURL)
        let deadline = ContinuousClock.now + .seconds(120)
        while preview.renderState != .ready {
            try Task.checkCancellation()
            if let error = preview.lastNavigationErrorDescription { throw failure(error) }
            guard ContinuousClock.now < deadline else {
                throw failure(L10n.tr("export.timeout", "The document took too long to render. Please try again."))
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await webView.callAsyncJavaScript("""
            await Promise.race([
                window.aropytPrepareExport(),
                new Promise((_, reject) => setTimeout(() => reject(new Error(timeoutMessage)), 60000))
            ]);
            """, arguments: ["timeoutMessage": L10n.tr("export.timeout", "The document took too long to render. Please try again.")], in: nil, contentWorld: .page)

        let sources = try await webView.evaluateJavaScript(
            "Array.from(document.querySelectorAll('#content img[src]'), image => image.src)"
        ) as? [String] ?? []
        var images: [String: String] = [:]
        for source in Set(sources) {
            guard let url = URL(string: source),
                  url.scheme == "aropyt-document" || url.isFileURL else { continue }
            let fileURL = url.isFileURL ? url : URL(fileURLWithPath: url.path)
            guard let type = UTType(filenameExtension: fileURL.pathExtension), type.conforms(to: .image),
                  let mime = type.preferredMIMEType else { throw failure("Unsupported image: \(fileURL.lastPathComponent)") }
            let data = try Data(contentsOf: fileURL)
            images[source] = "data:\(mime);base64,\(data.base64EncodedString())"
        }

        let styles = try Self.embeddedStyles()
        try Task.checkCancellation()
        guard let html = try await webView.callAsyncJavaScript("""
            const article = document.getElementById('content').cloneNode(true);
            article.querySelectorAll('img').forEach(image => {
                if (images[image.src]) image.src = images[image.src];
                image.removeAttribute('srcset');
                image.removeAttribute('loading');
            });
            article.querySelectorAll('script,iframe,object,embed,.aropyt-mermaid-toolbar').forEach(node => node.remove());
            [article, ...article.querySelectorAll('*')].forEach(node => {
                Array.from(node.attributes).forEach(attribute => {
                    if (/^(on|data-aropyt|data-mermaid)/i.test(attribute.name)
                        || ['contenteditable', 'tabindex', 'spellcheck'].includes(attribute.name)) {
                        node.removeAttribute(attribute.name);
                    }
                });
            });
            const result = document.implementation.createHTMLDocument(title);
            result.documentElement.lang = document.documentElement.lang;
            const charset = result.createElement('meta'); charset.setAttribute('charset', 'utf-8');
            result.head.prepend(charset);
            const viewport = result.createElement('meta');
            viewport.name = 'viewport'; viewport.content = 'width=device-width, initial-scale=1';
            result.head.append(viewport);
            const style = result.createElement('style');
            style.textContent = styles + '\\n' + Array.from(document.head.querySelectorAll('style'), s => s.textContent).join('\\n') + '\\n' + exportStyles;
            // Force a light palette in CSS only; never rewrite the document's text.
            style.textContent = style.textContent
                .replaceAll('(prefers-color-scheme: dark)', '(prefers-color-scheme: no-preference)')
                .replaceAll('(prefers-color-scheme: light)', 'all');
            result.head.append(style);
            result.body.append(article);
            return '<!DOCTYPE html>\\n' + result.documentElement.outerHTML;
            """, arguments: ["images": images, "styles": styles, "title": title,
                               "exportStyles": Self.exportStyles], in: nil, contentWorld: .page) as? String else {
            throw failure("Could not create HTML")
        }
        return html
    }

    func write(markdown: String, documentURL: URL?, title: String,
               format: DocumentExportFormat, to destination: URL) async throws {
        let html = try await renderHTML(markdown: markdown, documentURL: documentURL, title: title)
        try Task.checkCancellation()
        if format == .html {
            try Data(html.utf8).write(to: destination, options: .atomic)
            return
        }
        let webView = preview.view as! WKWebView
        let renderWindow = NSWindow(contentRect: webView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        renderWindow.isReleasedWhenClosed = false
        renderWindow.isExcludedFromWindowsMenu = true
        renderWindow.contentView = webView
        defer { renderWindow.close() }
        // Replace the live rendering document with the exact standalone export.
        _ = try await webView.callAsyncJavaScript("""
            document.open(); document.write(html); document.close();
            await Promise.race([
                Promise.all([document.fonts.ready, ...Array.from(document.images, image => image.decode())]),
                new Promise((_, reject) => setTimeout(() => reject(new Error(timeoutMessage)), 60000))
            ]);
            """, arguments: ["html": html, "timeoutMessage": L10n.tr("export.timeout", "The document took too long to render. Please try again.")], in: nil, contentWorld: .page)

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        try Task.checkCancellation()
        defer { try? FileManager.default.removeItem(at: temporary) }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.paperSize = NSSize(width: 595.28, height: 841.89)
        info.orientation = .portrait
        info.scalingFactor = 1
        info.topMargin = 36; info.bottomMargin = 36
        info.leftMargin = 36; info.rightMargin = 36
        info.isVerticallyCentered = false
        info.isHorizontallyCentered = false
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.allPages] = true
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = temporary
        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.canSpawnSeparateThread = true
        let printJob = ExportPrintJob()
        guard await printJob.run(operation, window: renderWindow) else {
            throw failure(L10n.tr("export.pdf_failed", "Could not generate PDF."))
        }
        try Task.checkCancellation()
        try Data(contentsOf: temporary).write(to: destination, options: .atomic)
    }

    private static func embeddedStyles() throws -> String {
        let directory = AppResources.resourceDirectory
        var styles = try ["github-markdown.css", "github.min.css", "katex.min.css"].map {
            try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8)
        }.joined(separator: "\n")
        let pattern = try NSRegularExpression(pattern: #"url\(([^)]+\.woff2)\)"#)
        for match in pattern.matches(in: styles, range: NSRange(styles.startIndex..., in: styles)).reversed() {
            guard let pathRange = Range(match.range(at: 1), in: styles),
                  let fullRange = Range(match.range, in: styles) else { continue }
            let path = String(styles[pathRange]).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let nested = directory.appendingPathComponent(path)
            let url = FileManager.default.fileExists(atPath: nested.path) ? nested
                : directory.appendingPathComponent(nested.lastPathComponent)
            let data = try Data(contentsOf: url)
            styles.replaceSubrange(fullRange, with: "url(data:font/woff2;base64,\(data.base64EncodedString()))")
        }
        return styles
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "AropytEditor.Export", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static let exportStyles = """
        :root { color-scheme: light; }
        body { background: white !important; color: #1f2328 !important; }
        .aropyt-mermaid { overflow: visible !important; }
        .markdown-body .aropyt-mermaid svg { position: static; max-width: 100%; height: auto; }
        @page { size: A4; margin: 12.7mm; }
        @media print {
            body { padding: 0; }
            .markdown-body { max-width: none; font-size: 11pt; }
            h1, h2, h3, h4 { break-after: avoid; }
            p { orphans: 3; widows: 3; }
            img, svg, tr { break-inside: avoid; }
            img, .aropyt-mermaid svg { max-height: 240mm; object-fit: contain; }
            table { display: table !important; width: 100%; table-layout: fixed; }
            th, td { overflow-wrap: anywhere; }
            thead { display: table-header-group; }
            .markdown-body pre.aropyt-code-block { display: block; overflow: visible; }
            .aropyt-code-line-numbers { display: none; }
            .markdown-body pre code {
                white-space: pre-wrap !important;
                min-width: 0 !important;
                overflow-wrap: anywhere;
            }
        }
        """
}

@MainActor
private final class ExportPrintJob: NSObject {
    private var completion: CheckedContinuation<Bool, Never>?

    func run(_ operation: NSPrintOperation, window: NSWindow) async -> Bool {
        await withCheckedContinuation { continuation in
            completion = continuation
            operation.runModal(for: window, delegate: self,
                               didRun: #selector(didRun(_:success:context:)), contextInfo: nil)
        }
    }

    @objc private func didRun(_ operation: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        completion?.resume(returning: success)
        completion = nil
    }
}
