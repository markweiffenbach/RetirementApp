import Foundation
import ZIPFoundation

/// Verweis auf eine einzelne Zelle, z. B. `Assumptions!$C$6`.
public struct CellReference: Hashable, Codable, Sendable {
    public let sheet: String
    public let address: String

    public init(sheet: String, address: String) {
        self.sheet = sheet
        self.address = address
    }

    /// Parst Formeltexte wie `'Updates-Log'!$B$5` oder `Assumptions!$C$6`. Bereiche werden ignoriert.
    public init?(formula: String) {
        let trimmed = formula.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bang = trimmed.lastIndex(of: "!") else { return nil }
        var sheetPart = String(trimmed[..<bang])
        let cellPart = String(trimmed[trimmed.index(after: bang)...]).replacingOccurrences(of: "$", with: "")
        if sheetPart.hasPrefix("'"), sheetPart.hasSuffix("'"), sheetPart.count >= 2 {
            sheetPart = String(sheetPart.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        guard !sheetPart.isEmpty, !cellPart.contains(":"), CellAddress(cellPart) != nil else { return nil }
        self.sheet = sheetPart
        self.address = cellPart.uppercased()
    }
}

/// Zerlegt `C6` in Spalte (1-basiert) und Zeile.
public struct CellAddress: Hashable, Sendable {
    public let column: Int
    public let row: Int

    public init?(_ address: String) {
        var letters = 0
        var column = 0
        var digits = ""
        for char in address.uppercased() {
            if let ascii = char.asciiValue, (65...90).contains(ascii), digits.isEmpty {
                column = column * 26 + Int(ascii - 64)
                letters += 1
            } else if char.isNumber {
                digits.append(char)
            } else {
                return nil
            }
        }
        guard letters > 0, let row = Int(digits), row > 0 else { return nil }
        self.column = column
        self.row = row
    }

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }

    public var columnLetters: String {
        var number = column
        var result = ""
        while number > 0 {
            let remainder = (number - 1) % 26
            result = String(Character(Unicode.Scalar(UInt8(65 + remainder)))) + result
            number = (number - 1) / 26
        }
        return result
    }

    public var string: String { columnLetters + String(row) }
}

public enum XLSXError: Error, LocalizedError {
    case notAnXLSX
    case missingPart(String)
    case sheetNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .notAnXLSX: return "Die Datei ist keine gültige Excel-Datei (.xlsx)."
        case .missingPart(let part): return "In der Excel-Datei fehlt der Bestandteil \(part)."
        case .sheetNotFound(let name): return "Das Tabellenblatt „\(name)“ wurde nicht gefunden."
        }
    }
}

/// Liest die Bestandteile einer .xlsx-Datei rein lokal (keine Netzwerkzugriffe).
public final class XLSXPackage {
    public let sheetNames: [String]
    /// Benannte Bereiche: Name → Formeltext (z. B. `Berechnung!$C$6`). Nur arbeitsmappenweite Namen.
    public let definedNameTexts: [(name: String, text: String)]
    let sharedStrings: [String]

    private let archive: Archive
    private let sheetPaths: [String: String]

    public convenience init(url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    public init(data: Data) throws {
        let archive: Archive
        do {
            archive = try Archive(data: data, accessMode: .read, pathEncoding: nil)
        } catch {
            throw XLSXError.notAnXLSX
        }
        self.archive = archive

        guard let workbookData = try XLSXPackage.read(archive, path: "xl/workbook.xml") else {
            throw XLSXError.notAnXLSX
        }
        let workbook = try XMLTreeBuilder.parse(workbookData)

        var relationships: [String: String] = [:]
        if let relsData = try XLSXPackage.read(archive, path: "xl/_rels/workbook.xml.rels") {
            let rels = try XMLTreeBuilder.parse(relsData)
            for rel in rels.descendants("Relationship") {
                guard let id = rel.attribute("Id"), let target = rel.attribute("Target") else { continue }
                relationships[id] = XLSXPackage.normalize(target: target)
            }
        }

        var names: [String] = []
        var paths: [String: String] = [:]
        for (index, sheet) in workbook.descendants("sheet").enumerated() {
            guard let name = sheet.attribute("name") else { continue }
            names.append(name)
            if let rid = sheet.attribute("id"), let path = relationships[rid] {
                paths[name] = path
            } else {
                paths[name] = "xl/worksheets/sheet\(index + 1).xml"
            }
        }
        self.sheetNames = names
        self.sheetPaths = paths

        definedNameTexts = workbook.descendants("definedName").compactMap { node in
            guard let name = node.attribute("name"), node.attribute("localSheetId") == nil,
                  !name.hasPrefix("_xlnm") else { return nil }
            return (name, node.text)
        }

        var strings: [String] = []
        if let sharedData = try XLSXPackage.read(archive, path: "xl/sharedStrings.xml") {
            let shared = try XMLTreeBuilder.parse(sharedData)
            for item in shared.children("si") {
                strings.append(item.descendants("t", excluding: ["rPh"]).map(\.text).joined())
            }
        }
        self.sharedStrings = strings
    }

    /// XML eines Tabellenblatts.
    func sheetData(named name: String) throws -> Data {
        guard let path = sheetPaths[name] else { throw XLSXError.sheetNotFound(name) }
        guard let data = try XLSXPackage.read(archive, path: path) else { throw XLSXError.missingPart(path) }
        return data
    }

    /// Rohdaten eines Bestandteils der Datei, z. B. `xl/charts/chart1.xml`.
    func part(_ path: String) throws -> Data? {
        try XLSXPackage.read(archive, path: path)
    }

    /// Diagramme, die auf einem Tabellenblatt eingebettet sind (Blatt → Zeichnung → Diagramm), mit der
    /// Zelle, an der sie verankert sind (0-basiert), von oben nach unten und links nach rechts sortiert.
    func charts(onSheet name: String) -> [(path: String, row: Int, column: Int)] {
        guard let sheetPath = sheetPaths[name] else { return [] }
        var charts: [(path: String, row: Int, column: Int)] = []
        for drawing in relatedParts(of: sheetPath, typeSuffix: "/drawing").map(\.target) {
            let targets = Dictionary(relatedParts(of: drawing, typeSuffix: "/chart").map { ($0.id, $0.target) },
                                     uniquingKeysWith: { first, _ in first })
            var placed: [(path: String, row: Int, column: Int)] = []
            if let data = try? XLSXPackage.read(archive, path: drawing), let root = try? XMLTreeBuilder.parse(data) {
                let anchors = root.children.filter { $0.name.hasSuffix("Anchor") }
                for anchor in anchors {
                    guard let id = anchor.descendants("chart").first?.attribute("id"), let path = targets[id] else { continue }
                    let from = anchor.child("from")
                    placed.append((path, Int(from?.child("row")?.text ?? "") ?? Int.max,
                                   Int(from?.child("col")?.text ?? "") ?? Int.max))
                }
            }
            placed.sort { ($0.row, $0.column) < ($1.row, $1.column) }
            charts.append(contentsOf: placed)
            let known = Set(placed.map(\.path))
            charts.append(contentsOf: targets.values.filter { !known.contains($0) }.sorted().map { ($0, Int.max, Int.max) })
        }
        return charts
    }

    /// Ziele der Beziehungen eines Bestandteils (aus `_rels/<datei>.rels`), gefiltert nach Beziehungstyp.
    private func relatedParts(of path: String, typeSuffix: String) -> [(id: String, target: String)] {
        let directory = (path as NSString).deletingLastPathComponent
        let file = (path as NSString).lastPathComponent
        let relsPath = directory + "/_rels/" + file + ".rels"
        guard let data = try? XLSXPackage.read(archive, path: relsPath),
              let root = try? XMLTreeBuilder.parse(data) else { return [] }
        return root.descendants("Relationship").compactMap { rel in
            guard let type = rel.attribute("Type"), type.hasSuffix(typeSuffix),
                  let target = rel.attribute("Target") else { return nil }
            return (rel.attribute("Id") ?? target, XLSXPackage.resolve(target: target, relativeTo: directory))
        }
    }

    static func resolve(target: String, relativeTo directory: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var components = directory.split(separator: "/").map(String.init)
        for component in target.split(separator: "/").map(String.init) {
            switch component {
            case "..": if !components.isEmpty { components.removeLast() }
            case ".": continue
            default: components.append(component)
            }
        }
        return components.joined(separator: "/")
    }

    private static func normalize(target: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        if target.hasPrefix("xl/") { return target }
        return "xl/" + target
    }

    private static func read(_ archive: Archive, path: String) throws -> Data? {
        let entry = archive[path] ?? archive.first { $0.path.lowercased() == path.lowercased() }
        guard let entry else { return nil }
        var data = Data()
        _ = try archive.extract(entry, skipCRC32: false) { chunk in data.append(chunk) }
        return data
    }
}
