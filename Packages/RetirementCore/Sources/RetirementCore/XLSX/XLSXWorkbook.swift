import Foundation
import ZIPFoundation

/// Ein Zellwert, wie er (zuletzt von Excel berechnet) in der Datei gespeichert ist.
public enum CellValue: Hashable, Codable, Sendable {
    case number(Double)
    case string(String)
    case bool(Bool)
    case error(String)

    public var number: Double? {
        switch self {
        case .number(let value): return value
        case .bool(let value): return value ? 1 : 0
        case .string(let text): return Double(text.replacingOccurrences(of: ",", with: "."))
        case .error: return nil
        }
    }

    public var text: String {
        switch self {
        case .number(let value): return String(value)
        case .string(let text): return text
        case .bool(let value): return value ? "WAHR" : "FALSCH"
        case .error(let code): return code
        }
    }
}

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

/// Verweis auf einen Zellbereich, z. B. `Assumptions!$H$5:$H$64` (benannte Bereiche).
public struct CellRangeReference: Hashable, Sendable {
    public let sheet: String
    public let start: CellAddress
    public let end: CellAddress

    public init?(formula: String) {
        let trimmed = formula.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bang = trimmed.lastIndex(of: "!") else { return nil }
        var sheetPart = String(trimmed[..<bang])
        let cellPart = String(trimmed[trimmed.index(after: bang)...]).replacingOccurrences(of: "$", with: "")
        if sheetPart.hasPrefix("'"), sheetPart.hasSuffix("'"), sheetPart.count >= 2 {
            sheetPart = String(sheetPart.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        let parts = cellPart.split(separator: ":").map(String.init)
        guard !sheetPart.isEmpty, parts.count == 2, let first = CellAddress(parts[0]),
              let second = CellAddress(parts[1]) else { return nil }
        self.sheet = sheetPart
        self.start = CellAddress(column: min(first.column, second.column), row: min(first.row, second.row))
        self.end = CellAddress(column: max(first.column, second.column), row: max(first.row, second.row))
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

/// Eine Tabelle mit ihren gespeicherten Zellwerten.
public struct XLSXSheet: Sendable {
    public let name: String
    public let cells: [String: CellValue]

    public subscript(_ address: String) -> CellValue? { cells[address.uppercased()] }

    public func value(column: Int, row: Int) -> CellValue? {
        cells[CellAddress(column: column, row: row).string]
    }

    public var maxRow: Int {
        cells.keys.compactMap { CellAddress($0)?.row }.max() ?? 0
    }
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

/// Liest .xlsx-Dateien rein lokal (keine Netzwerkzugriffe). Formeln werden nicht ausgewertet –
/// verwendet werden die von Excel zuletzt gespeicherten Ergebnisse.
public final class XLSXWorkbook {
    public let sheetNames: [String]
    public let definedNames: [String: CellReference]
    /// Benannte Bereiche (mehr als eine Zelle), z. B. `BAVYears`.
    public let definedRanges: [String: CellRangeReference]

    private let archive: Archive
    private let sheetPaths: [String: String]
    private let sharedStrings: [String]
    private var sheetCache: [String: XLSXSheet] = [:]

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

        guard let workbookData = try XLSXWorkbook.read(archive, path: "xl/workbook.xml") else {
            throw XLSXError.notAnXLSX
        }
        let workbook = try XMLTreeBuilder.parse(workbookData)

        var relationships: [String: String] = [:]
        if let relsData = try XLSXWorkbook.read(archive, path: "xl/_rels/workbook.xml.rels") {
            let rels = try XMLTreeBuilder.parse(relsData)
            for rel in rels.descendants("Relationship") {
                guard let id = rel.attribute("Id"), let target = rel.attribute("Target") else { continue }
                relationships[id] = XLSXWorkbook.normalize(target: target)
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

        var defined: [String: CellReference] = [:]
        var ranges: [String: CellRangeReference] = [:]
        for node in workbook.descendants("definedName") {
            guard let name = node.attribute("name"), node.attribute("localSheetId") == nil else { continue }
            if let reference = CellReference(formula: node.text) {
                defined[name] = reference
            } else if let range = CellRangeReference(formula: node.text) {
                ranges[name] = range
            }
        }
        self.definedNames = defined
        self.definedRanges = ranges

        var strings: [String] = []
        if let sharedData = try XLSXWorkbook.read(archive, path: "xl/sharedStrings.xml") {
            let shared = try XMLTreeBuilder.parse(sharedData)
            for item in shared.children("si") {
                strings.append(item.descendants("t", excluding: ["rPh"]).map(\.text).joined())
            }
        }
        self.sharedStrings = strings
    }

    public func sheet(named name: String) throws -> XLSXSheet {
        if let cached = sheetCache[name] { return cached }
        guard let path = sheetPaths[name] else { throw XLSXError.sheetNotFound(name) }
        guard let data = try XLSXWorkbook.read(archive, path: path) else { throw XLSXError.missingPart(path) }
        let root = try XMLTreeBuilder.parse(data)
        var cells: [String: CellValue] = [:]
        for cell in root.descendants("c") {
            guard let address = cell.attribute("r")?.uppercased() else { continue }
            if let value = parseCell(cell) { cells[address] = value }
        }
        let sheet = XLSXSheet(name: name, cells: cells)
        sheetCache[name] = sheet
        return sheet
    }

    public func value(at reference: CellReference) throws -> CellValue? {
        try sheet(named: reference.sheet)[reference.address]
    }

    /// Werte eines benannten Bereichs, zeilenweise von links oben nach rechts unten (leere Zellen = nil).
    public func values(inRange name: String) throws -> [CellValue?]? {
        guard let range = definedRanges[name], sheetPaths[range.sheet] != nil else { return nil }
        let table = try self.sheet(named: range.sheet)
        var result: [CellValue?] = []
        for row in range.start.row...range.end.row {
            for column in range.start.column...range.end.column {
                result.append(table.value(column: column, row: row))
            }
        }
        return result
    }

    /// Löst alle benannten Zellen auf (Name → zuletzt gespeicherter Wert).
    public func resolvedDefinedNames() throws -> [String: CellValue] {
        var result: [String: CellValue] = [:]
        for (name, reference) in definedNames {
            guard sheetPaths[reference.sheet] != nil else { continue }
            if let value = try value(at: reference) { result[name] = value }
        }
        return result
    }

    /// Rohdaten eines Bestandteils der Datei, z. B. `xl/charts/chart1.xml`.
    func part(_ path: String) throws -> Data? {
        try XLSXWorkbook.read(archive, path: path)
    }

    /// Pfade der Diagramme, die auf einem Tabellenblatt eingebettet sind (Blatt → Zeichnung → Diagramm).
    func chartPaths(onSheet name: String) -> [String] {
        guard let sheetPath = sheetPaths[name] else { return [] }
        var charts: [String] = []
        for drawing in relatedParts(of: sheetPath, typeSuffix: "/drawing").map(\.target) {
            let targets = Dictionary(relatedParts(of: drawing, typeSuffix: "/chart").map { ($0.id, $0.target) },
                                     uniquingKeysWith: { first, _ in first })
            // Reihenfolge wie auf dem Blatt: von oben nach unten, dann von links nach rechts
            var placed: [(row: Int, column: Int, path: String)] = []
            if let data = try? XLSXWorkbook.read(archive, path: drawing), let root = try? XMLTreeBuilder.parse(data) {
                let anchors = root.children.filter { $0.name.hasSuffix("Anchor") }
                for anchor in anchors {
                    guard let id = anchor.descendants("chart").first?.attribute("id"), let path = targets[id] else { continue }
                    let from = anchor.child("from")
                    placed.append((Int(from?.child("row")?.text ?? "") ?? Int.max,
                                   Int(from?.child("col")?.text ?? "") ?? Int.max, path))
                }
            }
            let ordered = placed.sorted { ($0.row, $0.column) < ($1.row, $1.column) }.map(\.path)
            charts.append(contentsOf: ordered)
            charts.append(contentsOf: targets.values.filter { !ordered.contains($0) }.sorted())
        }
        return charts
    }

    /// Ziele der Beziehungen eines Bestandteils (aus `_rels/<datei>.rels`), gefiltert nach Beziehungstyp.
    private func relatedParts(of path: String, typeSuffix: String) -> [(id: String, target: String)] {
        let directory = (path as NSString).deletingLastPathComponent
        let file = (path as NSString).lastPathComponent
        let relsPath = directory + "/_rels/" + file + ".rels"
        guard let data = try? XLSXWorkbook.read(archive, path: relsPath),
              let root = try? XMLTreeBuilder.parse(data) else { return [] }
        return root.descendants("Relationship").compactMap { rel in
            guard let type = rel.attribute("Type"), type.hasSuffix(typeSuffix),
                  let target = rel.attribute("Target") else { return nil }
            return (rel.attribute("Id") ?? target, XLSXWorkbook.resolve(target: target, relativeTo: directory))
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

    private func parseCell(_ cell: XMLElementNode) -> CellValue? {
        let type = cell.attribute("t") ?? "n"
        switch type {
        case "inlineStr":
            guard let inline = cell.child("is") else { return nil }
            return .string(inline.descendants("t", excluding: ["rPh"]).map(\.text).joined())
        case "s":
            guard let raw = cell.child("v")?.text, let index = Int(raw.trimmingCharacters(in: .whitespaces)),
                  sharedStrings.indices.contains(index) else { return nil }
            return .string(sharedStrings[index])
        case "str":
            guard let raw = cell.child("v")?.text else { return nil }
            return .string(raw)
        case "b":
            guard let raw = cell.child("v")?.text else { return nil }
            return .bool(raw.trimmingCharacters(in: .whitespaces) == "1")
        case "e":
            return .error(cell.child("v")?.text ?? "#FEHLER")
        default:
            guard let raw = cell.child("v")?.text.trimmingCharacters(in: .whitespacesAndNewlines),
                  let number = Double(raw) else { return nil }
            return .number(number)
        }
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

    /// Excel-Seriennummer (1900-System) → Datum.
    public static func date(fromSerial serial: Double) -> Date {
        let base = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
                                  year: 1899, month: 12, day: 30).date!
        return base.addingTimeInterval(serial * 86_400)
    }
}
