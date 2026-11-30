import Foundation

/// Minimal mutable DOM used by the post-processing pipeline.
///
/// Only elements and text are represented; comments, doctypes and processing
/// instructions are dropped by the parser (GitHub's sanitizer drops them too).
final class HTMLNode {
    enum Kind { case fragment, element, text }

    /// Internal markers attached before sanitizing so trusted filters can find
    /// cmark-generated structures after untrusted attributes are stripped.
    struct Marks: OptionSet {
        let rawValue: UInt8
        static let footnoteReference = Marks(rawValue: 1 << 0)
        static let footnoteSection = Marks(rawValue: 1 << 1)
        static let footnoteBackref = Marks(rawValue: 1 << 2)
    }

    let kind: Kind
    var name: String
    var attributes: [(name: String, value: String)]
    var text: String
    private(set) var children: [HTMLNode] = []
    private(set) weak var parent: HTMLNode?
    var marks: Marks = []
    /// Original `id` recorded before sanitizing, for cmark-generated nodes whose
    /// id case GitHub preserves (footnote definitions).
    var preservedID: String?
    /// Set by the parser when an end tag (rather than an implied close or EOF) closed this element.
    var explicitlyClosed = false
    /// 1-based source line recorded from cmark's data-sourcepos before sanitizing (all blocks;
    /// headings use it for Open in Editor, top-level blocks for Edit mode's linked scrolling).
    var sourceLine: Int?

    init(kind: Kind, name: String = "", attributes: [(name: String, value: String)] = [], text: String = "") {
        self.kind = kind
        self.name = name
        self.attributes = attributes
        self.text = text
    }

    static func fragment() -> HTMLNode { HTMLNode(kind: .fragment) }
    static func element(_ name: String, _ attributes: [(name: String, value: String)] = [], children: [HTMLNode] = []) -> HTMLNode {
        let node = HTMLNode(kind: .element, name: name, attributes: attributes)
        for child in children { node.append(child) }
        return node
    }
    static func text(_ value: String) -> HTMLNode { HTMLNode(kind: .text, text: value) }

    var isElement: Bool { kind == .element }
    var isText: Bool { kind == .text }

    // MARK: Attributes

    func attribute(_ name: String) -> String? {
        attributes.first(where: { $0.name == name })?.value
    }

    func hasAttribute(_ name: String) -> Bool { attributes.contains(where: { $0.name == name }) }

    func setAttribute(_ name: String, _ value: String) {
        if let index = attributes.firstIndex(where: { $0.name == name }) {
            attributes[index].value = value
        } else {
            attributes.append((name, value))
        }
    }

    func removeAttribute(_ name: String) {
        attributes.removeAll(where: { $0.name == name })
    }

    // MARK: Tree

    func append(_ child: HTMLNode) {
        child.detach()
        child.parent = self
        children.append(child)
    }

    func insert(_ child: HTMLNode, at index: Int) {
        child.detach()
        child.parent = self
        children.insert(child, at: index)
    }

    func insert(_ child: HTMLNode, before reference: HTMLNode) {
        guard let index = children.firstIndex(where: { $0 === reference }) else { append(child); return }
        insert(child, at: index)
    }

    func insert(_ child: HTMLNode, after reference: HTMLNode) {
        guard let index = children.firstIndex(where: { $0 === reference }) else { append(child); return }
        insert(child, at: index + 1)
    }

    func detach() {
        guard let parent else { return }
        if let index = parent.children.firstIndex(where: { $0 === self }) {
            parent.children.remove(at: index)
        }
        self.parent = nil
    }

    /// Replaces this node with the given nodes in its parent (one splice, so
    /// replacing many siblings of a large parent stays linear overall).
    func replace(with nodes: [HTMLNode]) {
        guard let parent, let index = parent.children.firstIndex(where: { $0 === self }) else { return }
        for node in nodes where node !== self {
            if node.parent === parent {
                // Moving a sibling: fall back to the simple path.
                detach()
                for (offset, n) in nodes.enumerated() { parent.insert(n, at: index + offset) }
                return
            }
            node.detach()
            node.parent = parent
        }
        self.parent = nil
        parent.children.replaceSubrange(index...index, with: nodes)
    }

    /// Replaces this element with its children.
    func unwrap() {
        let moved = children
        children.removeAll()
        replace(with: moved)
    }

    func removeAllChildren() {
        for child in children { child.parent = nil }
        children.removeAll()
    }

    var index: Int? { parent?.children.firstIndex(where: { $0 === self }) }
    var previousSibling: HTMLNode? {
        guard let parent, let i = index, i > 0 else { return nil }
        return parent.children[i - 1]
    }
    var nextSibling: HTMLNode? {
        guard let parent, let i = index, i + 1 < parent.children.count else { return nil }
        return parent.children[i + 1]
    }

    var ancestors: [HTMLNode] {
        var result: [HTMLNode] = []
        var node = parent
        while let current = node { result.append(current); node = current.parent }
        return result
    }

    /// Whether any ancestor (not self) has one of the given element names.
    func hasAncestor(_ names: Set<String>) -> Bool {
        var node = parent
        while let current = node {
            if current.isElement && names.contains(current.name) { return true }
            node = current.parent
        }
        return false
    }

    var textContent: String {
        switch kind {
        case .text: return text
        case .element, .fragment: return children.map(\.textContent).joined()
        }
    }

    /// Pre-order traversal snapshot (safe to mutate the tree while iterating).
    func descendants() -> [HTMLNode] {
        var result: [HTMLNode] = []
        func walk(_ node: HTMLNode) {
            for child in node.children {
                result.append(child)
                walk(child)
            }
        }
        walk(self)
        return result
    }

    func elements(named names: Set<String>) -> [HTMLNode] {
        descendants().filter { $0.isElement && names.contains($0.name) }
    }

    func elements(named name: String) -> [HTMLNode] { elements(named: [name]) }

    func clone() -> HTMLNode {
        let copy = HTMLNode(kind: kind, name: name, attributes: attributes, text: text)
        copy.marks = marks
        copy.preservedID = preservedID
        for child in children { copy.append(child.clone()) }
        return copy
    }
}
