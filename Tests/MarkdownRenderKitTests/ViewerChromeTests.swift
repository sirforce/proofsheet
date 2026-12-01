import AppKit
import Foundation
import Testing
import WebKit
@testable import MarkdownRenderKit

/// Viewer UI drawn by the runtime (spec §21.5): Copy buttons on code blocks and heading links,
/// never part of exports.
@MainActor
@Suite(.serialized) struct ViewerChromeTests {
    @Test func codeBlocksGetACopyButtonThatCopiesTheCodeExactly() async throws {
        let markdown = "# Title\n\n```swift\nlet a = 1\nprint(a)\n```\n\n    indented code\n\nText.\n"
        let page = PageTemplate.page(for: MarkdownRenderer(options: .init(profile: .fileView)).render(markdown), title: "")
        let (renderer, window) = HTMLExporter.makeRenderer(documentURL: nil, allowRemoteImages: false)
        defer {
            renderer.tearDown()
            window.close()
        }
        var copied: [String] = []
        renderer.copyText = { copied.append($0) }
        renderer.load(page: page, documentURL: nil)
        #expect(await renderer.waitForRenderComplete(timeout: .seconds(20)) != nil)
        let buttons = try await renderer.webView.callAsyncJavaScript(
            "return [...document.querySelectorAll('.ps-copy')].map((b) => b.getAttribute('aria-label') + '|' + b.tagName)",
            arguments: [:], contentWorld: .page) as? [String]
        #expect(buttons == ["Copy code|BUTTON", "Copy code|BUTTON"])
        for index in 0..<2 {
            _ = try await renderer.webView.callAsyncJavaScript("document.querySelectorAll('.ps-copy')[\(index)].click()", arguments: [:], contentWorld: .page)
        }
        let deadline = Date().addingTimeInterval(5)
        while copied.count < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(copied == ["let a = 1\nprint(a)", "indented code"])

        let exported = try #require(await renderer.exportDocument())
        #expect(!exported.html.contains("ps-copy"), "exports leave the buttons out")
        #expect(exported.html.contains("print"))
    }

    @Test func headingLinkIconAndContextMenuReportTheAnchor() async throws {
        let page = PageTemplate.page(for: MarkdownRenderer(options: .init(profile: .fileView)).render("# Getting Started\n\nText.\n"), title: "")
        let (renderer, window) = HTMLExporter.makeRenderer(documentURL: nil, allowRemoteImages: false)
        defer {
            renderer.tearDown()
            window.close()
        }
        var clicked: [String] = []
        renderer.onHeadingLink = { anchor, _ in clicked.append(anchor) }
        renderer.load(page: page, documentURL: nil)
        #expect(await renderer.waitForRenderComplete(timeout: .seconds(20)) != nil)
        _ = try await renderer.webView.callAsyncJavaScript("document.querySelector('.markdown-heading > a.anchor').click()", arguments: [:], contentWorld: .page)
        _ = try await renderer.webView.callAsyncJavaScript(
            "document.querySelector('h1').dispatchEvent(new MouseEvent('contextmenu', { bubbles: true }))", arguments: [:], contentWorld: .page)
        let deadline = Date().addingTimeInterval(5)
        while (clicked.isEmpty || renderer.contextHeading == nil), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(clicked == ["getting-started"])
        #expect(renderer.contextHeading == "getting-started")
    }

    @Test func taskBoxesTakeClicksOnlyInEditMode() async throws {
        let markdown = "# Tasks\n\nIntro.\n\n- [ ] one\n- [x] two\n  - [ ] nested\n"
        let rendered = MarkdownRenderer(options: .init(profile: .fileView)).render(markdown)
        let page = PageTemplate.page(for: rendered, title: "")
        let (renderer, window) = HTMLExporter.makeRenderer(documentURL: nil, allowRemoteImages: false)
        defer {
            renderer.tearDown()
            window.close()
        }
        var toggles: [String] = []
        renderer.onToggleTask = { line, checked in toggles.append("\(line):\(checked)") }
        renderer.load(page: page, documentURL: nil)
        #expect(await renderer.waitForRenderComplete(timeout: .seconds(20)) != nil)
        let click = "for (const box of document.querySelectorAll('input.task-list-item-checkbox')) box.click(); return [...document.querySelectorAll('input.task-list-item-checkbox')].map((b) => b.disabled + '/' + b.checked).join(',')"
        let viewing = try await renderer.webView.callAsyncJavaScript(click, arguments: [:], contentWorld: .page) as? String
        #expect(viewing == "true/false,true/true,true/false", "read-only outside Edit mode")
        #expect(await renderer.setSourceMap(rendered.blockLines, lineCount: 7, details: rendered.blockDetails))
        let editing = try await renderer.webView.callAsyncJavaScript(click, arguments: [:], contentWorld: .page) as? String
        #expect(editing == "false/false,false/true,false/false", "clicks don't change the box; the source does")
        let deadline = Date().addingTimeInterval(5)
        while toggles.count < 3, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(toggles == ["5:false", "6:true", "7:false"])
    }
}
