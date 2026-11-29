import Foundation
import Testing
import WebKit
@testable import MarkdownRenderKit

/// Loads real pages in an offscreen WKWebView with the production template,
/// CSP and scheme handler (spec §3 step 6, §10).
@MainActor
@Suite(.serialized) struct WebPageTests {
    struct Completion: Sendable {
        let highlighted: Int
        let errors: [String]
    }

    final class MessageSink: NSObject, WKScriptMessageHandler {
        var onComplete: ((Completion) -> Void)?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], body["type"] as? String == "renderComplete" else { return }
            onComplete?(Completion(highlighted: body["highlighted"] as? Int ?? -1, errors: body["errors"] as? [String] ?? []))
        }
    }

    struct Loaded {
        let webView: WKWebView
        let result: Completion
        let sink: MessageSink
    }

    struct Timeout: Error {}

    func load(_ markdown: String, fileURL: URL? = nil, timeout: TimeInterval = 20) async throws -> Loaded {
        let document = MarkdownRenderer().render(markdown)
        let html = PageTemplate.page(for: document, title: "Test")
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let roots = fileURL.map { [$0.deletingLastPathComponent()] } ?? []
        configuration.setURLSchemeHandler(AssetSchemeHandler(readableRoots: roots), forURLScheme: PageTemplate.scheme)
        let sink = MessageSink()
        configuration.userContentController.add(sink, name: "proofsheet")
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 1000), configuration: configuration)

        let result: Completion = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            sink.onComplete = { completion in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: completion)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                MainActor.assumeIsolated {
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(throwing: Timeout())
                }
            }
            webView.loadHTMLString(html, baseURL: PageTemplate.baseURL(forDocumentAt: fileURL))
        }
        return Loaded(webView: webView, result: result, sink: sink)
    }

    @Test func plainDocumentSignalsCompletion() async throws {
        let loaded = try await load("# Hello\n\nJust text.")
        #expect(loaded.result.highlighted == 0)
        let text = try await loaded.webView.evaluateJavaScript("document.querySelector('h1').textContent") as? String
        #expect(text == "Hello")
    }

    @Test func shikiHighlightsOffline() async throws {
        let loaded = try await load("```swift\nlet x = 1\n```\n\n```python\ndef f():\n    return 2\n```\n\n```nope\nplain\n```\n")
        #expect(loaded.result.highlighted == 2)
        #expect(loaded.result.errors.isEmpty)
        let colored = try await loaded.webView.evaluateJavaScript(
            "document.querySelectorAll('pre.shiki span[style*=\"--shiki-light\"]').length") as? Int ?? 0
        #expect(colored > 3)
        // Text content is unchanged by highlighting.
        let code = try await loaded.webView.evaluateJavaScript("document.querySelector('.highlight-source-swift pre').textContent") as? String
        #expect(code == "let x = 1")
    }

    @Test func documentCannotRunScript() async throws {
        let loaded = try await load("<script>window.pwned = 1</script>\n<img src=x onerror=\"window.pwned = 2\">\n\n[x](javascript:window.pwned=3)")
        let pwned = try await loaded.webView.evaluateJavaScript("typeof window.pwned") as? String
        #expect(pwned == "undefined")
    }

    @Test func relativeImagesLoadOnlyFromDocumentFolder() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ps-\(UUID().uuidString)", directoryHint: .isDirectory)
        let images = dir.appending(path: "images", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // 1×1 PNG
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=")!
        try png.write(to: images.appending(path: "dot.png"))
        let doc = dir.appending(path: "README.md")

        let loaded = try await load("![inside](images/dot.png)\n\n![outside](../../../../../etc/hosts)\n\n![abs](/etc/hosts)", fileURL: doc)
        try await Task.sleep(for: .milliseconds(300))
        // The image inside the folder loads; the two outside become placeholders.
        let widths = try await loaded.webView.evaluateJavaScript(
            "[...document.images].map(i => i.complete ? i.naturalWidth : -1).join(',')") as? String
        #expect(widths == "1")
        let placeholders = try await loaded.webView.evaluateJavaScript(
            "document.querySelectorAll('.ps-image-placeholder').length") as? Int
        #expect(placeholders == 2)
    }

    @Test func schemeHandlerResolution() {
        let handler = AssetSchemeHandler(readableRoots: [URL(fileURLWithPath: "/tmp/docs")])
        #expect(handler.resolve(URL(string: "mdv-asset://bundle/web/runtime.js")!) != nil)
        #expect(handler.resolve(URL(string: "mdv-asset://bundle/../../../../etc/hosts")!) == nil)
        #expect(handler.resolve(URL(string: "mdv-asset://document/etc/hosts")!) == nil)
        #expect(handler.resolve(URL(string: "mdv-asset://elsewhere/x")!) == nil)
        #expect(handler.resolve(URL(string: "https://bundle/web/runtime.js")!) == nil)
    }
}
