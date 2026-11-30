import AppKit
import MarkdownRenderKit

/// A window showing one Markdown file (spec §7): the table of contents in the sidebar and
/// the document beside it.
final class DocumentWindowController: HostWindowController {
    let documentViewController: DocumentViewController

    init(document: MarkdownDocument) {
        documentViewController = DocumentViewController(document: document)
        super.init(window: Self.makeWindow())
        shouldCascadeWindows = true
        setUpLayout(sidebarCollapsed: !ProofsheetSettings.load().showSidebarInNewWindows)
        sidebarHost.show(documentViewController.tableOfContents)
        if let url = document.fileURL {
            // Per-document frame (reopening a file restores its window).
            windowFrameAutosaveName = "Proofsheet \(url.path(percentEncoded: false))"
            if !(window?.setFrameUsingName(windowFrameAutosaveName) ?? false) { window?.center() }
        } else {
            window?.center()
        }
        show(documentViewController)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func windowTitle(forDocumentDisplayName displayName: String) -> String { displayName }

    override func windowWillClose(_ notification: Notification) {
        super.windowWillClose(notification)
        documentViewController.tearDown()
    }
}
