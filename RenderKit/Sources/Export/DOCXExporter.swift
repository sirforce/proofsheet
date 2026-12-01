import AppKit
import WebKit

/// Export as Word (spec §19.12): renders offscreen, snapshots diagrams and math as 2× PNG, reads
/// the document's structure from the laid-out page, and writes it with `DOCXWriter`.
@MainActor
public enum DOCXExporter {
    public static func export(page: String, documentURL: URL?, metadata: ExportMetadata, allowRemoteImages: Bool = false) async throws -> Data {
        let rendered = try await HTMLExporter.renderArticle(page: page, documentURL: documentURL, allowRemoteImages: allowRemoteImages)
        var article = rendered.html
        if let folder = documentURL?.deletingLastPathComponent() { article = StandaloneHTML.embeddingImages(in: article, folder: folder) }
        let html = try StandaloneHTML.make(article: article, mathStyle: rendered.mathStyle, metadata: metadata, options: .init(lightOnly: true))
        let host = OffscreenPage(width: 760)
        defer { host.close() }
        guard await host.load(html) else { throw StandaloneHTML.ExportError.renderFailed }
        let height = (try? await host.webView.evaluateJavaScript("document.documentElement.scrollHeight") as? Double) ?? 800
        host.resize(height: min(max(height, 100), 60_000))
        // Diagrams and math: snapshots of their laid-out boxes at 2×.
        let rects = (try? await host.webView.evaluateJavaScript(markScript) as? [[String: Any]]) ?? []
        var snapshots: [String: DOCXImage] = [:]
        for rect in rects {
            guard let id = rect["id"] as? String, let x = rect["x"] as? Double, let y = rect["y"] as? Double,
                  let w = rect["w"] as? Double, let h = rect["h"] as? Double, w > 1, h > 1 else { continue }
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x: x, y: y, width: w, height: h)
            config.snapshotWidth = NSNumber(value: w * 2)
            config.afterScreenUpdates = true
            guard let image = try? await host.webView.takeSnapshot(configuration: config), let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            snapshots[id] = DOCXImage(data: png, mime: "image/png", width: w, height: h, alt: rect["alt"] as? String ?? "")
        }
        guard let json = try? await host.webView.evaluateJavaScript(modelScript) as? [[String: Any]] else { throw StandaloneHTML.ExportError.renderFailed }
        return try DOCXWriter.make(blocks: DOCXModelReader.blocks(json, snapshots: snapshots), metadata: metadata)
    }

    static let markScript = #"""
    (() => {
      const root = document.getElementById('proofsheet-document')
      let next = 0
      return [...root.querySelectorAll('.ps-mermaid, mjx-container')].filter((e) => !e.parentElement.closest('[data-ps-docx]')).map((e) => {
        e.dataset.psDocx = String(next++)
        const r = e.getBoundingClientRect()
        const alt = e.querySelector('svg')?.getAttribute('aria-label') || e.querySelector('mjx-assistive-mml')?.textContent?.trim() || 'Diagram'
        return { id: e.dataset.psDocx, x: r.left + scrollX, y: r.top + scrollY, w: r.width, h: r.height, alt }
      })
    })()
    """#

    /// Walks the page into blocks and runs (see `DOCXBlock`): inline content collects into
    /// paragraphs; block elements map to headings, lists, tables, code, quotes, alerts and images.
    static let modelScript = #"""
    (() => {
      const root = document.getElementById('proofsheet-document')
      const blockTags = new Set(['P', 'DIV', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'UL', 'OL', 'PRE', 'BLOCKQUOTE', 'TABLE', 'HR', 'SECTION', 'DETAILS', 'DL', 'FIGURE'])
      const blockSelector = 'p, div, h1, h2, h3, h4, h5, h6, ul, ol, pre, blockquote, table, hr, section, details, dl'
      // Custom wrappers (GitHub's markdown-accessiblity-table) count as blocks when they hold blocks.
      const isBlock = (node) => node.nodeType === 1 && (blockTags.has(node.tagName) || node.dataset.psDocx && node.matches('.ps-mermaid') ||
        node.matches('mjx-container[display="true"]') || (!node.dataset.psDocx && node.querySelector(blockSelector) !== null))
      const imageRun = (img) => ({ img: { src: img.getAttribute('src') || '', alt: img.getAttribute('alt') || '', w: img.width || img.naturalWidth, h: img.height || img.naturalHeight } })
      function inline(node, marks, out) {
        for (const child of node.childNodes) {
          if (child.nodeType === 3) { if (child.data) out.push({ text: child.data.replace(/\s+/g, ' '), ...marks }); continue }
          if (child.nodeType !== 1) continue
          if (child.dataset.psDocx) { out.push({ img: { ref: child.dataset.psDocx } }); continue }
          switch (child.tagName.toLowerCase()) {
            case 'strong': case 'b': inline(child, { ...marks, b: true }, out); break
            case 'em': case 'i': inline(child, { ...marks, i: true }, out); break
            case 'del': case 's': case 'strike': inline(child, { ...marks, s: true }, out); break
            case 'code': case 'kbd': case 'samp': out.push({ text: child.textContent, ...marks, code: true }); break
            case 'a': {
              const href = child.getAttribute('href')
              inline(child, href ? { ...marks, href } : marks, out)
              break
            }
            case 'br': out.push({ br: true }); break
            case 'img': out.push(imageRun(child)); break
            case 'input': out.push({ text: child.checked || child.hasAttribute('checked') ? '☑ ' : '☐ ', ...marks }); break
            case 'sup': inline(child, { ...marks, sup: true }, out); break
            case 'sub': inline(child, { ...marks, sub: true }, out); break
            case 'svg': case 'script': case 'style': break
            default: inline(child, marks, out)
          }
        }
        return out
      }
      function trim(runs) {
        while (runs.length && runs[0].text !== undefined && !runs[0].text.trim()) runs.shift()
        if (runs.length && runs[0].text) runs[0] = { ...runs[0], text: runs[0].text.replace(/^\s+/, '') }
        while (runs.length && runs[runs.length - 1].text !== undefined && !runs[runs.length - 1].text.trim()) runs.pop()
        if (runs.length && runs[runs.length - 1].text) runs[runs.length - 1] = { ...runs[runs.length - 1], text: runs[runs.length - 1].text.replace(/\s+$/, '') }
        return runs
      }
      function flow(container) {
        const blocks = []
        let pending = []
        const flush = () => { const runs = trim(pending); if (runs.length) blocks.push({ t: 'p', runs }); pending = [] }
        for (const child of container.childNodes) {
          if (!isBlock(child)) { inline({ childNodes: [child] }, {}, pending); continue }
          flush()
          blocks.push(...block(child))
        }
        flush()
        return blocks
      }
      function block(element) {
        if (element.dataset.psDocx) return [{ t: 'img', ref: element.dataset.psDocx }]
        const tag = element.tagName
        if (/^H[1-6]$/.test(tag)) return [{ t: 'h', level: Number(tag[1]), id: element.parentElement.querySelector('a.anchor')?.id || element.id || '', runs: trim(inline(element, {}, [])) }]
        if (tag === 'P') {
          const only = element.children.length === 1 && element.firstElementChild.tagName === 'IMG' && !element.textContent.trim()
          if (only) return [{ t: 'img', ...imageRun(element.firstElementChild).img }]
          return [{ t: 'p', runs: trim(inline(element, {}, [])) }]
        }
        if (tag === 'PRE') return [{ t: 'code', text: element.textContent }]
        if (tag === 'UL' || tag === 'OL') {
          return [{ t: 'list', ordered: tag === 'OL', start: Number(element.getAttribute('start') || 1),
                    items: [...element.children].filter((li) => li.tagName === 'LI').map((li) => flow(li)) }]
        }
        if (tag === 'BLOCKQUOTE') return [{ t: 'quote', blocks: flow(element) }]
        if (element.matches('table.front-matter')) return []
        if (tag === 'TABLE') {
          const rows = [...element.querySelectorAll('tr')].map((tr) => ({
            header: tr.parentElement.tagName === 'THEAD' || [...tr.children].every((c) => c.tagName === 'TH'),
            cells: [...tr.children].map((cell) => ({ runs: trim(inline(cell, {}, [])), align: cell.getAttribute('align') || cell.style.textAlign || null })),
          }))
          return [{ t: 'table', rows }]
        }
        if (tag === 'HR') return [{ t: 'hr' }]
        if (element.matches('.markdown-alert')) {
          const title = element.querySelector('.markdown-alert-title')
          const kind = [...element.classList].find((c) => c.startsWith('markdown-alert-') && c !== 'markdown-alert-title')?.slice(15) || 'note'
          const rest = document.createElement('div')
          for (const child of element.childNodes) if (child !== title) rest.append(child.cloneNode(true))
          return [{ t: 'alert', kind, title: title?.textContent.trim() || '', blocks: flow(rest) }]
        }
        if (element.matches('.markdown-heading')) return flow(element).filter((b) => b.t === 'h')
        if (element.matches('section.footnotes')) return [{ t: 'hr' }, ...flow(element)]
        return flow(element)
      }
      return flow(root)
    })()
    """#
}
