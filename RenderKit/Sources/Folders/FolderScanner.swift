import Foundation

/// File extensions treated as Markdown everywhere (Files sidebar, link checking, opening).
public enum MarkdownFiles {
    public static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtext", "mdtxt"]
    public static func isMarkdown(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }
    public static func isMarkdown(name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return extensions.contains(name[name.index(after: dot)...].lowercased())
    }
}

/// The Markdown files of a folder and the folders that contain them (spec §19.1).
public struct FolderTree: Sendable, Equatable {
    public struct Node: Sendable, Equatable, Identifiable {
        public var name: String
        /// Relative to the root, `/`-separated ("" for the root itself).
        public var relativePath: String
        public var isDirectory: Bool
        /// Hidden, a skipped folder (node_modules…) or matched by `.gitignore`; only present
        /// when the scan was asked to show ignored files.
        public var isIgnored: Bool
        public var children: [Node]
        /// Files: modification date and size. Folders: their newest file and total size.
        public var modified: Date = .distantPast
        public var size: Int = 0
        public var id: String { relativePath }

        public init(name: String, relativePath: String, isDirectory: Bool, isIgnored: Bool = false, children: [Node] = [],
                    modified: Date = .distantPast, size: Int = 0) {
            self.name = name
            self.relativePath = relativePath
            self.isDirectory = isDirectory
            self.isIgnored = isIgnored
            self.children = children
            self.modified = modified
            self.size = size
        }
    }

    /// How the Files sidebar orders a folder's contents (spec §19.1; owner request).
    public enum SortOrder: String, Sendable, CaseIterable {
        case name, dateModified, size
    }

    /// The tree in another order; `foldersFirst` keeps folders above files at every level.
    public func sorted(by order: SortOrder, foldersFirst: Bool) -> FolderTree {
        var copy = self
        func sort(_ node: inout Node) {
            node.children.sort { a, b in
                if foldersFirst, a.isDirectory != b.isDirectory { return a.isDirectory }
                switch order {
                case .name: break
                case .dateModified where a.modified != b.modified: return a.modified > b.modified
                case .size where a.size != b.size: return a.size > b.size
                default: break
                }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            for index in node.children.indices where node.children[index].isDirectory { sort(&node.children[index]) }
        }
        sort(&copy.root)
        return copy
    }

    public var root: Node
    /// Markdown files found (after the limit).
    public var fileCount: Int
    /// More Markdown files existed than the limit allowed.
    public var isTruncated: Bool
    public var totalFileCount: Int

    /// Every Markdown file's relative path, in tree order.
    public var filePaths: [String] {
        var result: [String] = []
        func walk(_ node: Node) {
            if !node.isDirectory { result.append(node.relativePath) }
            node.children.forEach(walk)
        }
        walk(root)
        return result
    }
}

public enum FolderScanner {
    public struct Options: Sendable {
        public var showIgnored: Bool
        public var limit: Int
        public init(showIgnored: Bool = false, limit: Int = 20_000) {
            self.showIgnored = showIgnored
            self.limit = limit
        }
    }

    /// Folders skipped by default (shown dimmed with Show Ignored Files).
    public static let skippedFolderNames: Set<String> = ["node_modules", ".build", "DerivedData", "Pods", "vendor"]
    /// Never scanned, even with Show Ignored Files (huge and never contains documents).
    static let neverScanned: Set<String> = [".git"]

    private struct Entry {
        let path: String
        let ignored: Bool
        var modified: Date = .distantPast
        var size: Int = 0
    }

    /// Image files under `root` (relative paths), skipping hidden and dependency folders.
    /// Synchronous: call off the main thread.
    public static func imagePaths(in root: URL, limit: Int = 5_000) -> [String] {
        var found: [String] = []
        let rootPath = root.standardizedFileURL.path(percentEncoded: false)
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var visited = 0
        while let url = enumerator?.nextObject() as? URL, found.count < limit, visited < 100_000 {
            visited += 1
            if skippedFolderNames.contains(url.lastPathComponent) { enumerator?.skipDescendants(); continue }
            guard ImageInsertion.isImage(url) else { continue }
            let path = url.standardizedFileURL.path(percentEncoded: false)
            found.append(String(path.dropFirst(rootPath.hasSuffix("/") ? rootPath.count : rootPath.count + 1)))
        }
        return found
    }

    /// Scans `root` synchronously (call off the main thread). Symbolic links to folders are
    /// not followed (no cycles); links to files are listed.
    public static func scan(_ root: URL, options: Options = .init()) -> FolderTree {
        var files: [Entry] = []
        var ignore = GitIgnore()
        walk(root, relative: "", parentIgnored: false, ignore: &ignore, options: options, into: &files)

        // The first `limit` files alphabetically (Finder order) when there are too many.
        let total = files.count
        if files.count > options.limit {
            files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            files = Array(files.prefix(options.limit))
        }
        var tree = FolderTree(root: .init(name: root.lastPathComponent, relativePath: "", isDirectory: true, isIgnored: false, children: []),
                              fileCount: files.count, isTruncated: total > files.count, totalFileCount: total)
        for entry in files { insert(entry, into: &tree.root) }
        sort(&tree.root)
        markIgnoredFolders(&tree.root)
        return tree
    }

    private static func walk(_ directory: URL, relative: String, parentIgnored: Bool, ignore: inout GitIgnore,
                             options: Options, into files: inout [Entry]) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: []) else { return }
        // This folder's .gitignore applies to everything below it.
        if let gitignore = contents.first(where: { $0.lastPathComponent == ".gitignore" }),
           let data = try? Data(contentsOf: gitignore), let text = String(data: data, encoding: .utf8) {
            ignore.add(text, directory: relative)
        }
        for url in contents {
            let name = url.lastPathComponent
            guard !neverScanned.contains(name) else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory == true && values?.isSymbolicLink != true
            let path = relative.isEmpty ? name : relative + "/" + name
            let ignored = parentIgnored || name.hasPrefix(".") || (isDirectory && skippedFolderNames.contains(name))
                || ignore.isIgnored(path, isDirectory: isDirectory)
            if ignored && !options.showIgnored { continue }
            if isDirectory {
                walk(url, relative: path, parentIgnored: ignored, ignore: &ignore, options: options, into: &files)
            } else if MarkdownFiles.isMarkdown(name: name) {
                files.append(Entry(path: path, ignored: ignored, modified: values?.contentModificationDate ?? .distantPast, size: values?.fileSize ?? 0))
            }
        }
    }

    private static func insert(_ entry: Entry, into root: inout FolderTree.Node) {
        let components = entry.path.split(separator: "/").map(String.init)
        func place(_ node: inout FolderTree.Node, _ index: Int) {
            let name = components[index]
            let path = components[...index].joined(separator: "/")
            if index == components.count - 1 {
                node.children.append(.init(name: name, relativePath: path, isDirectory: false, isIgnored: entry.ignored, children: [],
                                           modified: entry.modified, size: entry.size))
                return
            }
            if let existing = node.children.firstIndex(where: { $0.isDirectory && $0.name == name }) {
                place(&node.children[existing], index + 1)
            } else {
                var folder = FolderTree.Node(name: name, relativePath: path, isDirectory: true, isIgnored: false, children: [])
                place(&folder, index + 1)
                node.children.append(folder)
            }
        }
        place(&root, 0)
    }

    /// Folders first, then files, each in Finder's order.
    private static func sort(_ node: inout FolderTree.Node) {
        node.children.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        for index in node.children.indices where node.children[index].isDirectory { sort(&node.children[index]) }
    }

    /// A folder is shown as ignored when everything in it is; it takes its newest file's date
    /// and its files' total size (for sorting).
    @discardableResult
    private static func markIgnoredFolders(_ node: inout FolderTree.Node) -> Bool {
        guard node.isDirectory else { return node.isIgnored }
        defer {
            // After the children are done, so nested folders count too.
            node.modified = node.children.map(\.modified).max() ?? .distantPast
            node.size = node.children.reduce(0) { $0 + $1.size }
        }
        var all = !node.children.isEmpty
        for index in node.children.indices where !markIgnoredFolders(&node.children[index]) { all = false }
        if !node.relativePath.isEmpty { node.isIgnored = all }
        return all
    }
}

extension FolderTree {
    /// The tree with these folders present even if empty (folders the user just made; the
    /// scanner only lists folders that hold Markdown files).
    public func inserting(folders: [String]) -> FolderTree {
        var copy = self
        for folder in folders.sorted() {
            let parts = folder.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { continue }
            func insert(into node: inout Node, depth: Int) {
                let path = parts[0...depth].joined(separator: "/")
                if let index = node.children.firstIndex(where: { $0.relativePath == path }) {
                    if depth + 1 < parts.count { insert(into: &node.children[index], depth: depth + 1) }
                } else {
                    var child = Node(name: parts[depth], relativePath: path, isDirectory: true, isIgnored: false, children: [])
                    if depth + 1 < parts.count { insert(into: &child, depth: depth + 1) }
                    node.children.append(child)
                    node.children.sort { $0.isDirectory != $1.isDirectory ? $0.isDirectory : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                }
            }
            insert(into: &copy.root, depth: 0)
        }
        return copy
    }
}
