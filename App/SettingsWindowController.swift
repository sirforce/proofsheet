import AppKit
import MarkdownRenderKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings window with toolbar-style tabs (spec §13). Values live in the App
/// Group suite so both Quick Look extensions see changes immediately.
@MainActor
final class SettingsWindowController: NSWindowController {
    convenience init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let model = SettingsModel()
        for (title, symbol, view) in [
            (String(localized: "General"), "gearshape", AnyView(GeneralSettingsView(model: model))),
            (String(localized: "Rendering"), "doc.richtext", AnyView(RenderingSettingsView(model: model))),
            (String(localized: "Editor"), "pencil.and.list.clipboard", AnyView(EditorSettingsView(model: model))),
            (String(localized: "Printing"), "printer", AnyView(PrintingSettingsView(model: model))),
            (String(localized: "Export"), "square.and.arrow.up", AnyView(ExportSettingsView(model: model))),
            (String(localized: "Quick Look"), "eye", AnyView(QuickLookSettingsView())),
        ] {
            let hosting = NSHostingController(rootView: view.frame(width: 460).fixedSize())
            hosting.sizingOptions = [.preferredContentSize]
            hosting.title = title // the window title follows the selected tab
            let item = NSTabViewItem(viewController: hosting)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.title = String(localized: "General")
        window.setFrameAutosaveName("ProofsheetSettings")
        window.center()
        self.init(window: window)
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var settings = ProofsheetSettings.load() {
        didSet {
            guard !suppressSave else { return }
            settings.save()
            NotificationCenter.default.post(name: ProofsheetSettings.didChangeNotification, object: nil)
        }
    }
    @Published var editors: [URL] = EditorLauncher.availableEditors()
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: ProofsheetSettings.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let fresh = ProofsheetSettings.load()
                if fresh != self.settings { self.settingsQuietly = fresh }
            }
        }
    }

    /// Updates the published value without re-saving (changes made elsewhere).
    private var settingsQuietly: ProofsheetSettings {
        get { settings }
        set { suppressSave = true; settings = newValue; suppressSave = false }
    }
    private var suppressSave = false
    @Published var defaultAppMessage: String?

    var missingEditorNotice: String? {
        guard let id = settings.editorBundleIdentifier, NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil else { return nil }
        return String(localized: "The chosen editor is no longer installed; using the system default.")
    }

    var isDefaultApp: Bool {
        guard let type = UTType("net.daringfireball.markdown"), let url = NSWorkspace.shared.urlForApplication(toOpen: type) else { return false }
        return Bundle(url: url)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    func makeDefaultApp() {
        guard let type = UTType("net.daringfireball.markdown") else { return }
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
            Task { @MainActor in
                self.defaultAppMessage = error?.localizedDescription
                self.objectWillChange.send()
            }
        }
    }

    func chooseOtherEditor() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if !editors.contains(url) { editors.append(url) }
        settings.editorBundleIdentifier = id
        settings.askForEditorEachTime = false
    }
}

private enum EditorChoice: Hashable {
    case systemDefault, ask, app(String), other
}

struct GeneralSettingsView: View {
    @ObservedObject var model: SettingsModel

    private var editorChoice: Binding<EditorChoice> {
        Binding {
            if model.settings.askForEditorEachTime { return .ask }
            if let id = model.settings.editorBundleIdentifier { return .app(id) }
            return .systemDefault
        } set: { choice in
            switch choice {
            case .systemDefault: model.settings.editorBundleIdentifier = nil; model.settings.askForEditorEachTime = false
            case .ask: model.settings.editorBundleIdentifier = nil; model.settings.askForEditorEachTime = true
            case .app(let id): model.settings.editorBundleIdentifier = id; model.settings.askForEditorEachTime = false
            case .other: model.chooseOtherEditor()
            }
        }
    }

    var body: some View {
        Form {
            Picker("Appearance:", selection: $model.settings.appearance) {
                Text("Auto").tag(ProofsheetSettings.Appearance.system)
                Text("Light").tag(ProofsheetSettings.Appearance.light)
                Text("Dark").tag(ProofsheetSettings.Appearance.dark)
            }
            Picker("Default zoom:", selection: $model.settings.defaultZoom) {
                ForEach([0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 2.0], id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
            }
            Toggle("Show sidebar in new windows", isOn: $model.settings.showSidebarInNewWindows)
            Toggle("Show the Files sidebar in folder windows", isOn: $model.settings.showFilesSidebarForFolders)
            Toggle("Show ignored files in folders (.gitignore, hidden, dependencies)", isOn: $model.settings.showIgnoredFiles)
            Toggle("Reload automatically when the file changes", isOn: $model.settings.reloadAutomatically)
            LabeledContent("Spotlight:") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Make opened folders and files searchable in Spotlight", isOn: $model.settings.spotlightIndexing)
                        .onChange(of: model.settings.spotlightIndexing) { _, on in if !on { SpotlightIndexer.shared.removeAll() } }
                    Button("Remove from Spotlight") { SpotlightIndexer.shared.removeAll() }
                        .help("Removes everything Proofsheet added to Spotlight. Files are still found by name.")
                    Text("Titles, headings, tags and text of Markdown files you open; results open in Proofsheet.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            Picker("Open in Editor:", selection: editorChoice) {
                Text("System Default").tag(EditorChoice.systemDefault)
                Divider()
                ForEach(model.editors, id: \.self) { app in
                    if let id = Bundle(url: app)?.bundleIdentifier {
                        Label {
                            Text(EditorLauncher.displayName(of: app))
                        } icon: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                        }
                        .tag(EditorChoice.app(id))
                    }
                }
                Divider()
                Text("Ask Each Time").tag(EditorChoice.ask)
                Text("Other…").tag(EditorChoice.other)
            }
            Toggle("Open at current position when supported", isOn: $model.settings.openEditorAtPosition)
                .help("VS Code, Cursor and BBEdit open at the heading you're reading.")
            if let notice = model.missingEditorNotice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
            }

            Divider()

            LabeledContent("Default app:") {
                if model.isDefaultApp {
                    Text("\(MarkdownRenderKit.displayName) opens Markdown files").foregroundStyle(.secondary)
                } else {
                    Button("Make \(MarkdownRenderKit.displayName) the Default for Markdown Files") { model.makeDefaultApp() }
                }
            }
            if let message = model.defaultAppMessage { Text(message).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(20)
    }
}

struct RenderingSettingsView: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        Form {
            Section {
                Toggle("Load remote images in the viewer", isOn: $model.settings.loadRemoteImagesInViewer)
                Toggle("Load remote images in Quick Look", isOn: $model.settings.loadRemoteImagesInQuickLook)
            } footer: {
                Text("Remote images are the only network access \(MarkdownRenderKit.displayName) ever makes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Toggle("Render Mermaid diagrams", isOn: $model.settings.renderMermaid)
            Toggle("Render math", isOn: $model.settings.renderMath)
            Toggle("Show YAML front matter", isOn: $model.settings.showFrontMatter)
        }
        .padding(20)
    }
}

struct EditorSettingsView: View {
    @ObservedObject var model: SettingsModel
    /// Fixed-pitch font families installed on this Mac.
    private let families: [String] = NSFontManager.shared.availableFontFamilies.filter { family in
        NSFont(name: family, size: 12)?.isFixedPitch == true
    }

    var body: some View {
        Form {
            Section {
                Picker("Font:", selection: $model.settings.editorFontName) {
                    Text("SF Mono (System)").tag("")
                    Divider()
                    ForEach(families, id: \.self) { family in Text(family).tag(family) }
                }
                Picker("Size:", selection: $model.settings.editorFontSize) {
                    Text("System (\(Int(NSFont.systemFontSize)) pt)").tag(0.0)
                    Divider()
                    ForEach([10.0, 11, 12, 13, 14, 15, 16, 18, 20, 24, 28], id: \.self) { size in Text("\(Int(size)) pt").tag(size) }
                }
            }
            Section {
                Toggle("Continue lists when pressing Return", isOn: $model.settings.editorContinueLists)
                Toggle("Syntax coloring", isOn: $model.settings.editorSyntaxColoring)
                Toggle("Show invisibles (tabs, trailing spaces, line endings)", isOn: $model.settings.editorShowInvisibles)
                Toggle("Underline links that may not work on github.com", isOn: $model.settings.editorCheckLinks)
                Picker("Check Markdown style:", selection: $model.settings.editorLint) {
                    Text("Off").tag("off")
                    Text("In folder windows").tag("folders")
                    Text("Always").tag("always")
                }
            }
            Section {
                TextField("Image folder:", text: $model.settings.editorImageFolder, prompt: Text("images"))
                TextField("Reading speed (words per minute):", value: $model.settings.readingWordsPerMinute, format: .number)
                Picker("Pasted images:", selection: $model.settings.editorPastedImageFormat) {
                    Text("Automatic (PNG; JPEG for large photos)").tag("automatic")
                    Text("Always PNG").tag("png")
                    Text("Keep original format").tag("original")
                }
            } footer: {
                Text("Files always open for reading. Choose View ▸ Edit (⇧⌘E) to edit one; saving changes only what you typed.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}

struct PrintingSettingsView: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        Form {
            Section {
                Toggle("Print headers and footers", isOn: $model.settings.printHeadersAndFooters)
                Toggle("Print backgrounds", isOn: $model.settings.printBackgrounds)
                Toggle("Use light appearance", isOn: $model.settings.printLightAppearance)
                Picker("Default margins:", selection: $model.settings.printMarginPreset) {
                    ForEach([PrintOptions.MarginPreset.normal, .narrow, .wide], id: \.self) { preset in
                        Text(preset.title).tag(preset.rawValue)
                    }
                }
            } footer: {
                Text("Defaults for documents you haven't printed before. Each document remembers its own paper size, orientation, scale and margins.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}

/// Export defaults (spec §19.16); the export panel can change them per export.
struct ExportSettingsView: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        Form {
            Section {
                Toggle("Embed images in exported HTML", isOn: $model.settings.exportHTMLEmbedImages)
                Toggle("Include light and dark appearance", isOn: $model.settings.exportHTMLLightAndDark)
            } header: {
                Text("HTML")
            } footer: {
                Text("Exported HTML is a single static file: no scripts, diagrams and math already drawn. Without embedding, images stay linked by their relative paths.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
    }
}

struct QuickLookSettingsView: View {
    var body: some View {
        Form {
            LabeledContent("Quick Look:") {
                VStack(alignment: .leading, spacing: 6) {
                    Label("The \(MarkdownRenderKit.displayName) preview and thumbnail extensions are installed.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.primary)
                    Text("Press Space on a Markdown file in Finder to preview it. If another app's Markdown preview appears instead, turn off its Quick Look extension in System Settings.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Quick Look Settings…") { QuickLookSettings.open() }
                }
            }
        }
        .padding(20)
    }
}

enum QuickLookSettings {
    /// System Settings ▸ General ▸ Login Items & Extensions ▸ Quick Look.
    @MainActor static func open() {
        let candidates = [
            "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.quicklook.preview",
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}

/// First-launch window (spec §15): confirms Quick Look and links to its settings.
@MainActor
final class WelcomeWindowController: NSWindowController {
    convenience init() {
        let view = WelcomeView { [weak NSApp] in NSApp?.keyWindow?.close() }
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.title = MarkdownRenderKit.displayName
        window.center()
        self.init(window: window)
    }
}

private struct WelcomeView: View {
    let close: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Welcome to \(MarkdownRenderKit.descriptiveName)").font(.title2.weight(.semibold))
            Text("Press Space on any Markdown file in Finder to see it rendered like on GitHub — with diagrams and math. Open a file to read, find, print or export it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Quick Look Settings…") { QuickLookSettings.open() }
                Button("Open a File…") { close(); NSDocumentController.shared.openDocument(nil) }
                Button("Done") { close() }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(28)
        .frame(width: 440)
    }
}
