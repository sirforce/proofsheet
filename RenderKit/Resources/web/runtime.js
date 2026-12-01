// Proofsheet page runtime. Loaded as a module from mdv-asset://bundle/web/runtime.js.
// Enhances the sanitized document (syntax highlighting now; Mermaid and math in
// phase 4) and then tells Swift it is done via the `proofsheet` message handler.
// Document HTML never contains script; this file is the only code on the page.

const ASSETS = 'mdv-asset://bundle/'
const handler = window.webkit?.messageHandlers?.proofsheet
const post = (message) => { try { handler?.postMessage(message) } catch (_) { /* host gone */ } }
const features = new Set((document.body.dataset.features || '').split(' ').filter(Boolean))

// Anything the page tries to load that the content security policy blocks is reported
// (images blocked by the remote-images setting are expected; anything else is a bug).
document.addEventListener('securitypolicyviolation', (event) => {
  post({ type: 'cspViolation', directive: event.effectiveDirective, uri: event.blockedURI })
})

/** Client-side highlighting with Shiki, GitHub light/dark themes, JS regex engine (no WASM). */
async function highlightCode() {
  const blocks = [...document.querySelectorAll('.markdown-body div.highlight > pre')]
    .filter((pre) => !pre.parentElement.classList.contains('highlight-source-mermaid'))
  if (blocks.length === 0) return 0

  const [shiki, { default: scopes }] = await Promise.all([
    import(ASSETS + 'vendor/shiki/shiki.js'),
    import(ASSETS + 'vendor/linguist/shiki-scopes.js'),
  ])
  const [light, dark] = await Promise.all([shiki.themes.light(), shiki.themes.dark()])
  const highlighter = await shiki.createHighlighterCore({
    themes: [light.default, dark.default],
    langs: [],
    engine: shiki.createJavaScriptRegexEngine(),
  })
  const themes = { light: light.default.name, dark: dark.default.name }

  let count = 0
  for (const pre of blocks) {
    const cls = [...pre.parentElement.classList].find((c) => c.startsWith('highlight-'))
    const lang = cls && scopes[cls.slice('highlight-'.length)]
    if (!lang) continue
    try {
      if (!highlighter.getLoadedLanguages().includes(lang)) {
        const loader = shiki.bundledLanguages[lang]
        if (!loader) continue
        await highlighter.loadLanguage(loader)
      }
      const { tokens } = highlighter.codeToTokens(pre.textContent, { lang, themes, defaultColor: false })
      const fragment = document.createDocumentFragment()
      tokens.forEach((line, index) => {
        if (index > 0) fragment.append('\n')
        for (const token of line) {
          const span = document.createElement('span')
          span.textContent = token.content
          for (const [key, value] of Object.entries(token.htmlStyle ?? {})) span.style.setProperty(key, value)
          fragment.append(span)
        }
      })
      pre.replaceChildren(fragment)
      pre.classList.add('shiki')
      count += 1
    } catch (error) {
      post({ type: 'log', level: 'error', message: `highlight ${lang}: ${error}` })
    }
  }
  return count
}

/** #anchor links scroll in place (ids carry GitHub's user-content- prefix); others go to the host. */
function wireLinks() {
  document.addEventListener('click', (event) => {
    const link = event.target.closest?.('a[href]')
    if (!link || event.defaultPrevented || event.button !== 0) return
    const href = link.getAttribute('href')
    event.preventDefault()
    if (link.matches('.markdown-heading > a.anchor')) {
      const rect = link.getBoundingClientRect()
      post({ type: 'headingLink', anchor: href.slice(1), x: rect.left, y: rect.bottom })
      return
    }
    if (href.startsWith('#')) {
      const id = decodeURIComponent(href.slice(1))
      const target = document.getElementById('user-content-' + id) || document.getElementById(id) ||
        document.getElementsByName('user-content-' + id)[0]
      if (target) {
        // Back returns here (spec §20.5).
        post({ type: 'anchorJump', line: sourceMap.length ? sourceLineAtTop() : null })
        const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches
        target.scrollIntoView({ behavior: reduceMotion ? 'auto' : 'smooth', block: 'start' })
      }
      return
    }
    post({ type: 'link', href: link.href, modifiers: { command: event.metaKey, option: event.altKey, shift: event.shiftKey } })
  })
}

/** Copy buttons on code blocks (spec §21.5), as on github.com: top right, shown on hover or
 * keyboard focus, copying the code exactly. Viewer UI only: exports and print leave them out. */
const COPY_ICON = '<svg aria-hidden="true" viewBox="0 0 16 16" width="16" height="16"><path fill="currentColor" d="M0 6.75C0 5.784.784 5 1.75 5h1.5a.75.75 0 0 1 0 1.5h-1.5a.25.25 0 0 0-.25.25v7.5c0 .138.112.25.25.25h7.5a.25.25 0 0 0 .25-.25v-1.5a.75.75 0 0 1 1.5 0v1.5A1.75 1.75 0 0 1 9.25 16h-7.5A1.75 1.75 0 0 1 0 14.25Z"></path><path fill="currentColor" d="M5 1.75C5 .784 5.784 0 6.75 0h7.5C15.216 0 16 .784 16 1.75v7.5A1.75 1.75 0 0 1 14.25 11h-7.5A1.75 1.75 0 0 1 5 9.25Zm1.75-.25a.25.25 0 0 0-.25.25v7.5c0 .138.112.25.25.25h7.5a.25.25 0 0 0 .25-.25v-7.5a.25.25 0 0 0-.25-.25Z"></path></svg>'
const CHECK_ICON = '<svg aria-hidden="true" viewBox="0 0 16 16" width="16" height="16"><path fill="currentColor" d="M13.78 4.22a.75.75 0 0 1 0 1.06l-7.25 7.25a.75.75 0 0 1-1.06 0L2.22 9.28a.751.751 0 0 1 .018-1.042.751.751 0 0 1 1.042-.018L6 10.94l6.72-6.72a.75.75 0 0 1 1.06 0Z"></path></svg>'

function addCopyButtons() {
  let count = 0
  for (const pre of document.querySelectorAll('#proofsheet-document pre')) {
    if (pre.closest('.ps-mermaid, mjx-container') || pre.parentElement.classList.contains('highlight-source-mermaid')) continue
    const host = pre.parentElement.classList.contains('highlight') ? pre.parentElement : pre
    if (host.querySelector(':scope > .ps-copy')) continue
    host.classList.add('ps-copy-host')
    const button = document.createElement('button')
    button.type = 'button'
    button.className = 'ps-copy'
    button.setAttribute('aria-label', 'Copy code')
    button.title = 'Copy'
    button.innerHTML = COPY_ICON
    button.addEventListener('click', (event) => {
      event.preventDefault()
      event.stopPropagation()
      // The code as written: the block's text without the button, less the final newline.
      const code = pre.cloneNode(true)
      code.querySelector('.ps-copy')?.remove()
      post({ type: 'copyText', text: code.textContent.replace(/\n$/, '') })
      button.innerHTML = CHECK_ICON
      button.classList.add('ps-copied')
      setTimeout(() => { button.innerHTML = COPY_ICON; button.classList.remove('ps-copied') }, 1500)
    })
    host.append(button)
    count++
  }
  return count
}

/** The heading (its anchor, without the user-content- prefix) at an element, if any. */
function headingAnchorAt(element) {
  const wrapper = element?.closest?.('.markdown-heading')
  return wrapper?.querySelector('a.anchor')?.getAttribute('href')?.slice(1) ?? null
}

/** Copy Link to Heading (spec §21.5): the host builds the heading items of the context menu
 * from the heading under the pointer; the heading's link icon opens the same items. */
function wireHeadingLinks() {
  document.addEventListener('contextmenu', (event) => {
    post({ type: 'contextHeading', anchor: headingAnchorAt(event.target) })
  }, true)
}

/** Exports put the original image back (spec §19.10: remote images stay remote <img> tags). */
function keepOriginal(replacement, img) {
  replacement.dataset.originalSrc = img.getAttribute('src') || ''
  replacement.dataset.originalAlt = img.getAttribute('alt') || ''
  for (const name of ['width', 'height', 'class']) {
    if (img.hasAttribute(name)) replacement.dataset['original' + name[0].toUpperCase() + name.slice(1)] = img.getAttribute(name)
  }
}

/** GitHub-only emoji that can't load (remote images off) become a labeled chip, not a broken image. */
function emojiChip(img) {
  const chip = document.createElement('span')
  chip.className = 'ps-emoji-chip'
  keepOriginal(chip, img)
  chip.textContent = img.getAttribute('alt') || ''
  chip.title = 'GitHub emoji — shown as an image on github.com. Allow remote images to load it.'
  img.replaceWith(chip)
}

/** Unloadable images (sandbox, remote images off, missing file) become a quiet placeholder with the alt text. */
function placeholder(img) {
  if (img.dataset.placeholder) return
  img.dataset.placeholder = '1'
  if (img.classList.contains('emoji')) { emojiChip(img); return }
  post({ type: 'log', message: `image placeholder: ${img.getAttribute('src') || '(no src)'}` })
  const box = document.createElement('span')
  box.className = 'ps-image-placeholder'
  keepOriginal(box, img)
  box.setAttribute('role', 'img')
  const alt = img.getAttribute('alt') || ''
  box.setAttribute('aria-label', alt || 'Image')
  box.textContent = alt || 'Image'
  box.title = img.currentSrc || img.getAttribute('src') || ''
  img.replaceWith(box)
}

function wireImages() {
  const scan = () => {
    for (const img of [...document.images]) {
      if (!img.getAttribute('src') || (img.complete && img.naturalWidth === 0)) placeholder(img)
    }
  }
  for (const img of document.images) img.addEventListener('error', () => placeholder(img), { once: true })
  // Images blocked by the content security policy (remote images off) may not fire 'error'.
  document.addEventListener('securitypolicyviolation', (event) => {
    for (const img of [...document.images]) if (img.src === event.blockedURI) placeholder(img)
  })
  window.addEventListener('load', scan, { once: true })
  scan()
}

// ---------------------------------------------------------------------------
// Mermaid (spec §5): diagrams in document order, strict security, light/dark theme,
// per-diagram timeout, inline error box + original source on failure.

const MERMAID_TIMEOUT = 5000
let mermaidModule = null
let mermaidRun = 0

function withTimeout(promise, ms, label) {
  let timer
  return Promise.race([
    promise.finally(() => clearTimeout(timer)),
    new Promise((_, reject) => { timer = setTimeout(() => reject(new Error(`${label} timed out after ${ms / 1000} s`)), ms) }),
  ])
}

function mermaidSources() {
  return [...document.querySelectorAll('.markdown-body div.highlight-source-mermaid')]
}

function diagramLabel(svg, source) {
  const title = svg.querySelector('title')?.textContent?.trim()
  const desc = svg.querySelector('desc')?.textContent?.trim()
  if (title) return desc ? `${title}. ${desc}` : title
  const type = (source.trim().split(/\s/)[0] || 'diagram').replace(/-beta$/, '')
  const names = { graph: 'flowchart', flowchart: 'flowchart', sequenceDiagram: 'sequence', classDiagram: 'class', stateDiagram: 'state', 'stateDiagram-v2': 'state',
    erDiagram: 'entity relationship', gantt: 'Gantt', pie: 'pie chart', journey: 'user journey', gitGraph: 'Git graph', mindmap: 'mind map',
    timeline: 'timeline', quadrantChart: 'quadrant chart', sankey: 'Sankey', xychart: 'XY chart', block: 'block', architecture: 'architecture', kanban: 'Kanban' }
  return `Mermaid ${names[type] ?? type} diagram`
}

async function renderMermaid() {
  const blocks = mermaidSources()
  if (blocks.length === 0) return { rendered: 0, failed: 0 }
  mermaidModule ??= (await import(ASSETS + 'vendor/mermaid/mermaid.esm.min.mjs')).default
  const mermaid = mermaidModule
  const dark = matchMedia('(prefers-color-scheme: dark)').matches
  mermaid.initialize({
    startOnLoad: false,
    securityLevel: 'strict',
    theme: dark ? 'dark' : 'default',
    fontFamily: '-apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif',
    flowchart: { htmlLabels: true },
    suppressErrorRendering: true,
  })
  const run = ++mermaidRun
  let rendered = 0
  let failed = 0
  for (const [index, block] of blocks.entries()) {
    const source = block.dataset.mermaidSource ?? block.querySelector('pre').textContent
    block.dataset.mermaidSource = source
    let figure = block.nextElementSibling
    if (!figure?.classList.contains('ps-mermaid')) {
      figure = document.createElement('div')
      figure.className = 'ps-mermaid'
      block.after(figure)
    }
    try {
      const { svg } = await withTimeout(mermaid.render(`ps-mermaid-${run}-${index}`, source), MERMAID_TIMEOUT, 'Diagram')
      if (run !== mermaidRun) return { rendered, failed } // superseded by an appearance change
      figure.innerHTML = svg // Mermaid output, sanitized by Mermaid (securityLevel: strict)
      const element = figure.querySelector('svg')
      element?.setAttribute('role', 'img')
      element?.setAttribute('aria-label', diagramLabel(element, source))
      figure.classList.remove('ps-mermaid-error')
      block.hidden = true
      rendered += 1
    } catch (error) {
      document.getElementById(`ps-mermaid-${run}-${index}`)?.remove()
      document.getElementById(`dps-mermaid-${run}-${index}`)?.remove()
      const box = document.createElement('div')
      box.className = 'ps-mermaid-error-box'
      box.setAttribute('role', 'note')
      const title = document.createElement('strong')
      title.textContent = 'Unable to render Mermaid diagram'
      const detail = document.createElement('pre')
      detail.textContent = String(error?.message ?? error).trim()
      box.append(title, detail)
      figure.replaceChildren(box)
      figure.classList.add('ps-mermaid-error')
      block.hidden = false // show the original source below the error
      figure.after(block)
      failed += 1
    }
  }
  return { rendered, failed }
}

// ---------------------------------------------------------------------------
// Math (spec §4): MathJax 4, TeX → SVG, assistive MathML for VoiceOver; no menu,
// no speech worker, no network (fonts come from the bundle).

let mathJaxReady = null

function loadMathJax() {
  mathJaxReady ??= new Promise((resolve, reject) => {
    window.MathJax = {
      loader: {
        paths: { mathjax: ASSETS + 'vendor/mathjax', fonts: ASSETS + 'vendor/mathjax-fonts' },
        // Load only what's needed: the combined tex-svg component also starts the speech
        // engine in a blob: Worker, which the CSP (rightly) blocks and MathJax then waits on.
        load: ['input/tex', 'output/svg', 'a11y/assistive-mml'],
      },
      startup: {
        typeset: false,
        ready() {
          MathJax.startup.defaultReady()
          MathJax.startup.promise.then(() => {
            // tex2svg doesn't add MathJax's SVG stylesheet the way typeset() would; without it
            // fraction bars and radicals are mispositioned.
            document.head.append(MathJax.svgStylesheet())
            resolve()
          }, reject)
        },
      },
      tex: {
        packages: { '[-]': ['html', 'require'] }, // no \class/\style/\cssId, no runtime extension loading
        // \href is part of MathJax's base TeX; math must never contain live links (trust: false).
        macros: { href: ['{#2}', 2], url: ['{\\texttt{#1}}', 1] },
        maxBuffer: 50 * 1024,
      },
      // Self-contained SVG per formula (no shared defs), which also keeps print/PDF output intact.
      svg: { fontCache: 'local' },
      options: {
        enableMenu: false,
        enableSpeech: false,
        enableBraille: false,
        enableExplorer: false,
        enableEnrichment: false,
        enableComplexity: false,
        enableAssistiveMml: true,
      },
    }
    const script = document.createElement('script')
    script.src = ASSETS + 'vendor/mathjax/startup.js'
    script.async = true
    script.onerror = () => reject(new Error('MathJax failed to load'))
    document.head.append(script)
  })
  return mathJaxReady
}

async function renderMath() {
  const nodes = [...document.querySelectorAll('.markdown-body math-renderer')]
  if (nodes.length === 0) return { rendered: 0, failed: 0 }
  await withTimeout(loadMathJax(), 10000, 'MathJax')
  let rendered = 0
  let failed = 0
  for (const node of nodes) {
    const raw = node.dataset.tex ?? node.textContent
    node.dataset.tex = raw
    const display = node.classList.contains('js-display-math')
    // Inline math arrives HTML-escaped a second time (as on GitHub); undo that before typesetting.
    const unescape = (t) => t.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&')
    const source = display ? raw : unescape(raw)
    const tex = source.startsWith('$$') && source.endsWith('$$') ? source.slice(2, -2) : source.startsWith('$') && source.endsWith('$') ? source.slice(1, -1) : source
    try {
      const output = await MathJax.tex2svgPromise(tex.trim(), { display })
      const error = output.querySelector('[data-mjx-error], [data-mml-node="merror"], merror')
      if (error) throw new Error(error.getAttribute('data-mjx-error') || error.textContent || 'TeX error')
      node.replaceChildren(output)
      node.classList.remove('ps-math-error')
      rendered += 1
    } catch (error) {
      node.textContent = raw
      node.classList.add('ps-math-error')
      node.title = `Unable to render math: ${String(error?.message ?? error)}`
      failed += 1
    }
  }
  return { rendered, failed }
}

async function main() {
  const started = performance.now()
  wireLinks()
  wireImages()
  wireHeadingLinks()
  post({ type: 'contentLoaded' })
  const run = async (enabled, task) => (enabled ? task() : null)
  const [highlight, diagrams, math] = await Promise.allSettled([
    run(features.has('highlighting'), highlightCode),
    run(features.has('mermaid'), renderMermaid),
    run(features.has('math'), renderMath),
  ])
  addCopyButtons()
  const errors = [highlight, diagrams, math].filter((r) => r.status === 'rejected').map((r) => String(r.reason))
  const value = (r, fallback) => (r.status === 'fulfilled' && r.value != null ? r.value : fallback)
  post({
    type: 'renderComplete',
    highlighted: value(highlight, 0),
    diagrams: value(diagrams, { rendered: 0, failed: 0 }),
    math: value(math, { rendered: 0, failed: 0 }),
    errors,
    elapsed: Math.round(performance.now() - started),
  })

  // Diagrams re-render when the appearance changes (Mermaid bakes colors into the SVG).
  if (features.has('mermaid')) {
    matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => { renderMermaid().catch(() => {}) })
  }
}

// ---------------------------------------------------------------------------
// Host API (called by the viewer via evaluateJavaScript)

const body = () => document.querySelector('.markdown-body')

/** Headings that have file-view anchors, in document order. */
function anchoredHeadings() {
  return [...document.querySelectorAll('.markdown-body .markdown-heading')].map((wrapper) => {
    const anchor = wrapper.querySelector('a.anchor')
    const id = anchor?.getAttribute('href')?.slice(1) ?? ''
    return { wrapper, id }
  }).filter((h) => h.id)
}

/** The heading whose section is at the top of the viewport. */
function currentSection() {
  let current = null
  for (const h of anchoredHeadings()) {
    if (h.wrapper.getBoundingClientRect().top <= 8) current = h
    else break
  }
  return current
}

let lastSection = undefined
function reportSection() {
  const id = currentSection()?.id ?? null
  if (id !== lastSection) {
    lastSection = id
    post({ type: 'section', anchor: id })
  }
}

// Edit mode's linked scrolling: the source line of each top-level block (from the renderer),
// so the preview and the editor can follow each other.
let sourceMap = []
let sourceLineCount = 0
let programmaticScrollUntil = 0
/** The renderer's top-level blocks: Mermaid figures the page adds after their source block
 * stand in for that block (the source is hidden), so they aren't counted separately. */
function documentBlocks() {
  return Array.from(document.getElementById('proofsheet-document')?.children ?? [])
    .filter((element) => !element.classList.contains('ps-mermaid'))
    .map((element) => {
      const figure = element.nextElementSibling
      return figure?.classList.contains('ps-mermaid') && element.getBoundingClientRect().height === 0 ? figure : element
    })
}

// The editor's cursor in the preview (spec §20.2): a tinted block with an accent bar, drawn on
// its own layer so it's never part of the document (and hidden in print).
let sourceDetails = []
let markedLine = null

function markSourceLine(line) {
  markedLine = line
  let marker = document.getElementById('ps-cursor-marker')
  const blocks = documentBlocks()
  const index = line == null || blocks.length !== sourceMap.length ? -1 : blockIndexForLine(line)
  if (index < 0) { marker?.remove(); return null }
  // Details are in document order: the last one starting at or before the line is the
  // innermost element holding it (a list item, table row, paragraph in a quote…).
  let element = blocks[index]
  let elementLine = sourceMap[index]
  for (const detail of sourceDetails[index] ?? []) {
    if (detail.line > line || detail.line < elementLine) continue
    const candidate = blocks[index].querySelectorAll(detail.tag)[detail.ordinal]
    if (candidate) { element = candidate; elementLine = detail.line }
  }
  if (!marker) {
    marker = document.createElement('div')
    marker.id = 'ps-cursor-marker'
    marker.setAttribute('aria-hidden', 'true')
    document.body.appendChild(marker)
  }
  const article = document.getElementById('proofsheet-document').getBoundingClientRect()
  const rect = element.getBoundingClientRect()
  marker.style.top = `${rect.top + window.scrollY - 3}px`
  marker.style.height = `${rect.height + 6}px`
  marker.style.left = `${article.left + window.scrollX - 14}px`
  marker.style.width = `${article.width + 22}px`
  // Only scroll when the marked block is off screen.
  if (rect.bottom < 0 || rect.top > window.innerHeight) {
    programmaticScrollUntil = performance.now() + 250
    element.scrollIntoView({ block: 'nearest' })
  }
  return elementLine
}
window.addEventListener('resize', () => { if (markedLine != null) markSourceLine(markedLine) })

/** Index of the block holding `line` (the last block starting at or before it), or -1. */
function blockIndexForLine(line) {
  let found = -1
  for (let i = 0; i < sourceMap.length; i++) {
    if (sourceMap[i] > 0 && sourceMap[i] <= line) found = i
  }
  return found
}

/** The block after `index` that starts on a later line (its index, or the map's length). */
function nextBlockIndex(index) {
  let next = index + 1
  while (next < sourceMap.length && !(sourceMap[next] > sourceMap[index])) next++
  return next
}

/** Scrolls so `line` (1-based, may be fractional) is at the top, interpolating within blocks. */
function scrollToSourceLine(line) {
  const blocks = documentBlocks()
  if (!sourceMap.length || blocks.length !== sourceMap.length) return false
  programmaticScrollUntil = performance.now() + 250
  const index = blockIndexForLine(line)
  if (index < 0) { window.scrollTo(0, 0); return true }
  const next = nextBlockIndex(index)
  const top = blocks[index].getBoundingClientRect().top + window.scrollY
  const bottom = next < blocks.length ? blocks[next].getBoundingClientRect().top + window.scrollY : document.documentElement.scrollHeight
  const span = next < sourceMap.length ? sourceMap[next] - sourceMap[index] : Math.max(1, sourceLineCount + 1 - sourceMap[index])
  const fraction = Math.min(1, Math.max(0, (line - sourceMap[index]) / span))
  window.scrollTo(0, Math.max(0, top + fraction * (bottom - top) - 8))
  return true
}

/** The source line (fractional) shown at the top of the preview. */
function sourceLineAtTop() {
  const blocks = documentBlocks()
  if (!sourceMap.length || blocks.length !== sourceMap.length) return null
  const y = window.scrollY + 8
  let index = -1
  for (let i = 0; i < blocks.length; i++) {
    if (sourceMap[i] <= 0) continue
    if (blocks[i].getBoundingClientRect().top + window.scrollY <= y) index = i
    else break
  }
  if (index < 0) return 1
  const next = nextBlockIndex(index)
  const top = blocks[index].getBoundingClientRect().top + window.scrollY
  const bottom = next < blocks.length ? blocks[next].getBoundingClientRect().top + window.scrollY : document.documentElement.scrollHeight
  const span = next < sourceMap.length ? sourceMap[next] - sourceMap[index] : Math.max(1, sourceLineCount + 1 - sourceMap[index])
  const fraction = bottom > top ? Math.min(1, Math.max(0, (y - top) / (bottom - top))) : 0
  return sourceMap[index] + fraction * span
}

/** Edit mode: where a click in the preview is in the source. The block (and so its source
 * lines) comes from the source map; text around the click lets the editor find the exact spot. */
function sourceClickInfo(x, y, target) {
  const blocks = documentBlocks()
  if (!sourceMap.length || blocks.length !== sourceMap.length) return null
  const index = blocks.findIndex((block) => block === target || block.contains(target))
  if (index < 0 || sourceMap[index] <= 0) return null
  const next = nextBlockIndex(index)
  const endLine = next < sourceMap.length ? sourceMap[next] - 1 : sourceLineCount
  let before = ''
  let after = ''
  const range = document.caretRangeFromPoint?.(x, y)
  if (range && range.startContainer.nodeType === Node.TEXT_NODE) {
    const text = range.startContainer.data
    before = text.slice(Math.max(0, range.startOffset - 24), range.startOffset)
    after = text.slice(range.startOffset, range.startOffset + 24)
  }
  return { line: sourceMap[index], endLine: Math.max(sourceMap[index], endLine), before, after }
}

// Clickable task boxes (spec §21.6): in Edit mode (a source map is set) the boxes take clicks
// and report the list item's source line; the host changes the source and the preview follows.
// Elsewhere they stay disabled: the viewer never writes.
function updateTaskBoxes() {
  for (const box of document.querySelectorAll('#proofsheet-document input.task-list-item-checkbox')) {
    box.disabled = sourceMap.length === 0
    box.classList.toggle('ps-task-editable', sourceMap.length > 0)
  }
}

document.addEventListener('click', (event) => {
  const box = event.target.closest?.('input.task-list-item-checkbox')
  if (!box) return
  event.preventDefault() // the box shows the source's state; it changes when the source does
  event.stopPropagation()
  if (!sourceMap.length) return
  const blocks = documentBlocks()
  const index = blocks.findIndex((block) => block.contains(box))
  if (index < 0) return
  const item = box.closest('li')
  const ordinal = [...blocks[index].querySelectorAll('li')].indexOf(item)
  const detail = (sourceDetails[index] ?? []).find((d) => d.tag === 'li' && d.ordinal === ordinal)
  if (detail) post({ type: 'toggleTask', line: detail.line, checked: box.hasAttribute('checked') })
}, true)

// Click to type: a plain click (not on a link, not ending a text selection) places the editor's
// cursor at the same spot in the source.
document.addEventListener('click', (event) => {
  if (!sourceMap.length || event.button !== 0 || event.target.closest?.('a[href]')) return
  const selection = window.getSelection()
  if (selection && !selection.isCollapsed) return
  const info = sourceClickInfo(event.clientX, event.clientY, event.target)
  if (info) post({ type: 'sourceClick', ...info })
})

let sectionScheduled = false
window.addEventListener('scroll', () => {
  if (sectionScheduled) return
  sectionScheduled = true
  requestAnimationFrame(() => {
    sectionScheduled = false
    reportSection()
    // Every scroll keeps the host's idea of the top line current (back/forward); only
    // scrolling by the user drives the editor (not scrolls the host asked for).
    if (sourceMap.length) {
      const line = sourceLineAtTop()
      if (line !== null) post({ type: 'sourceLine', line, user: performance.now() > programmaticScrollUntil })
    }
  })
}, { passive: true })

/** Link hover → status overlay in the host (like Safari's). */
document.addEventListener('mouseover', (event) => {
  const link = event.target.closest?.('a[href]')
  post({ type: 'hover', href: link && !link.getAttribute('href').startsWith('#') ? link.href : (link ? link.getAttribute('href') : null) })
})
document.addEventListener('mouseleave', () => post({ type: 'hover', href: null }))

/**
 * WebKit ignores `break-after: avoid`, so headings could end a page. Simulate pagination of
 * the top-level blocks (including blocks WebKit moves whole to the next page because they
 * can't split) and force a page break before any heading that wouldn't have room for at
 * least a few lines of the content that follows it.
 */
const forcedBreaks = new Set()

function keepHeadingsWithContent(pageHeight) {
  const root = body()
  const children = [...root.children]
  for (const child of children) child.style.breakBefore = ''
  // Breaks found by measuring a real print pass (see PrintJob.keepHeadingsWithContent).
  for (const h of anchoredHeadings()) if (forcedBreaks.has(h.id)) h.wrapper.style.breakBefore = 'page'
  const unsplittable = (el) => el.matches('.ps-mermaid, .markdown-alert, blockquote, math-renderer.js-display-math, themed-picture') ||
    el.matches('.highlight:has(pre.ps-keep), pre.ps-keep') || (el.matches('p') && el.querySelector('img') && el.textContent.trim() === '')
  const origin = root.getBoundingClientRect().top
  let shift = 0
  for (const child of children) {
    const rect = child.getBoundingClientRect()
    if (rect.height === 0) continue
    const top = rect.top - origin + shift
    const pageEnd = (Math.floor(top / pageHeight) + 1) * pageHeight
    if (child.matches('.markdown-heading')) {
      const next = child.nextElementSibling
      const nextHeight = next ? Math.min(next.getBoundingClientRect().height, 72) : 0
      const needed = rect.height + nextHeight
      if (top + needed > pageEnd && needed < pageHeight) {
        child.style.breakBefore = 'page'
        shift += pageEnd - top
      }
    } else if (top + rect.height > pageEnd) {
      if (unsplittable(child) && rect.height <= pageHeight) {
        shift += pageEnd - top // moved whole to the next page
      } else {
        // Splits at a line boundary, keeping at least 3 lines on each side (orphans/widows).
        const lineHeight = parseFloat(getComputedStyle(child).lineHeight) || 24
        const totalLines = Math.max(1, Math.round(rect.height / lineHeight))
        let before = Math.floor((pageEnd - top) / lineHeight)
        if (totalLines - before < 3) before = totalLines - 3
        if (before < 3) before = 0
        shift += pageEnd - (top + before * lineHeight)
      }
    }
  }
}

// Find: CSS Custom Highlight API (no DOM mutation), matches may span inline elements.
const find = { query: '', ranges: [], index: -1 }

function textSegments() {
  const walker = document.createTreeWalker(body(), NodeFilter.SHOW_TEXT, {
    acceptNode: (node) => {
      const parent = node.parentElement
      if (!parent || parent.closest('[hidden], script, style, .highlight-source-mermaid[hidden]')) return NodeFilter.FILTER_REJECT
      if (parent.closest('mjx-assistive-mml')) return NodeFilter.FILTER_REJECT
      return NodeFilter.FILTER_ACCEPT
    },
  })
  const segments = []
  let text = ''
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    segments.push({ node, start: text.length })
    text += node.data
  }
  return { segments, text }
}

function rangeFor(segments, start, end) {
  const locate = (offset) => {
    let lo = 0, hi = segments.length - 1
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1
      if (segments[mid].start <= offset) lo = mid; else hi = mid - 1
    }
    return { node: segments[lo].node, offset: offset - segments[lo].start }
  }
  const a = locate(start), b = locate(end - 1)
  const range = document.createRange()
  range.setStart(a.node, a.offset)
  range.setEnd(b.node, b.offset + 1)
  return range
}

function paintFind() {
  if (!window.CSS?.highlights) return
  const all = new Highlight(...find.ranges)
  all.priority = 0
  CSS.highlights.set('ps-find', all)
  const current = find.ranges[find.index]
  if (current) {
    // Explicit priority: the current match always paints above the others.
    const highlight = new Highlight(current)
    highlight.priority = 1
    CSS.highlights.set('ps-find-current', highlight)
  }
  else CSS.highlights.delete('ps-find-current')
}

function revealCurrent() {
  const range = find.ranges[find.index]
  if (!range) return
  const rect = range.getBoundingClientRect()
  if (rect.top < 60 || rect.bottom > innerHeight - 40) {
    scrollBy({ top: rect.top - innerHeight / 3, behavior: 'auto' })
  }
}


/** The rendered article, static: scripts and the cursor marker removed, image placeholders back
 * to <img>, no event handlers (Export as HTML and EPUB, spec §19.10, §19.12). */
function staticArticle() {
  const article = document.getElementById('proofsheet-document').cloneNode(true)
  for (const node of article.querySelectorAll('script, #ps-cursor-marker, .ps-copy')) node.remove()
  for (const host of article.querySelectorAll('.ps-copy-host')) {
    host.classList.remove('ps-copy-host')
    if (!host.classList.length) host.removeAttribute('class')
  }
  for (const box of article.querySelectorAll('.ps-image-placeholder, .ps-emoji-chip')) {
    const img = document.createElement('img')
    img.setAttribute('src', box.dataset.originalSrc || '')
    img.setAttribute('alt', box.dataset.originalAlt || '')
    for (const name of ['width', 'height', 'class']) {
      const value = box.dataset['original' + name[0].toUpperCase() + name.slice(1)]
      if (value) img.setAttribute(name, value)
    }
    box.replaceWith(img)
  }
  for (const element of article.querySelectorAll('*')) {
    for (const attribute of [...element.attributes]) {
      if (/^on/i.test(attribute.name) || attribute.name.startsWith('data-original')) element.removeAttribute(attribute.name)
    }
  }
  return article
}

window.Proofsheet = {
  setSourceMap(lines, lineCount, details) {
    sourceMap = lines
    sourceLineCount = lineCount
    sourceDetails = details ?? []
    updateTaskBoxes()
    return documentBlocks().length === lines.length
  },
  markSourceLine(line) { return markSourceLine(line) },
  scrollToSourceLine(line) { return scrollToSourceLine(line) },
  /** For tests: what a click on the first occurrence of `word` (at `offset` into it) reports. */
  sourceClickForWord(word, offset = 0) {
    const walker = document.createTreeWalker(document.getElementById('proofsheet-document'), NodeFilter.SHOW_TEXT)
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const at = node.data.indexOf(word)
      if (at < 0) continue
      const range = document.createRange()
      range.setStart(node, at + offset)
      range.setEnd(node, at + offset + 1)
      const rect = range.getBoundingClientRect()
      return sourceClickInfo(rect.left + 1, rect.top + rect.height / 2, node.parentElement)
    }
    return null
  },
  sourceLineAtTop() { return sourceLineAtTop() },

  /** Rendered comparison (spec §19.15): tints top-level blocks, { index: 'added' | 'removed' |
   * 'changed' }. Classes set by the runtime, never part of the document's HTML. */
  tintBlocks(tints) {
    const blocks = documentBlocks()
    for (const block of blocks) block.classList.remove('ps-diff-added', 'ps-diff-removed', 'ps-diff-changed')
    for (const [index, kind] of Object.entries(tints ?? {})) blocks[Number(index)]?.classList.add('ps-diff-' + kind)
    return Object.keys(tints ?? {}).length
  },
  ready: main(),

  /** Export as HTML (spec §19.10): the rendered article, static. Diagrams, math and highlighting
   * as rendered; placeholders back to their <img> (the host embeds local images). */
  async exportDocument() {
    const article = staticArticle()
    // MathJax's own SVG stylesheet (not the app's, which mentions mjx-container too).
    const mathStyle = document.getElementById('MJX-SVG-styles') ??
      [...document.head.querySelectorAll('style')].find((style) => !style.media && style.textContent.trimStart().startsWith('mjx-container'))
    return { html: article.innerHTML, mathStyle: mathStyle ? mathStyle.textContent : '' }
  },

  /** Export as EPUB (spec §19.12): the static article as XHTML chapters, split at H1 (or at H2
   * when there is a single H1). In-book links point at their chapter; links to local files and
   * remote images (not allowed in an EPUB) become plain text. */
  exportEPUB() {
    const article = staticArticle()
    // Front matter is the book's metadata (content.opf), not a chapter.
    article.querySelector(':scope > table.front-matter')?.remove()
    // Heading ids live on GitHub's permalink anchors; keep them on the heading itself.
    for (const anchor of article.querySelectorAll('a.anchor')) {
      const heading = anchor.parentElement?.querySelector('h1, h2, h3, h4, h5, h6')
      if (heading && anchor.id && !heading.id) heading.id = anchor.id
      anchor.remove()
    }
    // Math: MathJax's custom elements aren't EPUB content; keep the SVG, labeled for VoiceOver.
    for (const container of [...article.querySelectorAll('mjx-container')]) {
      const svg = container.querySelector('svg')
      const label = container.querySelector('mjx-assistive-mml')?.textContent?.trim() ?? ''
      // A span even for display math: it can sit inside a paragraph (CSS makes it a block).
      const wrapper = document.createElement('span')
      wrapper.className = container.getAttribute('display') === 'true' ? 'math display' : 'math'
      if (svg) {
        svg.setAttribute('role', 'img')
        if (label) svg.setAttribute('aria-label', label)
        wrapper.append(svg)
      } else {
        wrapper.textContent = label
      }
      container.replaceWith(wrapper)
    }
    for (const element of [...article.querySelectorAll('math-renderer')]) element.replaceWith(...element.childNodes)
    // XHTML rules: no empty ids (GitHub's task checkboxes have id=""); no paragraphs inside the
    // spans of Mermaid's HTML labels.
    for (const element of article.querySelectorAll('[id=""]')) element.removeAttribute('id')
    for (const paragraph of [...article.querySelectorAll('foreignObject p')]) {
      const span = document.createElement('span')
      for (const attribute of paragraph.attributes) span.setAttribute(attribute.name, attribute.value)
      span.style.display = 'block'
      span.append(...paragraph.childNodes)
      paragraph.replaceWith(span)
    }
    // Obsolete presentational attributes (GitHub allows align) become CSS.
    for (const element of article.querySelectorAll('[align]')) {
      const value = element.getAttribute('align').toLowerCase()
      element.removeAttribute('align')
      if (!['left', 'right', 'center'].includes(value)) continue
      if (element.tagName === 'IMG' && value !== 'center') element.style.float = value
      else element.style.textAlign = value
    }
    const headingIn = (element) => element.matches('h1, h2, h3, h4, h5, h6') ? element
      : element.matches('.markdown-heading') ? element.querySelector('h1, h2, h3, h4, h5, h6') : null
    const blocks = [...article.children]
    const h1Count = blocks.filter((block) => headingIn(block)?.tagName === 'H1').length
    const split = h1Count > 1 ? 'H1' : 'H2'
    // A folder exported as one book (spec §21.8): one chapter per file, at the files' markers.
    const isFileMarker = (block) => block.matches('div[id^="user-content-ps-folder-file-"]')
    const byFile = blocks.some(isFileMarker)
    const chapters = []
    for (const block of blocks) {
      const heading = headingIn(block)
      const starts = () => byFile ? isFileMarker(block)
        : heading && heading.tagName === split && chapters[chapters.length - 1].nodes.some((n) => n.textContent.trim())
      if (!chapters.length || starts()) {
        chapters.push({ nodes: [], title: '', fallback: byFile && isFileMarker(block) ? (block.getAttribute('title') ?? '') : '' })
      }
      const chapter = chapters[chapters.length - 1]
      if (!chapter.title && heading) chapter.title = heading.textContent.trim()
      chapter.nodes.push(block)
    }
    for (const chapter of chapters) if (!chapter.title) chapter.title = chapter.fallback
    const fileOf = new Map()
    chapters.forEach((chapter, index) => {
      for (const node of chapter.nodes) {
        if (node.id) fileOf.set(node.id, index)
        for (const element of node.querySelectorAll('[id]')) fileOf.set(element.id, index)
      }
    })
    const unwrap = (element) => element.replaceWith(...element.childNodes)
    for (const link of [...article.querySelectorAll('a[href]')]) {
      const href = link.getAttribute('href')
      if (href.startsWith('#')) {
        const id = decodeURIComponent(href.slice(1))
        const target = fileOf.has(id) ? id : fileOf.has('user-content-' + id) ? 'user-content-' + id : null
        if (target === null) { unwrap(link); continue }
        link.setAttribute('href', `chapter-${fileOf.get(target) + 1}.xhtml#${target}`)
      } else if (!/^(https?:|mailto:)/i.test(href)) {
        unwrap(link)
      }
    }
    for (const img of [...article.querySelectorAll('img')]) {
      const src = img.getAttribute('src') || ''
      if (/^[a-z][a-z0-9+.-]*:/i.test(src) || src.startsWith('//') || !src) {
        const span = document.createElement('span')
        span.textContent = img.getAttribute('alt') || ''
        img.replaceWith(span)
      }
    }
    const serializer = new XMLSerializer()
    const headings = []
    chapters.forEach((chapter, index) => {
      for (const node of chapter.nodes) {
        const found = headingIn(node) ? [headingIn(node)] : [...node.querySelectorAll('h1, h2, h3')]
        for (const heading of found) {
          if (!['H1', 'H2', 'H3'].includes(heading.tagName)) continue
          headings.push({ chapter: index + 1, id: heading.id || '', level: Number(heading.tagName.slice(1)), text: heading.textContent.trim() })
        }
      }
    })
    const mathStyle = document.getElementById('MJX-SVG-styles')?.textContent ?? ''
    return {
      chapters: chapters.map((chapter) => ({ title: chapter.title, xhtml: chapter.nodes.map((node) => serializer.serializeToString(node)).join('\n') })),
      headings,
      mathStyle,
    }
  },

  /** Searches the rendered text and returns { count, index, error } (index is 1-based, 0 = none).
   * Options: caseSensitive, wholeWord, regex (spec §20.3). Repeated calls with the same query and
   * options step through the matches. */
  find(query, direction = 'next', options = {}) {
    const key = JSON.stringify([query, options.caseSensitive, options.wholeWord, options.regex])
    let error = null
    if (key !== find.key) {
      find.key = key
      find.ranges = []
      find.index = -1
      if (query) {
        let pattern = options.regex ? query : query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
        if (options.wholeWord) pattern = `\\b(?:${pattern})\\b`
        let expression = null
        try { expression = new RegExp(pattern, options.caseSensitive ? 'gu' : 'giu') } catch (e) { error = String(e.message ?? e) }
        if (expression) {
          const { segments, text } = textSegments()
          for (const match of text.matchAll(expression)) {
            if (!match[0].length) continue
            find.ranges.push(rangeFor(segments, match.index, match.index + match[0].length))
            if (find.ranges.length >= 10000) break
          }
        }
        // Start at the first match at or below the top of the viewport.
        const first = find.ranges.findIndex((r) => r.getBoundingClientRect().bottom >= 0)
        find.index = find.ranges.length ? (first === -1 ? 0 : first) : -1
      }
    } else if (find.ranges.length) {
      const step = direction === 'previous' ? -1 : 1
      find.index = (find.index + step + find.ranges.length) % find.ranges.length
    }
    paintFind()
    revealCurrent()
    return { count: find.ranges.length, index: find.index + 1, error }
  },

  clearFind() {
    find.key = ''
    find.query = ''
    find.ranges = []
    find.index = -1
    CSS.highlights?.clear()
  },

  selectionText() {
    return String(getSelection() ?? '')
  },

  /** Scroll position anchored to the nearest heading (for live reload). */
  scrollAnchor() {
    const section = currentSection()
    if (!section) return { id: null, offset: scrollY }
    return { id: section.id, offset: -section.wrapper.getBoundingClientRect().top }
  },

  restoreScrollAnchor(anchor) {
    if (!anchor) return
    const target = anchor.id && anchoredHeadings().find((h) => h.id === anchor.id)
    if (target) scrollTo(0, target.wrapper.getBoundingClientRect().top + scrollY + anchor.offset)
    else scrollTo(0, anchor.offset ?? 0)
    reportSection()
  },

  scrollToAnchor(id, smooth = true) {
    const target = anchoredHeadings().find((h) => h.id === id)
    if (!target) return false
    const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches
    target.wrapper.scrollIntoView({ behavior: smooth && !reduceMotion ? 'smooth' : 'auto', block: 'start' })
    return true
  },

  currentSection() {
    return currentSection()?.id ?? null
  },

  /** HTML of a heading's section: the heading up to the next heading of the same or higher level. */
  sectionHTML(id) {
    const target = anchoredHeadings().find((h) => h.id === id)
    if (!target) return null
    const level = Number(target.wrapper.querySelector('h1,h2,h3,h4,h5,h6')?.tagName.slice(1) ?? 6)
    const parts = [target.wrapper.outerHTML]
    for (let node = target.wrapper.nextElementSibling; node; node = node.nextElementSibling) {
      const heading = node.matches('.markdown-heading') ? node.querySelector('h1,h2,h3,h4,h5,h6') : null
      if (heading && Number(heading.tagName.slice(1)) <= level) break
      parts.push(node.outerHTML)
    }
    return parts.join('\n')
  },

  /** Copy as Rich Text (spec §19.11): the selection's HTML, MathJax's stylesheet, and the source
   * lines of the top-level blocks it touches (for the Markdown flavor). */
  copySelection() {
    const html = this.selectionHTML()
    if (html === null) return null
    const mathStyle = document.getElementById('MJX-SVG-styles')?.textContent ?? ''
    let start = 0, end = 0
    const selection = getSelection()
    const blocks = documentBlocks()
    if (selection.rangeCount && sourceMap.length && blocks.length === sourceMap.length) {
      const range = selection.getRangeAt(0)
      let first = -1, last = -1
      blocks.forEach((block, index) => { if (range.intersectsNode(block)) { if (first < 0) first = index; last = index } })
      if (first >= 0 && sourceMap[first] > 0) {
        start = sourceMap[first]
        const next = nextBlockIndex(last)
        end = next < sourceMap.length && sourceMap[next] > 0 ? sourceMap[next] - 1 : sourceLineCount
      }
    }
    return { html, mathStyle, start, end }
  },

  /** HTML of the current selection (whole blocks are kept intact by the browser's cloneContents). */
  selectionHTML() {
    const selection = getSelection()
    if (!selection || selection.isCollapsed || selection.rangeCount === 0) return null
    const container = document.createElement('div')
    for (let i = 0; i < selection.rangeCount; i++) container.append(selection.getRangeAt(i).cloneContents())
    for (const button of container.querySelectorAll('.ps-copy')) button.remove()
    return container.innerHTML
  },

  /**
   * Called by the print renderer before printing: marks short code blocks as unsplittable,
   * shrinks wide tables (down to 70%, then wraps cells), and reports anything that still
   * doesn't fit the printable box.
   */
  preparePrint(options) {
    const root = document.documentElement
    root.classList.add('ps-print')
    root.classList.toggle('ps-fit', !!options.fitToWidth)
    root.classList.toggle('ps-no-backgrounds', !options.backgrounds)
    root.style.setProperty('--ps-page-height', `${Math.floor(options.pageHeight * 0.95)}px`)
    for (const pre of document.querySelectorAll('.markdown-body pre')) {
      const lines = pre.textContent.split('\n').length
      pre.classList.toggle('ps-keep', lines < 25)
    }
    const width = body().clientWidth
    for (const table of document.querySelectorAll('.markdown-body table')) {
      table.style.zoom = ''
      table.classList.remove('ps-wrap')
      const natural = table.scrollWidth
      if (natural > width) {
        const scale = width / natural
        if (scale >= 0.7) table.style.zoom = String(scale)
        else { table.style.zoom = '0.7'; table.classList.add('ps-wrap') }
      }
    }
    keepHeadingsWithContent(options.pageHeight)
    const tooTall = [...document.querySelectorAll('.markdown-body img, .markdown-body .ps-mermaid > svg')]
      .filter((e) => e.getBoundingClientRect().height > options.pageHeight + 1).length
    const tooWide = [...document.querySelectorAll('.markdown-body img, .markdown-body svg, .markdown-body table')]
      .filter((e) => e.getBoundingClientRect().right > body().getBoundingClientRect().right + 2).length
    return { tooTall, tooWide, height: document.documentElement.scrollHeight }
  },

  /** Forces page breaks before these headings (found stranded at a page bottom). */
  forceBreaksBefore(ids) {
    for (const id of ids) forcedBreaks.add(id)
    for (const h of anchoredHeadings()) if (forcedBreaks.has(h.id)) h.wrapper.style.breakBefore = 'page'
    return forcedBreaks.size
  },

  resetForcedBreaks() { forcedBreaks.clear() },

  /** Heading anchors with their text, for the PDF outline. */
  headingOutline() {
    return anchoredHeadings().map((h) => {
      const el = h.wrapper.querySelector('h1,h2,h3,h4,h5,h6')
      return { id: h.id, level: Number(el.tagName.slice(1)), text: el.textContent.trim(), top: h.wrapper.getBoundingClientRect().top + scrollY }
    })
  },
}
