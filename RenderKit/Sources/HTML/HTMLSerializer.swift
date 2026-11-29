import Foundation

/// Serializes the DOM the way GitHub's pipeline does: text escapes `& < >`,
/// attribute values escape `& < > "`, void elements have no end tag and no
/// trailing slash, and empty attributes are written as `name=""`.
enum HTMLSerializer {
    static func serialize(_ node: HTMLNode) -> String {
        var out = ""
        out.reserveCapacity(4096)
        write(node, into: &out)
        return out
    }

    static func serializeChildren(_ node: HTMLNode) -> String {
        var out = ""
        for child in node.children { write(child, into: &out) }
        return out
    }

    private static func write(_ node: HTMLNode, into out: inout String) {
        switch node.kind {
        case .fragment:
            for child in node.children { write(child, into: &out) }
        case .text:
            if let parent = node.parent, parent.isElement, ["script", "style"].contains(parent.name) {
                out += node.text
            } else {
                escapeText(node.text, into: &out)
            }
        case .element:
            out += "<"
            out += node.name
            for attribute in node.attributes {
                out += " "
                out += attribute.name
                out += "=\""
                escapeAttribute(attribute.value, into: &out)
                out += "\""
            }
            out += ">"
            if TreeBuilder.voidElements.contains(node.name) { return }
            for child in node.children { write(child, into: &out) }
            out += "</"
            out += node.name
            out += ">"
        }
    }

    static func escapeText(_ text: String, into out: inout String) {
        for c in text.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            default: out.unicodeScalars.append(c)
            }
        }
    }

    static func escapeAttribute(_ text: String, into out: inout String) {
        for c in text.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.unicodeScalars.append(c)
            }
        }
    }

    static func escapedText(_ text: String) -> String {
        var out = ""
        escapeText(text, into: &out)
        return out
    }

    static func escapedAttribute(_ text: String) -> String {
        var out = ""
        escapeAttribute(text, into: &out)
        return out
    }
}
