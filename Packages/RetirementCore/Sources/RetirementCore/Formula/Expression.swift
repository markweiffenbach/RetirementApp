import Foundation

/// Bezug auf eine Zelle. Relative Zeilen/Spalten sind als Abstand zur Formelzelle gespeichert –
/// so teilen sich alle Zellen einer heruntergezogenen Formel denselben Ausdruck (wie R1C1-Schreibweise).
public struct CellTarget: Hashable, Codable, Sendable {
    /// Index des Tabellenblatts, `-1` = Blatt der Formelzelle.
    public var sheet: Int
    public var row: Int
    public var column: Int
    public var rowAbsolute: Bool
    public var columnAbsolute: Bool

    public init(sheet: Int, row: Int, column: Int, rowAbsolute: Bool, columnAbsolute: Bool) {
        self.sheet = sheet
        self.row = row
        self.column = column
        self.rowAbsolute = rowAbsolute
        self.columnAbsolute = columnAbsolute
    }

    /// Absoluter Bezug (z. B. aus einem benannten Bereich).
    public static func absolute(sheet: Int, row: Int, column: Int) -> CellTarget {
        CellTarget(sheet: sheet, row: row, column: column, rowAbsolute: true, columnAbsolute: true)
    }

    func resolve(_ context: EvaluationContext) -> (sheet: Int, row: Int, column: Int) {
        (sheet < 0 ? context.sheet : sheet,
         rowAbsolute ? row : context.row + row,
         columnAbsolute ? column : context.column + column)
    }
}

public enum UnaryOperator: String, Codable, Sendable {
    case negate = "-"
    case plus = "+"
    case percent = "%"
}

public enum BinaryOperator: String, Codable, Sendable {
    case add = "+", subtract = "-", multiply = "*", divide = "/", power = "^", concat = "&"
    case equal = "=", notEqual = "<>", less = "<", greater = ">", lessEqual = "<=", greaterEqual = ">="
}

/// Unterstützte Tabellenfunktionen. Unbekannte Funktionen liefern `#NAME?`.
public enum FunctionName: String, Codable, Sendable, CaseIterable {
    case IF, IFS, IFERROR, IFNA, AND, OR, NOT, XOR, CHOOSE, SWITCH
    case MAX, MIN, SUM, SUMPRODUCT, SUMIF, SUMIFS, COUNT, COUNTA, COUNTBLANK, COUNTIF, COUNTIFS
    case MINIFS, MAXIFS, AVERAGE, AVERAGEIF, MEDIAN, PERCENTILE, PERCENTILE_INC = "PERCENTILE.INC"
    case QUARTILE, STDEV, STDEV_S = "STDEV.S", STDEVP, STDEV_P = "STDEV.P", LARGE, SMALL
    case EXP, LN, LOG, LOG10, SQRT, ABS, ROUND, ROUNDUP, ROUNDDOWN, INT, TRUNC, MOD, POWER, SIGN
    case CEILING, FLOOR, PI
    case NORMSINV, NORM_S_INV = "NORM.S.INV", NORMINV, NORM_INV = "NORM.INV"
    case INDEX, MATCH, VLOOKUP, HLOOKUP, ROW, ROWS, COLUMN, COLUMNS, TRANSPOSE
    case N, ISNUMBER, ISTEXT, ISBLANK, ISERROR, ISERR, ISNA, ISLOGICAL, NA
    case DATE, YEAR, MONTH, DAY, EDATE, EOMONTH
    case TEXT, VALUE, LEFT, RIGHT, MID, LEN, UPPER, LOWER, TRIM, FIXED, CONCATENATE, CONCAT, TEXTJOIN, REPT
    case TRUE, FALSE
    case LET
}

/// Geparster Formelausdruck.
public indirect enum Expression: Hashable, Codable, Sendable {
    case number(Double)
    case string(String)
    case bool(Bool)
    case error(FormulaError)
    case missing
    case cell(CellTarget)
    case area(CellTarget, CellTarget)
    /// Variable aus `LET` (Index im Variablenspeicher der Formel).
    case local(Int)
    case unknownName(String)
    case unary(UnaryOperator, Expression)
    case binary(BinaryOperator, Expression, Expression)
    case call(FunctionName, [Expression])
    case unknownFunction(String, [Expression])
    case letBinding(slots: [Int], values: [Expression], body: Expression)
    case arrayLiteral(rows: Int, columns: Int, items: [Expression])
}

/// Eine übersetzte Formel samt Größe ihres Variablenspeichers (für `LET`).
public struct CompiledFormula: Hashable, Codable, Sendable {
    public let expression: Expression
    public let localCount: Int
}
