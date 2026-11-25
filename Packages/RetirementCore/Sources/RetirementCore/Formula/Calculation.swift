import Foundation

/// Position der Zelle, deren Formel gerade ausgewertet wird.
public struct EvaluationContext: Sendable {
    public let sheet: Int
    public let row: Int
    public let column: Int
}

/// Ersetzt den Wert einer Zelle, aber nur für Formeln in bestimmten Zeilen eines Blatts –
/// z. B. eine andere Rendite nur in den Crash-Jahren des Blatts „Simulation“.
public struct ContextualOverride: Sendable {
    public let target: CellKey
    public let contextSheet: Int
    public let contextRows: Set<Int>
    public let value: Value

    public init(target: CellKey, contextSheet: Int, contextRows: Set<Int>, value: Value) {
        self.target = target
        self.contextSheet = contextSheet
        self.contextRows = contextRows
        self.value = value
    }
}

/// Rechnet die Formeln einer Arbeitsmappe aus – bei Bedarf mit geänderten Eingaben.
/// Ergebnisse werden zwischengespeichert; eine Instanz gehört zu genau einem Satz von Eingaben.
/// Nicht threadsicher: jede Instanz nur aus einem Thread verwenden.
public final class Calculation {
    public let workbook: WorkbookModel
    public let overrides: [CellKey: Value]
    private let contextual: [CellKey: [ContextualOverride]]

    private var memo: [[Value?]]
    private var state: [[UInt8]] // 0 = offen, 1 = in Arbeit
    private var arrayResults: [CellKey: Matrix] = [:]
    /// Bereits gelesene größere Bereiche (dieselben Bereiche kommen in vielen Zeilen vor).
    private var rangeCache: [CellArea: Matrix] = [:]
    private(set) public var evaluatedCells = 0

    public init(workbook: WorkbookModel, overrides: [CellKey: Value] = [:],
                contextualOverrides: [ContextualOverride] = []) {
        self.workbook = workbook
        self.overrides = overrides
        self.contextual = Dictionary(grouping: contextualOverrides, by: \.target)
        memo = workbook.sheets.map { [Value?](repeating: nil, count: $0.rowCount * $0.columnCount) }
        state = workbook.sheets.map { [UInt8](repeating: 0, count: $0.rowCount * $0.columnCount) }
    }

    // MARK: - Öffentliche Abfragen

    /// Wert einer Zelle (berechnet, falls es eine Formel ist).
    public func value(sheet: Int, row: Int, column: Int) -> Value {
        if !overrides.isEmpty, let override = overrides[CellKey(sheet: sheet, row: row, column: column)] {
            return override
        }
        guard workbook.sheets.indices.contains(sheet) else { return .error(.ref) }
        let model = workbook.sheets[sheet]
        guard let slot = model.slotIndex(row: row, column: column), let index = model.cellIndex(slot: slot) else {
            return .empty
        }
        let cell = model.cells[index]
        switch cell.content {
        case .constant(let value):
            return value
        default:
            break
        }
        if let cached = memo[sheet][slot] { return cached }
        if state[sheet][slot] == 1 { return .error(.circular) }
        state[sheet][slot] = 1
        let result = compute(cell, sheet: sheet)
        state[sheet][slot] = 0
        memo[sheet][slot] = result
        evaluatedCells += 1
        return result
    }

    public func value(_ key: CellKey) -> Value {
        value(sheet: key.sheet, row: key.row, column: key.column)
    }

    /// Wert über den Blattnamen und eine A1-Adresse, z. B. `value("Dashboard", "B12")`.
    public func value(_ sheetName: String, _ address: String) -> Value {
        guard let sheet = workbook.sheetIndex(sheetName), let cell = CellAddress(address) else { return .error(.ref) }
        return value(sheet: sheet, row: cell.row, column: cell.column)
    }

    /// Wert eines benannten Bereichs (bei Bereichen die obere linke Zelle).
    public func value(named name: String) -> Value? {
        guard let defined = workbook.definedName(name) else { return nil }
        if let area = defined.area { return value(sheet: area.sheet, row: area.top, column: area.left) }
        return defined.constant
    }

    /// Angezeigter Text einer Zelle mit ihrem Zahlenformat.
    public func displayText(sheet: Int, row: Int, column: Int) -> String {
        let cell = workbook.sheets[sheet].cell(row: row, column: column)
        let style = workbook.style(of: cell)
        return NumberFormat.display(value(sheet: sheet, row: row, column: column), code: style.numberFormat)
    }

    // MARK: - Zellen berechnen

    private func compute(_ cell: CellModel, sheet: Int) -> Value {
        let context = EvaluationContext(sheet: sheet, row: cell.row, column: cell.column)
        switch cell.content {
        case .constant(let value):
            return value
        case .formula(let index):
            return finalize(run(index, context: context))
        case .arrayFormula(let index, _, _):
            let result = run(index, context: context)
            if case .array(let matrix) = result {
                arrayResults[CellKey(sheet: sheet, row: cell.row, column: cell.column)] = matrix
                return finalize(matrix.items.first ?? .empty)
            }
            return finalize(result)
        case .spill(let masterRow, let masterColumn):
            // Ergebnis der Matrixformel berechnen und das passende Element nehmen
            let master = value(sheet: sheet, row: masterRow, column: masterColumn)
            guard let matrix = arrayResults[CellKey(sheet: sheet, row: masterRow, column: masterColumn)] else {
                // Ergebnis war kein Feld: Excel wiederholt Einzelwerte nicht, sondern zeigt #NV
                return master.isError ? master : .error(.na)
            }
            return finalize(matrix.broadcast(row: cell.row - masterRow, column: cell.column - masterColumn))
        }
    }

    private func finalize(_ value: Value) -> Value {
        switch value {
        case .array(let matrix): return finalize(matrix.items.first ?? .empty)
        case .number(let number) where !number.isFinite: return .error(.num)
        default: return value
        }
    }

    private func run(_ index: Int, context: EvaluationContext) -> Value {
        guard workbook.formulas.indices.contains(index) else { return .error(.ref) }
        let formula = workbook.formulas[index]
        var locals = [Value](repeating: .empty, count: formula.localCount)
        return evaluate(formula.expression, context, &locals)
    }

    // MARK: - Ausdrücke

    /// Ergebnis eines Teilausdrucks: Wert oder (für Funktionen wie INDEX, ROW, ROWS) ein Bezug.
    enum Operand {
        case value(Value)
        case reference(CellArea)
    }

    func evaluate(_ expression: Expression, _ context: EvaluationContext, _ locals: inout [Value]) -> Value {
        switch expression {
        case .number(let number): return .number(number)
        case .string(let text): return .string(text)
        case .bool(let flag): return .bool(flag)
        case .error(let error): return .error(error)
        case .missing: return .empty
        case .cell(let target):
            let resolved = target.resolve(context)
            return dereference(sheet: resolved.sheet, row: resolved.row, column: resolved.column, context: context)
        case .area(let start, let end):
            return .array(materialize(area(start, end, context)))
        case .local(let slot):
            return locals.indices.contains(slot) ? locals[slot] : .error(.name)
        case .unknownName:
            return .error(.name)
        case .unary(let op, let operand):
            let value = evaluate(operand, context, &locals)
            return Calculation.map(value) { item in
                switch item.coercedNumber() {
                case .failure(let error): return .error(error)
                case .success(let number):
                    switch op {
                    case .negate: return .number(-number)
                    case .plus: return item.isEmpty ? .number(0) : (item.number != nil ? .number(number) : item)
                    case .percent: return .number(number / 100)
                    }
                }
            }
        case .binary(let op, let lhs, let rhs):
            let left = evaluate(lhs, context, &locals)
            let right = evaluate(rhs, context, &locals)
            return Calculation.zip(left, right) { Calculation.binary(op, $0, $1) }
        case .call(let function, let arguments):
            return call(function, arguments, context, &locals)
        case .unknownFunction:
            return .error(.name)
        case .letBinding(let slots, let values, let body):
            for (slot, valueExpression) in Swift.zip(slots, values) {
                let value = evaluate(valueExpression, context, &locals)
                if locals.indices.contains(slot) { locals[slot] = value }
            }
            return evaluate(body, context, &locals)
        case .arrayLiteral(let rows, let columns, let items):
            var values: [Value] = []
            values.reserveCapacity(items.count)
            for item in items { values.append(evaluate(item, context, &locals)) }
            return .array(Matrix(rows: rows, columns: columns, items: values))
        }
    }

    /// Wie `evaluate`, liefert Zellbezüge aber als Bezug statt als Wert.
    func operand(_ expression: Expression, _ context: EvaluationContext, _ locals: inout [Value]) -> Operand {
        switch expression {
        case .cell(let target):
            let resolved = target.resolve(context)
            return .reference(CellArea(sheet: resolved.sheet, top: resolved.row, left: resolved.column,
                                       bottom: resolved.row, right: resolved.column))
        case .area(let start, let end):
            return .reference(area(start, end, context))
        case .call(.INDEX, let arguments):
            if let reference = indexReference(arguments, context, &locals) { return .reference(reference) }
            return .value(evaluate(expression, context, &locals))
        default:
            return .value(evaluate(expression, context, &locals))
        }
    }

    func area(_ start: CellTarget, _ end: CellTarget, _ context: EvaluationContext) -> CellArea {
        let a = start.resolve(context)
        let b = end.resolve(context)
        return CellArea(sheet: a.sheet, top: a.row, left: a.column, bottom: b.row, right: b.column)
    }

    func dereference(sheet: Int, row: Int, column: Int, context: EvaluationContext) -> Value {
        if !contextual.isEmpty, let rules = contextual[CellKey(sheet: sheet, row: row, column: column)] {
            for rule in rules where rule.contextSheet == context.sheet && rule.contextRows.contains(context.row) {
                return rule.value
            }
        }
        return value(sheet: sheet, row: row, column: column)
    }

    func materialize(_ area: CellArea) -> Matrix {
        let size = area.rows * area.columns
        if size > 8, let cached = rangeCache[area] { return cached }
        var items: [Value] = []
        items.reserveCapacity(area.rows * area.columns)
        for row in area.top...area.bottom {
            for column in area.left...area.right {
                items.append(value(sheet: area.sheet, row: row, column: column))
            }
        }
        let matrix = Matrix(rows: area.rows, columns: area.columns, items: items)
        if size > 8 { rangeCache[area] = matrix }
        return matrix
    }

    // MARK: - Elementweise Verarbeitung von Feldern

    static func map(_ value: Value, _ transform: (Value) -> Value) -> Value {
        if case .array(let matrix) = value {
            return .array(Matrix(rows: matrix.rows, columns: matrix.columns, items: matrix.items.map(transform)))
        }
        return transform(value)
    }

    static func zip(_ lhs: Value, _ rhs: Value, _ combine: (Value, Value) -> Value) -> Value {
        switch (lhs, rhs) {
        case (.array(let a), .array(let b)):
            if a.rows == 1 && a.columns == 1 { return zip(a.items[0], rhs, combine) }
            if b.rows == 1 && b.columns == 1 { return zip(lhs, b.items[0], combine) }
            let rows = max(a.rows, b.rows), columns = max(a.columns, b.columns)
            var items: [Value] = []
            items.reserveCapacity(rows * columns)
            for row in 0..<rows {
                for column in 0..<columns {
                    items.append(combine(a.broadcast(row: row, column: column), b.broadcast(row: row, column: column)))
                }
            }
            return .array(Matrix(rows: rows, columns: columns, items: items))
        case (.array(let a), _):
            if a.rows == 1 && a.columns == 1 { return combine(a.items[0], rhs) }
            return .array(Matrix(rows: a.rows, columns: a.columns, items: a.items.map { combine($0, rhs) }))
        case (_, .array(let b)):
            if b.rows == 1 && b.columns == 1 { return combine(lhs, b.items[0]) }
            return .array(Matrix(rows: b.rows, columns: b.columns, items: b.items.map { combine(lhs, $0) }))
        default:
            return combine(lhs, rhs)
        }
    }

    // MARK: - Operatoren

    static func binary(_ op: BinaryOperator, _ lhs: Value, _ rhs: Value) -> Value {
        if case .error = lhs { return lhs }
        if case .error = rhs { return rhs }
        switch op {
        case .concat:
            return .string(lhs.concatenationText + rhs.concatenationText)
        case .equal, .notEqual:
            let same: Bool
            if case .string(let a) = lhs, case .string(let b) = rhs {
                same = equalIgnoringCase(a, b)
            } else {
                same = compare(lhs, rhs) == 0
            }
            return .bool(op == .equal ? same : !same)
        case .less, .greater, .lessEqual, .greaterEqual:
            let order = compare(lhs, rhs)
            switch op {
            case .equal: return .bool(order == 0)
            case .notEqual: return .bool(order != 0)
            case .less: return .bool(order < 0)
            case .greater: return .bool(order > 0)
            case .lessEqual: return .bool(order <= 0)
            default: return .bool(order >= 0)
            }
        default:
            let a: Double, b: Double
            switch lhs.coercedNumber() {
            case .success(let number): a = number
            case .failure(let error): return .error(error)
            }
            switch rhs.coercedNumber() {
            case .success(let number): b = number
            case .failure(let error): return .error(error)
            }
            switch op {
            case .add: return .number(a + b)
            case .subtract: return .number(a - b)
            case .multiply: return .number(a * b)
            case .divide: return b == 0 ? .error(.div0) : .number(a / b)
            case .power:
                if a == 0 && b < 0 { return .error(.div0) }
                let result = pow(a, b)
                return result.isFinite ? .number(result) : .error(.num)
            default: return .error(.value)
            }
        }
    }

    /// Textgleichheit ohne Groß-/Kleinschreibung – schneller Weg für reine ASCII-Texte.
    static func equalIgnoringCase(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        var left = a.utf8.makeIterator(), right = b.utf8.makeIterator()
        while true {
            let x = left.next(), y = right.next()
            guard let x, let y else { return x == nil && y == nil }
            if x == y { continue }
            if x >= 0x80 || y >= 0x80 {
                return a.compare(b, options: [.caseInsensitive], locale: nil) == .orderedSame
            }
            let lx = (x >= 65 && x <= 90) ? x + 32 : x
            let ly = (y >= 65 && y <= 90) ? y + 32 : y
            if lx != ly { return false }
        }
    }

    /// Vergleich wie in Excel: Zahlen < Text < Wahrheitswerte; Text ohne Groß-/Kleinschreibung.
    /// Leere Zellen verhalten sich wie 0, "" bzw. FALSCH – je nach Gegenseite.
    static func compare(_ lhs: Value, _ rhs: Value) -> Int {
        switch (lhs, rhs) {
        case (.number(let x), .number(let y)):
            return x < y ? -1 : (x > y ? 1 : 0)
        case (.string(let x), .string(let y)):
            return compareText(x, y)
        case (.empty, .empty):
            return 0
        case (.empty, .number(let y)):
            return 0 < y ? -1 : (0 > y ? 1 : 0)
        case (.number(let x), .empty):
            return x < 0 ? -1 : (x > 0 ? 1 : 0)
        case (.empty, .string(let y)):
            return y.isEmpty ? 0 : -1
        case (.string(let x), .empty):
            return x.isEmpty ? 0 : 1
        case (.empty, .bool(let y)):
            return y ? -1 : 0
        case (.bool(let x), .empty):
            return x ? 1 : 0
        case (.bool(let x), .bool(let y)):
            return x == y ? 0 : (!x ? -1 : 1)
        case (.array(let matrix), _):
            return compare(matrix.items.first ?? .empty, rhs)
        case (_, .array(let matrix)):
            return compare(lhs, matrix.items.first ?? .empty)
        default:
            let ra = rank(lhs), rb = rank(rhs)
            return ra < rb ? -1 : (ra > rb ? 1 : 0)
        }
    }

    private static func rank(_ value: Value) -> Int {
        switch value {
        case .number: return 0
        case .string: return 1
        case .bool: return 2
        default: return 3
        }
    }

    /// Textvergleich ohne Groß-/Kleinschreibung (schneller Weg für ASCII).
    static func compareText(_ a: String, _ b: String) -> Int {
        if a == b { return 0 }
        var left = a.utf8.makeIterator(), right = b.utf8.makeIterator()
        while true {
            let x = left.next(), y = right.next()
            guard let x else { return y == nil ? 0 : -1 }
            guard let y else { return 1 }
            if x == y { continue }
            if x >= 0x80 || y >= 0x80 {
                let result = a.compare(b, options: [.caseInsensitive], locale: nil)
                return result == .orderedAscending ? -1 : (result == .orderedDescending ? 1 : 0)
            }
            let lx = (x >= 65 && x <= 90) ? x + 32 : x
            let ly = (y >= 65 && y <= 90) ? y + 32 : y
            if lx != ly { return lx < ly ? -1 : 1 }
        }
    }
}
