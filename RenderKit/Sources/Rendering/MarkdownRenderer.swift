import Foundation

/// Result of rendering a Markdown document to sanitized HTML.
public struct RenderedDocument: Sendable, Equatable {
    public struct Heading: Sendable, Equatable {
        public let level: Int
        public let text: String
        /// Slug without the `user-content-` prefix (what `href="#…"` uses).
        public let anchor: String
        /// 1-based line of the heading in the Markdown source (nil for raw HTML headings).
        public var sourceLine: Int? = nil
    }

    /// File view: the 1-based source line of each top-level block of `html`, in order (-1 when
    /// unknown). Edit mode uses it to link source and preview scrolling.
    public var blockLines: [Int] = []
    /// Finer positions inside each top-level block (spec §20.2).
    public var blockDetails: [[SourceDetail]] = []

    public struct SourceDetail: Sendable, Equatable {
        public var tag: String
        public var ordinal: Int
        public var line: Int
    }

    /// Which optional web assets the page needs (loaded lazily).
    public struct Features: Sendable, Equatable {
        public var highlighting = false
        public var mermaid = false
        public var math = false
    }

    /// Sanitized body HTML (the contents of `<article class="markdown-body">`).
    public let html: String
    /// First H1 text, if any (used for window and PDF titles).
    public let title: String?
    public let headings: [Heading]
    public let features: Features
}

public struct RenderOptions: Sendable, Equatable {
    public enum Profile: Sendable, Equatable {
        /// github.com repository file view: soft line breaks, heading anchors, front matter table.
        case fileView
        /// GitHub comments / `POST /markdown` `gfm` mode: hard line breaks, plain headings.
        /// Used by the parity harness against GitHub's API.
        case comment
    }

    public var profile: Profile = .fileView
    public var showFrontMatter = true

    public init(profile: Profile = .fileView, showFrontMatter: Bool = true) {
        self.profile = profile
        self.showFrontMatter = showFrontMatter
    }
}

/// Markdown → sanitized, GitHub-equivalent HTML. Deterministic and thread-safe.
public struct MarkdownRenderer: Sendable {
    public var options: RenderOptions

    public init(options: RenderOptions = .init()) {
        self.options = options
    }

    public func render(_ markdown: String) -> RenderedDocument {
        var source = markdown
        var frontMatter: FrontMatter?
        var frontMatterLines = 0
        if options.profile == .fileView {
            if let (matter, body) = FrontMatter.split(markdown) {
                frontMatter = matter
                source = body
                frontMatterLines = markdown.utf8.count > body.utf8.count
                    ? markdown.prefix(markdown.count - body.count).filter { $0 == "\n" }.count : 0
            }
        }

        // File view records heading source lines (cmark sourcepos); the attributes are removed by
        // the sanitizer, so the HTML is identical either way.
        var html = CMarkParser.renderHTML(source, options: .init(hardBreaks: options.profile == .comment,
                                                                   sourcePositions: options.profile == .fileView))
        // GitHub parses the rendered HTML without its trailing newline; keeping it would
        // reopen formatting elements left unclosed in the last block.
        while html.hasSuffix("\n") { html.removeLast() }
        let root = HTMLParser.parseFragment(html)

        GitHubFilters.markFootnotes(root)
        GitHubFilters.recordSourceLines(root, lineOffset: frontMatterLines)
        Sanitizer.sanitize(root)

        var features = RenderedDocument.Features()
        GitHubFilters.footnotes(root)
        GitHubFilters.taskLists(root)
        GitHubFilters.alerts(root)
        GitHubFilters.codeBlocks(root, stats: &features)
        GitHubFilters.math(root, stats: &features)
        // File-view heading slugs are computed from the text before emoji replacement.
        var headings: [RenderedDocument.Heading] = []
        if options.profile == .fileView {
            headings = GitHubFilters.headingAnchors(root)
        }
        GitHubFilters.emoji(root)
        GitHubFilters.links(root)
        GitHubFilters.images(root)
        GitHubFilters.pictures(root)
        GitHubFilters.tables(root)

        let title = root.elements(named: "h1").first.map { $0.textContent.trimmingCharacters(in: .whitespacesAndNewlines) }
        var blockLines: [Int] = []
        var blockDetails: [[RenderedDocument.SourceDetail]] = []
        if options.profile == .fileView {
            if let frontMatter, options.showFrontMatter {
                root.insert(frontMatter.tableNode(), at: 0)
            }
            blockLines = GitHubFilters.blockLines(root)
            blockDetails = GitHubFilters.blockDetails(root)
        }

        var document = RenderedDocument(
            html: HTMLSerializer.serialize(root),
            title: title?.isEmpty == false ? title : nil,
            headings: headings,
            features: features
        )
        document.blockLines = blockLines
        document.blockDetails = blockDetails
        return document
    }

    /// Decodes file bytes (see `TextDecoding`) and renders them.
    public func render(data: Data) -> RenderedDocument? {
        guard let text = TextDecoding.decode(data) else { return nil }
        return render(text)
    }
}
