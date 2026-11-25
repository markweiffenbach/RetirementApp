import Foundation

/// Rechnet alle Formeln der Arbeitsmappe nach und vergleicht mit den in der Datei gespeicherten Ergebnissen.
/// So lässt sich prüfen, ob die App genau so rechnet wie Excel bzw. Google Sheets.
public struct ConsistencyReport: Sendable {
    public struct Mismatch: Sendable, Hashable {
        public let sheetName: String
        public let address: String
        public let formula: String
        public let appText: String
        public let fileText: String
    }

    public let checkedCells: Int
    public let mismatches: [Mismatch]
    /// Blätter mit Abweichungen und deren Anzahl.
    public let mismatchesBySheet: [String: Int]

    public var matches: Bool { mismatches.isEmpty }

    public var summary: String {
        if matches { return "Alle \(checkedCells) Formelzellen stimmen mit der Datei überein." }
        let sheets = mismatchesBySheet.sorted { $0.value > $1.value }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        return "\(mismatches.count) von \(checkedCells) Formelzellen weichen ab (\(sheets))."
    }
}

public enum ConsistencyCheck {
    /// Größte zulässige Abweichung: 1 Cent bei Beträgen bzw. relativ 1e-9.
    static func numbersMatch(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= max(0.01, 1e-9 * max(abs(a), abs(b)))
    }

    static func valuesMatch(_ computed: Value, _ stored: Value) -> Bool {
        switch (computed, stored) {
        case (.number(let a), .number(let b)): return numbersMatch(a, b)
        case (.string(let a), .string(let b)): return a == b
        case (.bool(let a), .bool(let b)): return a == b
        case (.error(let a), .error(let b)): return a == b || (a != .na && b != .na)
        case (.error(let error), .string(let text)), (.string(let text), .error(let error)):
            // Google Sheets speichert Fehler in Matrixformeln teils als Text („#N/A“)
            return FormulaError(rawValue: text) == error
        case (.empty, .empty): return true
        case (.empty, .string(let text)), (.string(let text), .empty): return text.isEmpty
        case (.empty, .number(let number)), (.number(let number), .empty): return number == 0
        case (.bool(let flag), .number(let number)), (.number(let number), .bool(let flag)):
            return (flag ? 1 : 0) == number
        default: return false
        }
    }

    public static func run(_ workbook: WorkbookModel, calculation: Calculation? = nil) -> ConsistencyReport {
        let calculation = calculation ?? Calculation(workbook: workbook)
        var checked = 0
        var mismatches: [ConsistencyReport.Mismatch] = []
        var bySheet: [String: Int] = [:]
        for (sheetIndex, sheet) in workbook.sheets.enumerated() {
            for cell in sheet.cells where cell.isFormula {
                checked += 1
                let computed = calculation.value(sheet: sheetIndex, row: cell.row, column: cell.column)
                guard !valuesMatch(computed, cell.cached) else { continue }
                bySheet[sheet.name, default: 0] += 1
                var formula = ""
                switch cell.content {
                case .formula(let index), .arrayFormula(let index, _, _):
                    formula = workbook.formulaTexts.indices.contains(index) ? workbook.formulaTexts[index] : ""
                case .spill(let row, let column):
                    formula = "(Teil der Matrixformel in \(CellAddress(column: column, row: row).string))"
                case .constant:
                    break
                }
                mismatches.append(.init(sheetName: sheet.name, address: CellAddress(column: cell.column, row: cell.row).string,
                                        formula: formula, appText: describe(computed), fileText: describe(cell.cached)))
            }
        }
        return ConsistencyReport(checkedCells: checked, mismatches: mismatches, mismatchesBySheet: bySheet)
    }

    static func describe(_ value: Value) -> String {
        switch value {
        case .number(let number): return String(number)
        case .string(let text): return "„\(text)“"
        case .bool(let flag): return flag ? "WAHR" : "FALSCH"
        case .error(let error): return error.rawValue
        case .empty: return "(leer)"
        case .array: return "(Feld)"
        }
    }
}
