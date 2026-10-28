import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Minimaler DOM-Knoten für die XML-Teile einer .xlsx-Datei.
final class XMLElementNode {
    let name: String
    let attributes: [String: String]
    var children: [XMLElementNode] = []
    var text: String = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// Attribut nach lokalem Namen (ignoriert Namespace-Präfixe wie `r:id`).
    func attribute(_ localName: String) -> String? {
        if let value = attributes[localName] { return value }
        for (key, value) in attributes where key.hasSuffix(":" + localName) {
            return value
        }
        return nil
    }

    func child(_ name: String) -> XMLElementNode? {
        children.first { $0.name == name }
    }

    func children(_ name: String) -> [XMLElementNode] {
        children.filter { $0.name == name }
    }

    /// Alle Nachfahren mit diesem Namen (Tiefensuche), optional ohne bestimmte Teilbäume.
    func descendants(_ name: String, excluding excluded: Set<String> = []) -> [XMLElementNode] {
        var result: [XMLElementNode] = []
        for child in children where !excluded.contains(child.name) {
            if child.name == name { result.append(child) }
            result.append(contentsOf: child.descendants(name, excluding: excluded))
        }
        return result
    }
}

enum XMLTreeError: Error, LocalizedError {
    case parseFailed(String)

    var errorDescription: String? {
        switch self {
        case .parseFailed(let detail): return "XML konnte nicht gelesen werden: \(detail)"
        }
    }
}

/// Baut aus XML-Daten einen einfachen Baum. Element-Namen sind lokale Namen (ohne Präfix).
final class XMLTreeBuilder: NSObject, XMLParserDelegate {
    private var stack: [XMLElementNode] = []
    private var root: XMLElementNode?

    static func parse(_ data: Data) throws -> XMLElementNode {
        let builder = XMLTreeBuilder()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else {
            throw XMLTreeError.parseFailed(parser.parserError?.localizedDescription ?? "unbekannter Fehler")
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let node = XMLElementNode(name: elementName, attributes: attributeDict)
        if let parent = stack.last {
            parent.children.append(node)
        } else {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }
}
