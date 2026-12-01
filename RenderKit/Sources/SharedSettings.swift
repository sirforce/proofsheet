import Foundation

/// Access to settings shared between the app and both Quick Look extensions
/// through the App Group `UserDefaults` suite (spec section 13).
public enum SharedSettings {
    /// Info.plist key every target carries, expanded from `APP_GROUP_ID` in Config/Base.xcconfig.
    public static let appGroupInfoKey = "ProofsheetAppGroupIdentifier"

    /// The App Group identifier declared by the hosting bundle, if any.
    public static func appGroupIdentifier(in bundle: Bundle = .main) -> String? {
        guard let value = bundle.object(forInfoDictionaryKey: appGroupInfoKey) as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }

    /// Suite used instead of the real settings while UI tests drive the app, so tests never
    /// change the user's preferences.
    static let uiTestingSuite = "com.ferree.proofsheet.uitesting"

    /// The shared defaults suite; falls back to standard defaults when no group is declared (e.g. unit tests).
    public static func defaults(in bundle: Bundle = .main) -> UserDefaults {
        if ProcessInfo.processInfo.arguments.contains("-ProofsheetUITesting"), let suite = UserDefaults(suiteName: uiTestingSuite) {
            return suite
        }
        if let id = appGroupIdentifier(in: bundle), let suite = UserDefaults(suiteName: id) {
            return suite
        }
        return .standard
    }
}

extension UserDefaults {
    /// KVO hook for the shared appearance key; UserDefaults KVO requires the property name to
    /// equal the defaults key. Lets the viewer see changes made in Quick Look.
    @objc public dynamic var appearance: String? { string(forKey: "appearance") }
}

/// Typed view of the settings in spec §13, stored in the App Group suite.
public struct ProofsheetSettings: Sendable, Equatable {
    public enum Appearance: String, Sendable, CaseIterable {
        case system, light, dark
    }

    public var appearance: Appearance = .system
    public var loadRemoteImagesInViewer = true
    public var loadRemoteImagesInQuickLook = false
    public var showFrontMatter = true
    public var renderMermaid = true
    public var renderMath = true
    // General (viewer)
    public var defaultZoom: Double = 1.0
    public var showSidebarInNewWindows = false
    public var reloadAutomatically = true
    /// Bundle identifier of the chosen editor; nil = system default.
    public var editorBundleIdentifier: String?
    public var askForEditorEachTime = false
    public var openEditorAtPosition = true
    // Printing (phase 6)
    public var printHeadersAndFooters = true
    public var printBackgrounds = true
    /// Export as HTML (spec §19.16): embed images as data: URIs; light and dark themes.
    public var exportHTMLEmbedImages = true
    public var exportHTMLLightAndDark = true
    public var printLightAppearance = true
    /// Default margins for documents never printed before: normal / narrow / wide.
    public var printMarginPreset = "normal"
    // Editor (phase 7, spec §18.3, §18.4)
    /// PostScript name of the editor font; empty = SF Mono.
    public var editorFontName = ""
    /// Editor font size in points; 0 = the system text size.
    public var editorFontSize: Double = 0
    public var editorContinueLists = true
    public var editorSyntaxColoring = true
    public var editorShowInvisibles = false
    // Folders (1.2, spec §19.1, §19.16)
    public var showFilesSidebarForFolders = true
    public var showIgnoredFiles = false
    /// Spotlight (spec §19.13): opened folders and files are searchable in Spotlight.
    public var spotlightIndexing = true
    /// Underline links that may not work on github.com while editing (spec §19.2).
    public var editorCheckLinks = true
    /// Folder for pasted and dropped images, relative to the document (spec §19.3).
    public var editorImageFolder = "images"
    /// Pasted bitmaps: "automatic" (PNG; JPEG for large photos), "png", or "original".
    public var editorPastedImageFormat = "automatic"
    /// Files sidebar order: "name", "dateModified" or "size"; folders above files.
    public var filesSortOrder = "name"
    public var filesFoldersFirst = true
    /// Folder windows: Files and Contents "stacked" in the sidebar, or in "columns" side by side.
    public var folderPaneLayout = "stacked"
    /// View ▸ Show Word Count, and the reading speed for reading time (spec §19.7).
    public var showWordCount = false
    public var readingWordsPerMinute = 230
    /// Markdown lint (spec §19.9): "off", "folders" (folder windows only) or "always".
    public var editorLint = "folders"
    /// Save while typing (spec §20.1). Off: explicit ⌘S, Save / Don't Save / Cancel, recovery copies.
    public var editorAutosave = false
    /// View ▸ Show Cursor in Preview (spec §20.2).
    public var showCursorInPreview = true

    public init() {}

    enum Key {
        static let appearance = "appearance"
        static let remoteImagesViewer = "loadRemoteImagesInViewer"
        static let remoteImagesQuickLook = "loadRemoteImagesInQuickLook"
        static let showFrontMatter = "showFrontMatter"
        static let renderMermaid = "renderMermaid"
        static let renderMath = "renderMath"
        static let defaultZoom = "defaultZoom"
        static let showSidebar = "showSidebarInNewWindows"
        static let reload = "reloadAutomatically"
        static let editor = "editorBundleIdentifier"
        static let askEditor = "askForEditorEachTime"
        static let editorPosition = "openEditorAtPosition"
        static let printHeaders = "printHeadersAndFooters"
        static let printBackgrounds = "printBackgrounds"
        static let exportHTMLEmbedImages = "exportHTMLEmbedImages"
        static let exportHTMLLightAndDark = "exportHTMLLightAndDark"
        static let printLight = "printLightAppearance"
        static let printMargins = "printMarginPreset"
        static let editorFont = "editorFontName"
        static let editorFontSize = "editorFontSize"
        static let editorLists = "editorContinueLists"
        static let editorColoring = "editorSyntaxColoring"
        static let editorInvisibles = "editorShowInvisibles"
        static let filesSidebar = "showFilesSidebarForFolders"
        static let ignoredFiles = "showIgnoredFiles"
        static let spotlightIndexing = "spotlightIndexing"
        static let checkLinks = "editorCheckLinks"
        static let imageFolder = "editorImageFolder"
        static let imageFormat = "editorPastedImageFormat"
        static let filesSort = "filesSortOrder"
        static let foldersFirst = "filesFoldersFirst"
        static let paneLayout = "folderPaneLayout"
        static let wordCount = "showWordCount"
        static let readingSpeed = "readingWordsPerMinute"
        static let lint = "editorLint"
        static let autosave = "editorAutosave"
        static let cursorInPreview = "showCursorInPreview"
    }

    public static func load(from defaults: UserDefaults = SharedSettings.defaults()) -> ProofsheetSettings {
        var settings = ProofsheetSettings()
        if let raw = defaults.string(forKey: Key.appearance), let value = Appearance(rawValue: raw) { settings.appearance = value }
        if defaults.object(forKey: Key.remoteImagesViewer) != nil { settings.loadRemoteImagesInViewer = defaults.bool(forKey: Key.remoteImagesViewer) }
        if defaults.object(forKey: Key.remoteImagesQuickLook) != nil { settings.loadRemoteImagesInQuickLook = defaults.bool(forKey: Key.remoteImagesQuickLook) }
        if defaults.object(forKey: Key.showFrontMatter) != nil { settings.showFrontMatter = defaults.bool(forKey: Key.showFrontMatter) }
        if defaults.object(forKey: Key.renderMermaid) != nil { settings.renderMermaid = defaults.bool(forKey: Key.renderMermaid) }
        if defaults.object(forKey: Key.renderMath) != nil { settings.renderMath = defaults.bool(forKey: Key.renderMath) }
        if defaults.object(forKey: Key.defaultZoom) != nil { settings.defaultZoom = min(4, max(0.5, defaults.double(forKey: Key.defaultZoom))) }
        if defaults.object(forKey: Key.showSidebar) != nil { settings.showSidebarInNewWindows = defaults.bool(forKey: Key.showSidebar) }
        if defaults.object(forKey: Key.reload) != nil { settings.reloadAutomatically = defaults.bool(forKey: Key.reload) }
        settings.editorBundleIdentifier = defaults.string(forKey: Key.editor)
        settings.askForEditorEachTime = defaults.bool(forKey: Key.askEditor)
        if defaults.object(forKey: Key.editorPosition) != nil { settings.openEditorAtPosition = defaults.bool(forKey: Key.editorPosition) }
        if defaults.object(forKey: Key.printHeaders) != nil { settings.printHeadersAndFooters = defaults.bool(forKey: Key.printHeaders) }
        if defaults.object(forKey: Key.printBackgrounds) != nil { settings.printBackgrounds = defaults.bool(forKey: Key.printBackgrounds) }
        if defaults.object(forKey: Key.exportHTMLEmbedImages) != nil { settings.exportHTMLEmbedImages = defaults.bool(forKey: Key.exportHTMLEmbedImages) }
        if defaults.object(forKey: Key.exportHTMLLightAndDark) != nil { settings.exportHTMLLightAndDark = defaults.bool(forKey: Key.exportHTMLLightAndDark) }
        if defaults.object(forKey: Key.printLight) != nil { settings.printLightAppearance = defaults.bool(forKey: Key.printLight) }
        if let preset = defaults.string(forKey: Key.printMargins) { settings.printMarginPreset = preset }
        settings.editorFontName = defaults.string(forKey: Key.editorFont) ?? ""
        if defaults.object(forKey: Key.editorFontSize) != nil { settings.editorFontSize = min(36, max(0, defaults.double(forKey: Key.editorFontSize))) }
        if defaults.object(forKey: Key.editorLists) != nil { settings.editorContinueLists = defaults.bool(forKey: Key.editorLists) }
        if defaults.object(forKey: Key.editorColoring) != nil { settings.editorSyntaxColoring = defaults.bool(forKey: Key.editorColoring) }
        settings.editorShowInvisibles = defaults.bool(forKey: Key.editorInvisibles)
        if defaults.object(forKey: Key.filesSidebar) != nil { settings.showFilesSidebarForFolders = defaults.bool(forKey: Key.filesSidebar) }
        settings.showIgnoredFiles = defaults.bool(forKey: Key.ignoredFiles)
        if defaults.object(forKey: Key.spotlightIndexing) != nil { settings.spotlightIndexing = defaults.bool(forKey: Key.spotlightIndexing) }
        if defaults.object(forKey: Key.checkLinks) != nil { settings.editorCheckLinks = defaults.bool(forKey: Key.checkLinks) }
        if let folder = defaults.string(forKey: Key.imageFolder), !folder.isEmpty { settings.editorImageFolder = folder }
        if let format = defaults.string(forKey: Key.imageFormat), ["automatic", "png", "original"].contains(format) { settings.editorPastedImageFormat = format }
        if let order = defaults.string(forKey: Key.filesSort), ["name", "dateModified", "size"].contains(order) { settings.filesSortOrder = order }
        if defaults.object(forKey: Key.foldersFirst) != nil { settings.filesFoldersFirst = defaults.bool(forKey: Key.foldersFirst) }
        if let layout = defaults.string(forKey: Key.paneLayout), ["stacked", "columns"].contains(layout) { settings.folderPaneLayout = layout }
        settings.showWordCount = defaults.bool(forKey: Key.wordCount)
        if defaults.object(forKey: Key.readingSpeed) != nil { settings.readingWordsPerMinute = min(1000, max(50, defaults.integer(forKey: Key.readingSpeed))) }
        if let lint = defaults.string(forKey: Key.lint), ["off", "folders", "always"].contains(lint) { settings.editorLint = lint }
        settings.editorAutosave = defaults.bool(forKey: Key.autosave)
        if defaults.object(forKey: Key.cursorInPreview) != nil { settings.showCursorInPreview = defaults.bool(forKey: Key.cursorInPreview) }
        return settings
    }

    public func save(to defaults: UserDefaults = SharedSettings.defaults()) {
        defaults.set(appearance.rawValue, forKey: Key.appearance)
        defaults.set(loadRemoteImagesInViewer, forKey: Key.remoteImagesViewer)
        defaults.set(loadRemoteImagesInQuickLook, forKey: Key.remoteImagesQuickLook)
        defaults.set(showFrontMatter, forKey: Key.showFrontMatter)
        defaults.set(renderMermaid, forKey: Key.renderMermaid)
        defaults.set(renderMath, forKey: Key.renderMath)
        defaults.set(defaultZoom, forKey: Key.defaultZoom)
        defaults.set(showSidebarInNewWindows, forKey: Key.showSidebar)
        defaults.set(reloadAutomatically, forKey: Key.reload)
        if let editorBundleIdentifier { defaults.set(editorBundleIdentifier, forKey: Key.editor) } else { defaults.removeObject(forKey: Key.editor) }
        defaults.set(askForEditorEachTime, forKey: Key.askEditor)
        defaults.set(openEditorAtPosition, forKey: Key.editorPosition)
        defaults.set(printHeadersAndFooters, forKey: Key.printHeaders)
        defaults.set(printBackgrounds, forKey: Key.printBackgrounds)
        defaults.set(exportHTMLEmbedImages, forKey: Key.exportHTMLEmbedImages)
        defaults.set(exportHTMLLightAndDark, forKey: Key.exportHTMLLightAndDark)
        defaults.set(printLightAppearance, forKey: Key.printLight)
        defaults.set(printMarginPreset, forKey: Key.printMargins)
        defaults.set(editorFontName, forKey: Key.editorFont)
        defaults.set(editorFontSize, forKey: Key.editorFontSize)
        defaults.set(editorContinueLists, forKey: Key.editorLists)
        defaults.set(editorSyntaxColoring, forKey: Key.editorColoring)
        defaults.set(editorShowInvisibles, forKey: Key.editorInvisibles)
        defaults.set(showFilesSidebarForFolders, forKey: Key.filesSidebar)
        defaults.set(showIgnoredFiles, forKey: Key.ignoredFiles)
        defaults.set(spotlightIndexing, forKey: Key.spotlightIndexing)
        defaults.set(editorCheckLinks, forKey: Key.checkLinks)
        defaults.set(editorImageFolder, forKey: Key.imageFolder)
        defaults.set(editorPastedImageFormat, forKey: Key.imageFormat)
        defaults.set(filesSortOrder, forKey: Key.filesSort)
        defaults.set(filesFoldersFirst, forKey: Key.foldersFirst)
        defaults.set(folderPaneLayout, forKey: Key.paneLayout)
        defaults.set(showWordCount, forKey: Key.wordCount)
        defaults.set(readingWordsPerMinute, forKey: Key.readingSpeed)
        defaults.set(editorLint, forKey: Key.lint)
        defaults.set(editorAutosave, forKey: Key.autosave)
        defaults.set(showCursorInPreview, forKey: Key.cursorInPreview)
    }

    /// Posted (on the main thread) when settings change through `save`.
    public static let didChangeNotification = Notification.Name("ProofsheetSettingsDidChange")
}
