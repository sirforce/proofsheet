import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Thin wrapper over GitHub's cmark-gfm: Markdown text → HTML string.
///
/// Mirrors GitHub's configuration (spec §4): tables, strikethrough, autolinks,
/// tag filter and footnotes on; smart punctuation off; raw HTML passed through
/// (sanitized later in Swift). Task lists are *not* parsed here — GitHub detects
/// them in the HTML (`TaskListFilter`), and so do we.
enum CMarkParser {
    struct Options: Sendable {
        var hardBreaks = false
        var sourcePositions = false
    }

    private static let registerExtensions: Void = {
        cmark_gfm_core_extensions_ensure_registered()
    }()

    static func renderHTML(_ markdown: String, options: Options = .init()) -> String {
        _ = registerExtensions

        var flags = CMARK_OPT_UNSAFE | CMARK_OPT_FOOTNOTES | CMARK_OPT_GITHUB_PRE_LANG | CMARK_OPT_FULL_INFO_STRING | CMARK_OPT_VALIDATE_UTF8
        if options.hardBreaks { flags |= CMARK_OPT_HARDBREAKS }
        if options.sourcePositions { flags |= CMARK_OPT_SOURCEPOS }

        guard let parser = cmark_parser_new(flags) else { return "" }
        defer { cmark_parser_free(parser) }

        for name in ["table", "strikethrough", "autolink", "tagfilter"] {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }

        var utf8 = Array(markdown.utf8)
        utf8.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { pointer in
                cmark_parser_feed(parser, pointer, buffer.count)
            }
        }
        guard let document = cmark_parser_finish(parser) else { return "" }
        defer { cmark_node_free(document) }

        let extensions = cmark_parser_get_syntax_extensions(parser)
        guard let html = cmark_render_html(document, flags, extensions) else { return "" }
        defer { free(html) }
        return String(cString: html)
    }
}
