import AppKit
import WebKit

/// Copy as Rich Text (spec §19.11): a rendered fragment as HTML with inline styles (so Mail,
/// Pages, Notes and Slack keep the formatting without a stylesheet), RTF, plain text and the
/// Markdown source. Diagrams and math become PNG images at 2× with alt text; task boxes ☐/☑.
@MainActor
public enum RichTextCopier {
    public struct Clipboard: Sendable, Equatable {
        public var html: String
        public var rtf: Data?
        public var text: String
        public var markdown: String?
    }

    public static func make(fragment: String, mathStyle: String = "", documentURL: URL?, markdown: String?) async -> Clipboard? {
        var article = fragment
        if let folder = documentURL?.deletingLastPathComponent() { article = StandaloneHTML.embeddingImages(in: article, folder: folder) }
        guard let page = try? StandaloneHTML.make(article: article, mathStyle: mathStyle, metadata: ExportMetadata(title: ""), options: .init(lightOnly: true)) else { return nil }
        let host = OffscreenPage(width: 760)
        defer { host.close() }
        guard await host.load(page) else { return nil }
        let height = (try? await host.webView.evaluateJavaScript("document.documentElement.scrollHeight") as? Double) ?? 800
        host.resize(height: min(max(height, 100), 30_000))
        guard let prepared = try? await host.webView.evaluateJavaScript(inlineScript) as? [String: Any] else { return nil }
        let rects = (prepared["rects"] as? [[String: Any]]) ?? []
        var images: [String: [String: Any]] = [:]
        for rect in rects {
            guard let id = rect["id"] as? String, let x = rect["x"] as? Double, let y = rect["y"] as? Double,
                  let w = rect["w"] as? Double, let h = rect["h"] as? Double, w > 1, h > 1 else { continue }
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x: x, y: y, width: w, height: h)
            config.snapshotWidth = NSNumber(value: w * 2) // 2×
            config.afterScreenUpdates = true
            guard let image = try? await host.webView.takeSnapshot(configuration: config),
                  let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else { continue }
            images[id] = ["src": "data:image/png;base64," + png.base64EncodedString(), "w": Int(w.rounded()), "h": Int(h.rounded())]
        }
        guard let finished = try? await host.webView.callAsyncJavaScript(finishScript, arguments: ["images": images], contentWorld: .page) as? [String: Any],
              let html = finished["html"] as? String, let text = finished["text"] as? String else { return nil }
        let document = "<meta charset=\"utf-8\"><div style=\"font-family: -apple-system, Helvetica, Arial, sans-serif; font-size: 14px; color: #1f2328;\">\(html)</div>"
        let rtf = (try? NSAttributedString(data: Data(document.utf8), options: [.documentType: NSAttributedString.DocumentType.html,
                                                                               .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil))
            .flatMap { try? $0.data(from: NSRange(location: 0, length: $0.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) }
        return Clipboard(html: document, rtf: rtf, text: text, markdown: markdown)
    }

    /// Computes each element's styles and keeps, inline, what differs from its parent (inherited
    /// properties) or from the default (box properties); marks diagrams and math for snapshots.
    static let inlineScript = #"""
    (() => {
      const root = document.getElementById('proofsheet-document')
      root.querySelectorAll('a.anchor, .ps-image-placeholder > *').forEach((e) => e.remove())
      let next = 0
      root.querySelectorAll('.ps-mermaid, mjx-container').forEach((e) => { if (!e.parentElement.closest('[data-ps-copy]')) e.dataset.psCopy = String(next++) })
      const inherited = ['font-family', 'font-size', 'font-weight', 'font-style', 'color', 'text-align', 'white-space', 'line-height', 'list-style-type']
      const box = ['background-color', 'border-top', 'border-right', 'border-bottom', 'border-left', 'border-collapse', 'padding', 'margin-top', 'margin-bottom', 'margin-left', 'vertical-align', 'text-decoration-line', 'border-radius']
      const plain = new Set(['none', 'normal', '0px', 'auto', 'baseline', 'rgba(0, 0, 0, 0)', 'transparent', 'separate', '0px none rgb(31, 35, 40)', '0px none rgb(0, 0, 0)'])
      const clone = root.cloneNode(true)
      const sources = [root, ...root.querySelectorAll('*')]
      const targets = [clone, ...clone.querySelectorAll('*')]
      sources.forEach((element, index) => {
        const target = targets[index]
        if (element.closest('svg') || element.parentElement?.closest('[data-ps-copy]')) return
        const style = getComputedStyle(element)
        const parent = element.parentElement ? getComputedStyle(element.parentElement) : null
        let css = ''
        for (const name of inherited) {
          const value = style.getPropertyValue(name)
          if (!parent || parent.getPropertyValue(name) !== value || element === root) css += `${name}: ${value}; `
        }
        for (const name of box) {
          const value = style.getPropertyValue(name)
          if (value && !plain.has(value) && !/^0px none/.test(value)) css += `${name}: ${value}; `
        }
        if (css) target.setAttribute('style', css.trim())
        if (!target.dataset.psCopy) { target.removeAttribute('class'); target.removeAttribute('id') }
      })
      window.__psCopy = clone
      return { rects: [...root.querySelectorAll('[data-ps-copy]')].map((e) => {
        const r = e.getBoundingClientRect()
        return { id: e.dataset.psCopy, x: r.left + scrollX, y: r.top + scrollY, w: r.width, h: r.height }
      }) }
    })()
    """#

    /// Swaps diagrams and math for their images (alt text from the diagram's label or the math's
    /// speech), turns task boxes into ☐/☑, and returns the HTML and the rendered text.
    static let finishScript = #"""
    const clone = window.__psCopy
    const root = document.getElementById('proofsheet-document')
    for (const element of [...clone.querySelectorAll('[data-ps-copy]')]) {
      const image = images[element.dataset.psCopy]
      const original = root.querySelector(`[data-ps-copy="${element.dataset.psCopy}"]`)
      const alt = original?.querySelector('svg')?.getAttribute('aria-label') || original?.getAttribute('aria-label') ||
        original?.querySelector('mjx-assistive-mml')?.textContent?.trim() || 'Diagram'
      if (!image) { element.replaceWith(document.createTextNode(alt)); continue }
      const img = document.createElement('img')
      img.setAttribute('src', image.src)
      img.setAttribute('width', String(image.w))
      img.setAttribute('height', String(image.h))
      img.setAttribute('alt', alt)
      if (element.tagName.toLowerCase() === 'mjx-container' && element.getAttribute('display') !== 'true') img.setAttribute('style', 'vertical-align: middle;')
      element.replaceWith(img)
    }
    for (const box of [...clone.querySelectorAll('input[type=checkbox]')]) box.replaceWith(document.createTextNode(box.checked || box.hasAttribute('checked') ? '☑ ' : '☐ '))
    for (const box of [...root.querySelectorAll('input[type=checkbox]')]) box.replaceWith(document.createTextNode(box.checked || box.hasAttribute('checked') ? '☑ ' : '☐ '))
    for (const element of [...root.querySelectorAll('[data-ps-copy]')]) {
      const alt = element.querySelector('svg')?.getAttribute('aria-label') || element.querySelector('mjx-assistive-mml')?.textContent?.trim() || ''
      element.replaceWith(document.createTextNode(alt))
    }
    return { html: clone.innerHTML, text: root.innerText.replace(/\n{3,}/g, '\n\n').trim() }
    """#
}

/// A light, offscreen web view for one-off rendering (Copy as Rich Text).
@MainActor
final class OffscreenPage: NSObject, WKNavigationDelegate {
    let window: NSWindow
    let webView: WKWebView
    private var continuation: CheckedContinuation<Bool, Never>?

    init(width: CGFloat) {
        let frame = CGRect(x: 0, y: 0, width: width, height: 800)
        window = NSWindow(contentRect: CGRect(x: -20_000, y: 0, width: width, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.appearance = NSAppearance(named: .aqua)
        super.init()
        webView.navigationDelegate = self
        window.contentView = webView
    }

    func load(_ html: String) async -> Bool {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: nil)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.finish(false)
            }
        }
    }

    func resize(height: Double) {
        window.setContentSize(NSSize(width: webView.frame.width, height: height))
        webView.frame = CGRect(x: 0, y: 0, width: webView.frame.width, height: height)
    }

    func close() {
        webView.navigationDelegate = nil
        window.close()
    }

    private func finish(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { finish(true) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        MainActor.assumeIsolated { finish(false) }
    }
}
