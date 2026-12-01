import AppIntents
import MarkdownRenderKit
import UniformTypeIdentifiers

/// Shortcuts actions (spec §19.14): they run in Proofsheet without opening a window, need no
/// network, and return files instead of writing next to the input.

private let markdownTypes: [UTType] = [UTType("net.daringfireball.markdown"), UTType.plainText].compactMap { $0 }

/// A local, readable copy of an intent's file: its own URL when Shortcuts gives one (with access),
/// else its bytes written to a temporary folder under its name.
private func withLocalFile<T>(_ file: IntentFile, _ body: (URL) async throws -> T) async throws -> T {
    if let url = file.fileURL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) { return try await body(url) }
    }
    let folder = FileManager.default.temporaryDirectory.appending(path: "intent-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let name = file.filename.isEmpty ? "Document.md" : (file.filename as NSString).lastPathComponent
    let url = folder.appending(path: name)
    try file.data.write(to: url)
    return try await body(url)
}

private func source(of url: URL) throws -> String {
    guard let text = TextDecoding.decode(try Data(contentsOf: url)) else {
        throw MarkdownConverter.ConversionError.unreadable(String(localized: "“\(url.lastPathComponent)” isn't text Proofsheet can read."))
    }
    return text
}

private func convert(_ files: [IntentFile], to format: MarkdownConverter.Format) async throws -> [IntentFile] {
    var outputs: [IntentFile] = []
    for file in files {
        let (data, name) = try await withLocalFile(file) { url in
            (try await MarkdownConverter.convert(fileURL: url, to: format), url.deletingPathExtension().lastPathComponent)
        }
        outputs.append(IntentFile(data: data, filename: "\(name).\(format.fileExtension)", type: UTType(filenameExtension: format.fileExtension)))
    }
    return outputs
}

struct ConvertMarkdownToPDFIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Markdown to PDF"
    static let description = IntentDescription("Renders Markdown files like GitHub, with diagrams and math, as PDF using Proofsheet's print settings.")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown Files", supportedContentTypes: markdownTypes) var files: [IntentFile]
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> { .result(value: try await convert(files, to: .pdf)) }
}

struct ConvertMarkdownToHTMLIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Markdown to HTML"
    static let description = IntentDescription("Makes one self-contained, static HTML file per Markdown file: no scripts, diagrams and math already drawn.")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown Files", supportedContentTypes: markdownTypes) var files: [IntentFile]
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> { .result(value: try await convert(files, to: .html)) }
}

struct ConvertMarkdownToWordIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Markdown to Word"
    static let description = IntentDescription("Makes a Word document with heading styles, lists, tables and images from each Markdown file.")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown Files", supportedContentTypes: markdownTypes) var files: [IntentFile]
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> { .result(value: try await convert(files, to: .word)) }
}

struct ConvertMarkdownToEPUBIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Markdown to EPUB"
    static let description = IntentDescription("Makes an EPUB book from each Markdown file, with chapters and a table of contents.")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown Files", supportedContentTypes: markdownTypes) var files: [IntentFile]
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> { .result(value: try await convert(files, to: .epub)) }
}

struct GetMarkdownHeadingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Markdown Headings"
    static let description = IntentDescription("Lists a Markdown file's headings as “level, title, #anchor”, one per item.")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown File", supportedContentTypes: markdownTypes) var file: IntentFile
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let headings = try await withLocalFile(file) { url in MarkdownConverter.headings(of: try source(of: url)) }
        return .result(value: headings)
    }
}

struct GetFrontMatterIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Front Matter"
    static let description = IntentDescription("Returns a Markdown file's front matter as JSON text; use “Get Dictionary from Input” for a dictionary.")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown File", supportedContentTypes: markdownTypes) var file: IntentFile
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let pairs = try await withLocalFile(file) { url in MarkdownConverter.frontMatter(of: try source(of: url)) }
        let dictionary = Dictionary(pairs.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        let json = try JSONSerialization.data(withJSONObject: dictionary, options: [.prettyPrinted, .sortedKeys])
        return .result(value: String(decoding: json, as: UTF8.self))
    }
}

struct CheckMarkdownLinksIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Markdown Links"
    static let description = IntentDescription("Lists broken links in a Markdown file: missing files, images and headings, case mismatches. Web links aren't fetched.")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown File", supportedContentTypes: markdownTypes) var file: IntentFile
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let problems = try await withLocalFile(file) { url in MarkdownConverter.linkProblems(fileURL: url, source: try source(of: url)) }
        return .result(value: problems)
    }
}

struct CountWordsIntent: AppIntent {
    static let title: LocalizedStringResource = "Count Markdown Words"
    static let description = IntentDescription("Counts the words a reader sees in a Markdown file (no markup; code counted as lines, not words).")
    static let openAppWhenRun = false
    @Parameter(title: "Markdown File", supportedContentTypes: markdownTypes) var file: IntentFile
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let words = try await withLocalFile(file) { url in MarkdownConverter.words(in: try source(of: url)) }
        return .result(value: words)
    }
}

/// UI testing (spec §19.18, "the Shortcuts intents, run through AppIntents test hooks"): runs every
/// action's `perform()` on a Markdown file handed over as bytes, as Shortcuts does, and reports
/// which succeeded.
enum IntentsSelfTest {
    @MainActor
    static func run(on url: URL) async -> String {
        guard let data = try? Data(contentsOf: url) else { return "intents=unreadable" }
        let file = IntentFile(data: data, filename: url.lastPathComponent, type: UTType("net.daringfireball.markdown"))
        var passed: [String] = []
        var failed: [String] = []
        func check(_ name: String, _ body: () async throws -> Void) async {
            do { try await body(); passed.append(name) } catch { failed.append(name) }
        }
        await check("pdf") { var intent = ConvertMarkdownToPDFIntent(); intent.files = [file]; _ = try await intent.perform() }
        await check("html") { var intent = ConvertMarkdownToHTMLIntent(); intent.files = [file]; _ = try await intent.perform() }
        await check("word") { var intent = ConvertMarkdownToWordIntent(); intent.files = [file]; _ = try await intent.perform() }
        await check("epub") { var intent = ConvertMarkdownToEPUBIntent(); intent.files = [file]; _ = try await intent.perform() }
        await check("headings") { var intent = GetMarkdownHeadingsIntent(); intent.file = file; _ = try await intent.perform() }
        await check("frontmatter") { var intent = GetFrontMatterIntent(); intent.file = file; _ = try await intent.perform() }
        await check("links") { var intent = CheckMarkdownLinksIntent(); intent.file = file; _ = try await intent.perform() }
        await check("words") { var intent = CountWordsIntent(); intent.file = file; _ = try await intent.perform() }
        return "intents=\(passed.count)/8" + (failed.isEmpty ? "" : ":failed-" + failed.joined(separator: ","))
    }
}
