import Foundation

/// Tiny namespace-aware DOM, enough for WebDAV multistatus responses.
final class XMLNode {
    let name: String       // local name, e.g. "href"
    let namespace: String  // e.g. "DAV:"
    var children: [XMLNode] = []
    var text = ""
    var attributes: [String: String] = [:]
    weak var parent: XMLNode?

    init(name: String, namespace: String) { self.name = name; self.namespace = namespace }

    func child(_ name: String) -> XMLNode? { children.first { $0.name == name } }
    func children(_ name: String) -> [XMLNode] { children.filter { $0.name == name } }
    /// Finds a descendant by a path of local names: node.find("propstat", "prop", "displayname")
    func find(_ path: String...) -> XMLNode? { find(path) }
    func find(_ path: [String]) -> XMLNode? {
        var cur: XMLNode? = self
        for p in path { cur = cur?.child(p) }
        return cur
    }
    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func parse(_ data: Data) -> XMLNode? {
        let b = Builder()
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = true
        p.delegate = b
        guard p.parse() else { return nil }
        return b.root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let n = XMLNode(name: elementName, namespace: namespaceURI ?? "")
            n.parent = stack.last
            n.attributes = attributeDict
            stack.last?.children.append(n)
            if root == nil { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            stack.last?.text += String(decoding: CDATABlock, as: UTF8.self)
        }
    }
}

/// One <response> of a 207 multistatus: href plus the properties that came back 200 OK.
struct DAVResponse {
    var href: String
    var status: Int?
    var props: [String: XMLNode]

    static func parseMultistatus(_ data: Data) -> [DAVResponse] {
        guard let root = XMLNode.parse(data), root.name == "multistatus" else { return [] }
        return root.children("response").compactMap { r in
            guard let href = r.child("href")?.trimmed else { return nil }
            var props: [String: XMLNode] = [:]
            for ps in r.children("propstat") {
                let code = ps.child("status").map { statusCode($0.trimmed) } ?? 200
                guard code == 200, let prop = ps.child("prop") else { continue }
                for p in prop.children { props[p.name] = p }
            }
            return DAVResponse(href: href, status: r.child("status").map { statusCode($0.trimmed) }, props: props)
        }
    }

    static func statusCode(_ line: String) -> Int {
        // "HTTP/1.1 200 OK"
        let parts = line.split(separator: " ")
        return parts.count >= 2 ? Int(parts[1]) ?? 0 : 0
    }
}
