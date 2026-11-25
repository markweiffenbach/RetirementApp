import Foundation

/// Inhalt einer Zelle in der übersetzten Arbeitsmappe.
public enum CellContent: Hashable, Codable, Sendable {
    case constant(Value)
    /// Formel (Index in `WorkbookModel.formulas`).
    case formula(Int)
    /// Matrixformel, deren Ergebnis den Bereich `rows × columns` ab dieser Zelle füllt.
    case arrayFormula(Int, rows: Int, columns: Int)
    /// Teil des Ergebnisses einer Matrixformel in Zeile/Spalte `row`/`column`.
    case spill(row: Int, column: Int)
}

public struct CellModel: Hashable, Codable, Sendable {
    public let row: Int
    public let column: Int
    public var content: CellContent
    /// Index in `WorkbookModel.styles`.
    public let style: Int
    /// Wert, den Excel/Google Sheets zuletzt gespeichert hat (zum Abgleich).
    public let cached: Value

    public var isFormula: Bool {
        switch content {
        case .formula, .arrayFormula, .spill: return true
        case .constant: return false
        }
    }
}

/// Darstellungsrelevante Teile eines Zellformats.
public struct CellStyle: Hashable, Codable, Sendable {
    public var numberFormat: String
    public var bold: Bool
    public var fontSize: Double
    public var italic: Bool

    public static let standard = CellStyle(numberFormat: "General", bold: false, fontSize: 10, italic: false)
}

/// Gültigkeitsregel einer Eingabezelle (z. B. Auswahlliste „Ja,Nein“).
public struct DataValidation: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case list, decimal, whole, date, other
    }

    public let kind: Kind
    /// Bei Auswahllisten: die Einträge. Bei Zahlen: Unter- und Obergrenze (falls angegeben).
    public let options: [String]
    public let minimum: Double?
    public let maximum: Double?
    public let prompt: String
    /// Zellbereiche, für die die Regel gilt (Zeile/Spalte, 1-basiert, inklusive).
    public let areas: [CellArea]
}

public struct CellArea: Hashable, Codable, Sendable {
    public let sheet: Int
    public let top: Int
    public let left: Int
    public let bottom: Int
    public let right: Int

    public init(sheet: Int, top: Int, left: Int, bottom: Int, right: Int) {
        self.sheet = sheet
        self.top = min(top, bottom)
        self.left = min(left, right)
        self.bottom = max(top, bottom)
        self.right = max(left, right)
    }

    public var rows: Int { bottom - top + 1 }
    public var columns: Int { right - left + 1 }

    public func contains(row: Int, column: Int) -> Bool {
        row >= top && row <= bottom && column >= left && column <= right
    }
}

/// Ein Tabellenblatt mit dichtem Index (Zeile/Spalte → Zelle).
public struct SheetModel: Codable, Sendable {
    public let name: String
    public let rowCount: Int
    public let columnCount: Int
    public private(set) var cells: [CellModel]
    /// `slots[(row-1) * columnCount + (column-1)]` = Index in `cells` oder -1.
    private var slots: [Int32]
    public var validations: [DataValidation]

    public init(name: String, cells: [CellModel], validations: [DataValidation]) {
        self.name = name
        self.rowCount = cells.map(\.row).max() ?? 0
        self.columnCount = cells.map(\.column).max() ?? 0
        self.cells = cells
        self.validations = validations
        var slots = [Int32](repeating: -1, count: rowCount * columnCount)
        for (index, cell) in cells.enumerated() {
            slots[(cell.row - 1) * columnCount + (cell.column - 1)] = Int32(index)
        }
        self.slots = slots
    }

    public func cell(row: Int, column: Int) -> CellModel? {
        guard row >= 1, column >= 1, row <= rowCount, column <= columnCount else { return nil }
        let slot = slots[(row - 1) * columnCount + (column - 1)]
        return slot >= 0 ? cells[Int(slot)] : nil
    }

    func slotIndex(row: Int, column: Int) -> Int? {
        guard row >= 1, column >= 1, row <= rowCount, column <= columnCount else { return nil }
        return (row - 1) * columnCount + (column - 1)
    }

    func cellIndex(slot: Int) -> Int? {
        let index = slots[slot]
        return index >= 0 ? Int(index) : nil
    }

    mutating func setContent(_ content: CellContent, row: Int, column: Int) {
        guard let slot = slotIndex(row: row, column: column), let index = cellIndex(slot: slot) else { return }
        cells[index].content = content
    }

    /// Gültigkeitsregel für eine Zelle (die zuletzt angegebene gewinnt, wie in Excel).
    public func validation(row: Int, column: Int) -> DataValidation? {
        validations.last { rule in rule.areas.contains { $0.contains(row: row, column: column) } }
    }
}

/// Eine benannte Zelle oder ein benannter Bereich.
public struct DefinedName: Hashable, Codable, Sendable {
    public let name: String
    public let area: CellArea?
    /// Für Namen, die keine Zellen bezeichnen (z. B. Konstanten).
    public let constant: Value?
}

/// Vollständig übersetzte Arbeitsmappe: Werte, Formeln, Formate, Namen und Diagramme.
/// Wird nur auf dem Gerät gehalten.
public struct WorkbookModel: Codable, Sendable {
    /// Erhöhen, wenn sich das gespeicherte Format ändert (dann wird die .xlsx neu gelesen).
    public static let formatVersion = 1

    public let version: Int
    public let sheets: [SheetModel]
    public let formulas: [CompiledFormula]
    /// Formeltext je Formel-Index (für Fehlersuche und Anzeige), relativ zur ersten Zelle.
    public let formulaTexts: [String]
    public let names: [DefinedName]
    public let styles: [CellStyle]
    public let charts: [ChartSpec]
    public let importedAt: Date

    public init(sheets: [SheetModel], formulas: [CompiledFormula], formulaTexts: [String], names: [DefinedName],
                styles: [CellStyle], charts: [ChartSpec], importedAt: Date) {
        self.version = WorkbookModel.formatVersion
        self.sheets = sheets
        self.formulas = formulas
        self.formulaTexts = formulaTexts
        self.names = names
        self.styles = styles
        self.charts = charts
        self.importedAt = importedAt
    }

    public func sheetIndex(_ name: String) -> Int? {
        sheets.firstIndex { $0.name == name } ?? sheets.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func sheet(_ name: String) -> SheetModel? {
        sheetIndex(name).map { sheets[$0] }
    }

    public func definedName(_ name: String) -> DefinedName? {
        names.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func style(of cell: CellModel?) -> CellStyle {
        guard let cell, styles.indices.contains(cell.style) else { return .standard }
        return styles[cell.style]
    }

    /// Anzahl der Formelzellen (für Statusanzeigen).
    public var formulaCellCount: Int {
        sheets.reduce(0) { $0 + $1.cells.filter(\.isFormula).count }
    }
}

/// Adresse einer Zelle.
public struct CellKey: Hashable, Codable, Sendable, Comparable {
    public let sheet: Int
    public let row: Int
    public let column: Int

    public init(sheet: Int, row: Int, column: Int) {
        self.sheet = sheet
        self.row = row
        self.column = column
    }

    public static func < (lhs: CellKey, rhs: CellKey) -> Bool {
        (lhs.sheet, lhs.row, lhs.column) < (rhs.sheet, rhs.row, rhs.column)
    }

    /// z. B. „C7“.
    public var a1: String { CellAddress(column: column, row: row).string }
}

// MARK: - Codable für Werte

extension Value: Codable {
    private enum Kind: String, Codable {
        case n, s, b, e, x, a
    }

    private enum Keys: String, CodingKey {
        case k, v, r, c, i
    }

    public init(from decoder: Decoder) throws {
        // Kompakte Form: Zahl oder Text direkt
        if let single = try? decoder.singleValueContainer() {
            if let number = try? single.decode(Double.self) {
                self = .number(number)
                return
            }
            if let text = try? single.decode(String.self) {
                self = .string(text)
                return
            }
            if single.decodeNil() {
                self = .empty
                return
            }
        }
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(Kind.self, forKey: .k) {
        case .n: self = .number(try container.decode(Double.self, forKey: .v))
        case .s: self = .string(try container.decode(String.self, forKey: .v))
        case .b: self = .bool(try container.decode(Bool.self, forKey: .v))
        case .e: self = .error(try container.decode(FormulaError.self, forKey: .v))
        case .x: self = .empty
        case .a:
            self = .array(Matrix(rows: try container.decode(Int.self, forKey: .r),
                                 columns: try container.decode(Int.self, forKey: .c),
                                 items: try container.decode([Value].self, forKey: .i)))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .number(let number) where number.isFinite:
            var single = encoder.singleValueContainer()
            try single.encode(number)
        case .string(let text):
            var single = encoder.singleValueContainer()
            try single.encode(text)
        case .empty:
            var single = encoder.singleValueContainer()
            try single.encodeNil()
        case .number:
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(Kind.e, forKey: .k)
            try container.encode(FormulaError.num, forKey: .v)
        case .bool(let flag):
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(Kind.b, forKey: .k)
            try container.encode(flag, forKey: .v)
        case .error(let error):
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(Kind.e, forKey: .k)
            try container.encode(error, forKey: .v)
        case .array(let matrix):
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(Kind.a, forKey: .k)
            try container.encode(matrix.rows, forKey: .r)
            try container.encode(matrix.columns, forKey: .c)
            try container.encode(matrix.items, forKey: .i)
        }
    }
}

