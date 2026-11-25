import Foundation

/// Fehlerwerte wie in Excel (`#NV`, `#WERT!` …). Gespeichert wird der englische Code aus der Datei.
public enum FormulaError: String, Codable, Hashable, Sendable, Error {
    case na = "#N/A"
    case value = "#VALUE!"
    case ref = "#REF!"
    case div0 = "#DIV/0!"
    case num = "#NUM!"
    case name = "#NAME?"
    case null = "#NULL!"
    case circular = "#CIRCULAR!"

    public init(code: String) {
        self = FormulaError(rawValue: code.uppercased()) ?? .value
    }
}

/// Ein (zweidimensionales) Feld von Werten, z. B. das Ergebnis eines Bereichs oder einer Matrixformel.
public struct Matrix: Hashable, Sendable, Codable {
    public let rows: Int
    public let columns: Int
    public var items: [Value]

    public init(rows: Int, columns: Int, items: [Value]) {
        self.rows = rows
        self.columns = columns
        self.items = items
    }

    public init(rows: Int, columns: Int, repeating value: Value) {
        self.init(rows: rows, columns: columns, items: Array(repeating: value, count: rows * columns))
    }

    public subscript(row: Int, column: Int) -> Value {
        get { items[row * columns + column] }
        set { items[row * columns + column] = newValue }
    }

    /// Wert mit Excel-Broadcasting: Hat eine Dimension die Größe 1, gilt sie für alle Zeilen bzw. Spalten.
    func broadcast(row: Int, column: Int) -> Value {
        let r = rows == 1 ? 0 : row
        let c = columns == 1 ? 0 : column
        guard r < rows, c < columns else { return .error(.na) }
        return self[r, c]
    }
}

/// Wert einer Zelle oder eines Formel-Zwischenergebnisses.
public indirect enum Value: Hashable, Sendable {
    case number(Double)
    case string(String)
    case bool(Bool)
    case error(FormulaError)
    case empty
    case array(Matrix)

    public var isError: Bool {
        if case .error = self { return true }
        return false
    }

    public var isEmpty: Bool {
        if case .empty = self { return true }
        return false
    }

    /// Zahl, falls der Wert eine ist (keine Umwandlung von Text).
    public var number: Double? {
        switch self {
        case .number(let value): return value
        case .bool(let flag): return flag ? 1 : 0
        case .array(let matrix): return matrix.items.first?.number
        default: return nil
        }
    }

    public var string: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    /// Obere linke Zelle bei Feldern, sonst der Wert selbst.
    public var scalar: Value {
        if case .array(let matrix) = self { return matrix.items.first ?? .empty }
        return self
    }

    /// Text, wie Excel ihn beim Verketten mit `&` erzeugt (deutsche Schreibweise der Zahlen).
    public var concatenationText: String {
        switch self {
        case .number(let value): return NumberFormatter.general(value)
        case .string(let text): return text
        case .bool(let flag): return flag ? "WAHR" : "FALSCH"
        case .error(let error): return error.rawValue
        case .empty: return ""
        case .array(let matrix): return matrix.items.first?.concatenationText ?? ""
        }
    }

    /// Anzeige ohne Zahlenformat (z. B. für Fehlermeldungen und Tests).
    public var displayText: String { concatenationText }
}

extension Value {
    /// Zahl für Rechenoperationen: Leer = 0, Wahrheitswert = 0/1, Text wird – wenn möglich – als Zahl gelesen.
    func coercedNumber() -> Result<Double, FormulaError> {
        switch self {
        case .number(let value): return .success(value)
        case .bool(let flag): return .success(flag ? 1 : 0)
        case .empty: return .success(0)
        case .string(let text):
            if let number = Value.parseNumber(text) { return .success(number) }
            return .failure(.value)
        case .error(let error): return .failure(error)
        case .array(let matrix): return (matrix.items.first ?? .empty).coercedNumber()
        }
    }

    /// Wahrheitswert für Bedingungen.
    func coercedBool() -> Result<Bool, FormulaError> {
        switch self {
        case .bool(let flag): return .success(flag)
        case .number(let value): return .success(value != 0)
        case .empty: return .success(false)
        case .string(let text):
            switch text.uppercased() {
            case "TRUE", "WAHR": return .success(true)
            case "FALSE", "FALSCH": return .success(false)
            default: return .failure(.value)
            }
        case .error(let error): return .failure(error)
        case .array(let matrix): return (matrix.items.first ?? .empty).coercedBool()
        }
    }

    /// Liest Zahlen aus Text, in deutscher („1.234,5“) wie englischer („1234.5“) Schreibweise, auch mit „%“.
    static func parseNumber(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        var factor = 1.0
        if text.hasSuffix("%") {
            factor = 0.01
            text = String(text.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if let value = Double(text) { return value * factor }
        let hasComma = text.contains(","), hasDot = text.contains(".")
        if hasComma && hasDot {
            // Das zuletzt stehende Zeichen ist das Dezimaltrennzeichen
            let lastComma = text.lastIndex(of: ",")!, lastDot = text.lastIndex(of: ".")!
            if lastComma > lastDot {
                text = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                text = text.replacingOccurrences(of: ",", with: "")
            }
        } else if hasComma {
            text = text.replacingOccurrences(of: ",", with: ".")
        }
        return Double(text).map { $0 * factor }
    }
}

extension NumberFormatter {
    /// Zahl im Format „Standard“ (deutsch): bis zu 15 signifikante Stellen, Komma als Dezimaltrennzeichen.
    static func general(_ value: Double) -> String {
        guard value.isFinite else { return "#NUM!" }
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        var text = String(format: "%.15g", value)
        if text.contains("e") {
            text = String(format: "%.10E", value)
        }
        if text.contains("."), !text.contains("E") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text.replacingOccurrences(of: ".", with: ",")
    }
}
