import Foundation

extension Calculation {
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func call(_ function: FunctionName, _ args: [Expression], _ context: EvaluationContext,
              _ locals: inout [Value]) -> Value {
        func arg(_ index: Int) -> Value {
            index < args.count ? evaluate(args[index], context, &locals) : .empty
        }
        func values() -> [Value] {
            var result: [Value] = []
            result.reserveCapacity(args.count)
            for expression in args { result.append(evaluate(expression, context, &locals)) }
            return result
        }

        switch function {
        // MARK: Logik
        case .IF:
            guard !args.isEmpty else { return .error(.value) }
            let condition = arg(0)
            if case .array(let matrix) = condition {
                let whenTrue = args.count > 1 ? arg(1) : .bool(true)
                let whenFalse = args.count > 2 ? arg(2) : .bool(false)
                var items: [Value] = []
                items.reserveCapacity(matrix.items.count)
                for row in 0..<matrix.rows {
                    for column in 0..<matrix.columns {
                        let test = matrix[row, column]
                        switch test.coercedBool() {
                        case .failure(let error): items.append(.error(error))
                        case .success(let flag):
                            let chosen = flag ? whenTrue : whenFalse
                            if case .array(let branch) = chosen {
                                items.append(branch.broadcast(row: row, column: column))
                            } else {
                                items.append(chosen)
                            }
                        }
                    }
                }
                return .array(Matrix(rows: matrix.rows, columns: matrix.columns, items: items))
            }
            switch condition.coercedBool() {
            case .failure(let error): return .error(error)
            case .success(true): return args.count > 1 ? Calculation.missingAsZero(arg(1), args[1]) : .bool(true)
            case .success(false): return args.count > 2 ? Calculation.missingAsZero(arg(2), args[2]) : .bool(false)
            }
        case .IFS:
            var index = 0
            while index + 1 < args.count {
                switch arg(index).coercedBool() {
                case .failure(let error): return .error(error)
                case .success(true): return arg(index + 1)
                case .success(false): index += 2
                }
            }
            return .error(.na)
        case .IFERROR, .IFNA:
            let value = arg(0)
            let onlyNA = function == .IFNA
            func isCaught(_ item: Value) -> Bool {
                guard case .error(let error) = item else { return false }
                return !onlyNA || error == .na
            }
            if case .array(let matrix) = value {
                guard matrix.items.contains(where: isCaught) else { return value }
                let fallback = arg(1)
                var items = matrix.items
                for index in items.indices where isCaught(items[index]) {
                    if case .array(let other) = fallback {
                        items[index] = other.broadcast(row: index / matrix.columns, column: index % matrix.columns)
                    } else {
                        items[index] = fallback
                    }
                }
                return .array(Matrix(rows: matrix.rows, columns: matrix.columns, items: items))
            }
            return isCaught(value) ? arg(1) : value
        case .AND, .OR, .XOR:
            var trueCount = 0, total = 0
            for value in values() {
                for item in Calculation.flatten(value) {
                    if case .error = item { return item }
                    if case .string = item, !Calculation.isArrayValue(value) { return .error(.value) }
                    guard let flag = Calculation.logical(item) else { continue }
                    total += 1
                    if flag { trueCount += 1 }
                }
            }
            guard total > 0 else { return .error(.value) }
            switch function {
            case .AND: return .bool(trueCount == total)
            case .OR: return .bool(trueCount > 0)
            default: return .bool(trueCount % 2 == 1)
            }
        case .NOT:
            return Calculation.map(arg(0)) { item in
                switch item.coercedBool() {
                case .success(let flag): return .bool(!flag)
                case .failure(let error): return .error(error)
                }
            }
        case .CHOOSE:
            guard case .success(let number) = arg(0).coercedNumber() else { return .error(.value) }
            let index = Int(number)
            guard index >= 1, index < args.count else { return .error(.value) }
            return arg(index)
        case .SWITCH:
            guard args.count >= 3 else { return .error(.na) }
            let subject = arg(0)
            var index = 1
            while index + 1 < args.count {
                if Calculation.compare(subject, arg(index)) == 0 { return arg(index + 1) }
                index += 2
            }
            return index < args.count ? arg(index) : .error(.na)
        case .TRUE: return .bool(true)
        case .FALSE: return .bool(false)
        case .LET: return .error(.value)

        // MARK: Aggregation
        case .SUM, .MAX, .MIN, .AVERAGE, .COUNT, .MEDIAN, .STDEV, .STDEV_S, .STDEVP, .STDEV_P:
            var numbers: [Double] = []
            for (expression, value) in Swift.zip(args, values()) {
                let fromRange = Calculation.isRange(expression) || Calculation.isArrayValue(value)
                for item in Calculation.flatten(value) {
                    switch item {
                    case .number(let number): numbers.append(number)
                    case .error(let error):
                        if function == .COUNT { continue }
                        return .error(error)
                    case .bool(let flag):
                        if !fromRange && function != .COUNT { numbers.append(flag ? 1 : 0) }
                    case .string(let text):
                        if !fromRange {
                            if let number = Value.parseNumber(text) {
                                if function != .COUNT { numbers.append(number) } else { numbers.append(number) }
                            } else if function != .COUNT {
                                return .error(.value)
                            }
                        }
                    default: continue
                    }
                }
            }
            switch function {
            case .SUM: return .number(numbers.reduce(0, +))
            case .MAX: return .number(numbers.max() ?? 0)
            case .MIN: return .number(numbers.min() ?? 0)
            case .COUNT: return .number(Double(numbers.count))
            case .AVERAGE:
                return numbers.isEmpty ? .error(.div0) : .number(numbers.reduce(0, +) / Double(numbers.count))
            case .MEDIAN:
                return Calculation.percentile(numbers, 0.5).map(Value.number) ?? .error(.num)
            default:
                let population = function == .STDEVP || function == .STDEV_P
                guard numbers.count > (population ? 0 : 1) else { return .error(.div0) }
                let mean = numbers.reduce(0, +) / Double(numbers.count)
                let squares = numbers.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
                return .number(sqrt(squares / Double(numbers.count - (population ? 0 : 1))))
            }
        case .COUNTA:
            return .number(Double(values().flatMap(Calculation.flatten).filter { !$0.isEmpty }.count))
        case .COUNTBLANK:
            return .number(Double(Calculation.flatten(arg(0)).filter {
                $0.isEmpty || $0 == .string("")
            }.count))
        case .PERCENTILE, .PERCENTILE_INC, .QUARTILE, .LARGE, .SMALL:
            let numbers = Calculation.flatten(arg(0)).compactMap { item -> Double? in
                if case .number(let number) = item { return number }
                return nil
            }
            guard case .success(let k) = arg(1).coercedNumber() else { return .error(.value) }
            switch function {
            case .QUARTILE:
                guard (0...4).contains(k) else { return .error(.num) }
                return Calculation.percentile(numbers, k.rounded(.down) / 4).map(Value.number) ?? .error(.num)
            case .LARGE, .SMALL:
                let position = Int(k)
                guard position >= 1, position <= numbers.count else { return .error(.num) }
                let sorted = function == .LARGE ? numbers.sorted(by: >) : numbers.sorted()
                return .number(sorted[position - 1])
            default:
                guard (0...1).contains(k) else { return .error(.num) }
                return Calculation.percentile(numbers, k).map(Value.number) ?? .error(.num)
            }
        case .SUMPRODUCT:
            let arrays = values()
            guard let first = arrays.first else { return .error(.value) }
            if let error = arrays.lazy.compactMap({ value -> Value? in
                if case .error = value { return value }
                return nil
            }).first { return error }
            let shapes = arrays.map(Calculation.shape)
            guard shapes.allSatisfy({ $0 == shapes[0] }) else { return .error(.value) }
            let count = Calculation.flatten(first).count
            var total = 0.0
            let flattened = arrays.map(Calculation.flatten)
            for index in 0..<count {
                var product = 1.0
                for array in flattened {
                    switch array[index] {
                    case .number(let number): product *= number
                    case .error(let error): return .error(error)
                    default: product = 0
                    }
                }
                total += product
            }
            return .number(total)
        case .SUMIF, .COUNTIF, .AVERAGEIF:
            let range = Calculation.flatten(arg(0))
            let criterion = Criterion(arg(1))
            let sumRange = function == .COUNTIF ? range : (args.count > 2 ? Calculation.flatten(arg(2)) : range)
            var total = 0.0, count = 0
            for (index, item) in range.enumerated() where criterion.matches(item) {
                count += 1
                if function != .COUNTIF, index < sumRange.count, case .number(let number) = sumRange[index] {
                    total += number
                }
            }
            switch function {
            case .COUNTIF: return .number(Double(count))
            case .SUMIF: return .number(total)
            default: return count == 0 ? .error(.div0) : .number(total / Double(count))
            }
        case .SUMIFS, .COUNTIFS, .MINIFS, .MAXIFS:
            let hasTarget = function != .COUNTIFS
            let target = hasTarget ? Calculation.flatten(arg(0)) : []
            var pairs: [([Value], Criterion)] = []
            var index = hasTarget ? 1 : 0
            while index + 1 < args.count {
                pairs.append((Calculation.flatten(arg(index)), Criterion(arg(index + 1))))
                index += 2
            }
            guard let length = pairs.first?.0.count ?? (hasTarget ? target.count : nil) else { return .error(.value) }
            guard pairs.allSatisfy({ $0.0.count == length }), !hasTarget || target.count == length else {
                return .error(.value)
            }
            var total = 0.0, count = 0
            var best: Double?
            for position in 0..<length where pairs.allSatisfy({ $0.1.matches($0.0[position]) }) {
                count += 1
                guard hasTarget, case .number(let number) = target[position] else { continue }
                total += number
                switch function {
                case .MINIFS: best = min(best ?? number, number)
                case .MAXIFS: best = max(best ?? number, number)
                default: break
                }
            }
            switch function {
            case .COUNTIFS: return .number(Double(count))
            case .SUMIFS: return .number(total)
            default: return .number(best ?? 0)
            }

        // MARK: Mathematik
        case .EXP: return Calculation.numeric(arg(0)) { .number(exp($0)) }
        case .LN: return Calculation.numeric(arg(0)) { $0 > 0 ? .number(log($0)) : .error(.num) }
        case .LOG10: return Calculation.numeric(arg(0)) { $0 > 0 ? .number(log10($0)) : .error(.num) }
        case .LOG:
            let base = args.count > 1 ? arg(1) : .number(10)
            return Calculation.zip(arg(0), base) { value, base in
                guard case .success(let x) = value.coercedNumber(), case .success(let b) = base.coercedNumber(),
                      x > 0, b > 0, b != 1 else { return .error(.num) }
                return .number(log(x) / log(b))
            }
        case .SQRT: return Calculation.numeric(arg(0)) { $0 >= 0 ? .number(sqrt($0)) : .error(.num) }
        case .ABS: return Calculation.numeric(arg(0)) { .number(abs($0)) }
        case .SIGN: return Calculation.numeric(arg(0)) { .number($0 > 0 ? 1 : ($0 < 0 ? -1 : 0)) }
        case .INT: return Calculation.numeric(arg(0)) { .number($0.rounded(.down)) }
        case .PI: return .number(Double.pi)
        case .TRUNC, .ROUND, .ROUNDUP, .ROUNDDOWN:
            let digits = args.count > 1 ? arg(1) : .number(0)
            return Calculation.zip(arg(0), digits) { value, digits in
                guard case .success(let x) = value.coercedNumber() else { return .error(.value) }
                guard case .success(let d) = digits.coercedNumber() else { return .error(.value) }
                return .number(Calculation.round(x, digits: Int(d.rounded(.towardZero)), mode: function))
            }
        case .MOD:
            return Calculation.zip(arg(0), arg(1)) { a, b in
                guard case .success(let x) = a.coercedNumber(), case .success(let y) = b.coercedNumber() else {
                    return .error(.value)
                }
                guard y != 0 else { return .error(.div0) }
                return .number(x - y * (x / y).rounded(.down))
            }
        case .POWER:
            return Calculation.zip(arg(0), arg(1)) { Calculation.binary(.power, $0, $1) }
        case .CEILING, .FLOOR:
            let significance = args.count > 1 ? arg(1) : .number(1)
            return Calculation.zip(arg(0), significance) { value, step in
                guard case .success(let x) = value.coercedNumber(), case .success(let s) = step.coercedNumber() else {
                    return .error(.value)
                }
                guard s != 0 else { return .number(0) }
                let ratio = x / s
                return .number((function == .CEILING ? ratio.rounded(.up) : ratio.rounded(.down)) * s)
            }
        case .NORMSINV, .NORM_S_INV:
            return Calculation.numeric(arg(0)) { p in
                guard p > 0, p < 1 else { return .error(.num) }
                return .number(Calculation.inverseNormal(p))
            }
        case .NORMINV, .NORM_INV:
            guard case .success(let p) = arg(0).coercedNumber(), case .success(let mean) = arg(1).coercedNumber(),
                  case .success(let sd) = arg(2).coercedNumber(), p > 0, p < 1, sd > 0 else { return .error(.num) }
            return .number(mean + sd * Calculation.inverseNormal(p))

        // MARK: Nachschlagen und Bezüge
        case .INDEX:
            if let reference = indexReference(args, context, &locals) {
                if reference.rows == 1 && reference.columns == 1 {
                    return dereference(sheet: reference.sheet, row: reference.top, column: reference.left, context: context)
                }
                return .array(materialize(reference))
            }
            return indexValue(arg(0), args.count > 1 ? arg(1) : .empty, args.count > 2 ? arg(2) : nil)
        case .MATCH:
            let lookup = arg(0)
            let list = Calculation.flatten(arg(1))
            var type = 1.0
            if args.count > 2, case .success(let number) = arg(2).coercedNumber() { type = number }
            if case .error = lookup { return lookup }
            return Calculation.match(lookup, in: list, type: type)
        case .VLOOKUP, .HLOOKUP:
            let lookup = arg(0)
            guard case .array(let table) = arg(1) else { return .error(.na) }
            guard case .success(let indexNumber) = arg(2).coercedNumber() else { return .error(.value) }
            var approximate = true
            if args.count > 3, case .success(let flag) = arg(3).coercedBool() { approximate = flag }
            let vertical = function == .VLOOKUP
            let keys = vertical ? (0..<table.rows).map { table[$0, 0] } : (0..<table.columns).map { table[0, $0] }
            guard case .number(let found) = Calculation.match(lookup, in: keys, type: approximate ? 1 : 0) else {
                return .error(.na)
            }
            let position = Int(found) - 1, offset = Int(indexNumber) - 1
            if vertical {
                guard offset >= 0, offset < table.columns else { return .error(.ref) }
                return table[position, offset]
            }
            guard offset >= 0, offset < table.rows else { return .error(.ref) }
            return table[offset, position]
        case .ROW, .COLUMN:
            if args.isEmpty { return .number(Double(function == .ROW ? context.row : context.column)) }
            switch operand(args[0], context, &locals) {
            case .reference(let area):
                let base = function == .ROW ? area.top : area.left
                let count = function == .ROW ? area.rows : area.columns
                if count == 1 { return .number(Double(base)) }
                let items = (0..<count).map { Value.number(Double(base + $0)) }
                return .array(function == .ROW ? Matrix(rows: count, columns: 1, items: items)
                                               : Matrix(rows: 1, columns: count, items: items))
            case .value: return .error(.value)
            }
        case .ROWS, .COLUMNS:
            switch operand(args.first ?? .missing, context, &locals) {
            case .reference(let area):
                return .number(Double(function == .ROWS ? area.rows : area.columns))
            case .value(let value):
                let shape = Calculation.shape(value)
                return .number(Double(function == .ROWS ? shape.rows : shape.columns))
            }
        case .TRANSPOSE:
            let value = arg(0)
            guard case .array(let matrix) = value else { return value }
            var items: [Value] = []
            items.reserveCapacity(matrix.items.count)
            for column in 0..<matrix.columns {
                for row in 0..<matrix.rows { items.append(matrix[row, column]) }
            }
            return .array(Matrix(rows: matrix.columns, columns: matrix.rows, items: items))

        // MARK: Informationen
        case .N:
            return Calculation.map(arg(0)) { item in
                switch item {
                case .number: return item
                case .bool(let flag): return .number(flag ? 1 : 0)
                case .error: return item
                default: return .number(0)
                }
            }
        case .ISNUMBER:
            return Calculation.map(arg(0)) { item in
                if case .number = item { return .bool(true) }
                return .bool(false)
            }
        case .ISTEXT:
            return Calculation.map(arg(0)) { item in
                if case .string = item { return .bool(true) }
                return .bool(false)
            }
        case .ISLOGICAL:
            return Calculation.map(arg(0)) { item in
                if case .bool = item { return .bool(true) }
                return .bool(false)
            }
        case .ISBLANK:
            return Calculation.map(arg(0)) { .bool($0.isEmpty) }
        case .ISERROR, .ISERR, .ISNA:
            return Calculation.map(arg(0)) { item in
                guard case .error(let error) = item else { return .bool(false) }
                switch function {
                case .ISNA: return .bool(error == .na)
                case .ISERR: return .bool(error != .na)
                default: return .bool(true)
                }
            }
        case .NA:
            return .error(.na)

        // MARK: Datum
        case .DATE:
            guard case .success(let year) = arg(0).coercedNumber(), case .success(let month) = arg(1).coercedNumber(),
                  case .success(let day) = arg(2).coercedNumber() else { return .error(.value) }
            var y = Int(year)
            if y < 1900 { y += 1900 }
            return .number(SerialDate.serial(year: y, month: Int(month), day: Int(day)))
        case .YEAR, .MONTH, .DAY:
            return Calculation.numeric(arg(0)) { serial in
                let parts = SerialDate.components(fromSerial: serial)
                switch function {
                case .YEAR: return .number(Double(parts.year))
                case .MONTH: return .number(Double(parts.month))
                default: return .number(Double(parts.day))
                }
            }
        case .EDATE, .EOMONTH:
            guard case .success(let serial) = arg(0).coercedNumber(), case .success(let months) = arg(1).coercedNumber()
            else { return .error(.value) }
            let parts = SerialDate.components(fromSerial: serial)
            if function == .EOMONTH {
                return .number(SerialDate.serial(year: parts.year, month: parts.month + Int(months) + 1, day: 1) - 1)
            }
            return .number(SerialDate.serial(year: parts.year, month: parts.month + Int(months), day: parts.day))

        // MARK: Text
        case .TEXT:
            return Calculation.zip(arg(0), arg(1)) { value, format in
                if case .error = value { return value }
                let code = format.concatenationText
                switch value {
                case .number(let number): return .string(NumberFormat.format(number, code: code))
                case .bool, .empty:
                    if case .success(let number) = value.coercedNumber() {
                        return .string(NumberFormat.format(number, code: code))
                    }
                    return .string("")
                case .string(let text):
                    if let number = Value.parseNumber(text) { return .string(NumberFormat.format(number, code: code)) }
                    return .string(text)
                default: return value
                }
            }
        case .FIXED:
            let decimals = args.count > 1 ? arg(1) : .number(2)
            let noGrouping = args.count > 2 ? arg(2) : .bool(false)
            return Calculation.zip(arg(0), decimals) { value, digits in
                guard case .success(let number) = value.coercedNumber() else { return .error(.value) }
                guard case .success(let d) = digits.coercedNumber() else { return .error(.value) }
                let places = max(0, Int(d))
                let grouping = (try? noGrouping.coercedBool().get()) != true
                let code = (grouping ? "#,##0" : "0") + (places > 0 ? "." + String(repeating: "0", count: places) : "")
                if d < 0 {
                    let rounded = Calculation.round(number, digits: Int(d), mode: .ROUND)
                    return .string(NumberFormat.format(rounded, code: grouping ? "#,##0" : "0"))
                }
                return .string(NumberFormat.format(number, code: code))
            }
        case .VALUE:
            return Calculation.map(arg(0)) { item in
                switch item {
                case .number: return item
                case .string(let text): return Value.parseNumber(text).map(Value.number) ?? .error(.value)
                case .empty: return .number(0)
                default: return .error(.value)
                }
            }
        case .LEFT, .RIGHT:
            let count = args.count > 1 ? arg(1) : .number(1)
            return Calculation.zip(arg(0), count) { text, count in
                if case .error = text { return text }
                guard case .success(let n) = count.coercedNumber(), n >= 0 else { return .error(.value) }
                let string = text.concatenationText
                return .string(String(function == .LEFT ? string.prefix(Int(n)) : string.suffix(Int(n))))
            }
        case .MID:
            guard case .success(let start) = arg(1).coercedNumber(), case .success(let length) = arg(2).coercedNumber(),
                  start >= 1, length >= 0 else { return .error(.value) }
            let text = Array(arg(0).concatenationText)
            let from = min(text.count, Int(start) - 1)
            let to = min(text.count, from + Int(length))
            return .string(String(text[from..<to]))
        case .LEN:
            return Calculation.map(arg(0)) { item in
                if case .error = item { return item }
                return .number(Double(item.concatenationText.count))
            }
        case .UPPER: return Calculation.map(arg(0)) { .string($0.concatenationText.uppercased()) }
        case .LOWER: return Calculation.map(arg(0)) { .string($0.concatenationText.lowercased()) }
        case .TRIM:
            return Calculation.map(arg(0)) { item in
                .string(item.concatenationText.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " "))
            }
        case .REPT:
            guard case .success(let times) = arg(1).coercedNumber(), times >= 0 else { return .error(.value) }
            return .string(String(repeating: arg(0).concatenationText, count: Int(times)))
        case .CONCATENATE, .CONCAT:
            var text = ""
            for value in values() {
                for item in Calculation.flatten(value) {
                    if case .error = item { return item }
                    text += item.concatenationText
                }
            }
            return .string(text)
        case .TEXTJOIN:
            guard args.count >= 3 else { return .error(.value) }
            let separator = arg(0).concatenationText
            let ignoreEmpty = (try? arg(1).coercedBool().get()) ?? true
            var parts: [String] = []
            for index in 2..<args.count {
                for item in Calculation.flatten(arg(index)) {
                    if case .error = item { return item }
                    let text = item.concatenationText
                    if ignoreEmpty && text.isEmpty { continue }
                    parts.append(text)
                }
            }
            return .string(parts.joined(separator: separator))
        }
    }

    /// INDEX auf einem Bezug liefert wieder einen Bezug (z. B. eine ganze Spalte bei Zeile 0).
    func indexReference(_ args: [Expression], _ context: EvaluationContext, _ locals: inout [Value]) -> CellArea? {
        guard let first = args.first else { return nil }
        guard case .reference(let area) = operand(first, context, &locals) else { return nil }
        var rowIndex = 0, columnIndex = 0
        if args.count > 1 {
            guard case .success(let number) = evaluate(args[1], context, &locals).coercedNumber() else { return nil }
            rowIndex = Int(number)
        }
        if args.count > 2 {
            guard case .success(let number) = evaluate(args[2], context, &locals).coercedNumber() else { return nil }
            columnIndex = Int(number)
        }
        // Ein einzeiliger Bereich mit nur einem Index meint die Spalte
        if args.count == 2 && area.rows == 1 && area.columns > 1 {
            columnIndex = rowIndex
            rowIndex = 1
        }
        guard rowIndex >= 0, columnIndex >= 0, rowIndex <= area.rows, columnIndex <= area.columns else { return nil }
        let top = rowIndex == 0 ? area.top : area.top + rowIndex - 1
        let bottom = rowIndex == 0 ? area.bottom : top
        let left = columnIndex == 0 ? (area.columns == 1 ? area.left : area.left) : area.left + columnIndex - 1
        let right = columnIndex == 0 ? area.right : left
        return CellArea(sheet: area.sheet, top: top, left: left, bottom: bottom, right: right)
    }

    private func indexValue(_ source: Value, _ rowArgument: Value, _ columnArgument: Value?) -> Value {
        guard case .array(let matrix) = source else {
            return source
        }
        guard case .success(let rowNumber) = rowArgument.coercedNumber() else { return .error(.value) }
        var row = Int(rowNumber), column = 0
        if let columnArgument {
            guard case .success(let number) = columnArgument.coercedNumber() else { return .error(.value) }
            column = Int(number)
        } else if matrix.rows == 1 {
            column = row
            row = 1
        } else if matrix.columns == 1 {
            column = 1
        }
        guard row >= 0, column >= 0, row <= matrix.rows, column <= matrix.columns else { return .error(.ref) }
        if row == 0 && column == 0 { return source }
        if row == 0 {
            return .array(Matrix(rows: matrix.rows, columns: 1, items: (0..<matrix.rows).map { matrix[$0, column - 1] }))
        }
        if column == 0 {
            return .array(Matrix(rows: 1, columns: matrix.columns,
                                 items: (0..<matrix.columns).map { matrix[row - 1, $0] }))
        }
        return matrix[row - 1, column - 1]
    }

    // MARK: - Hilfsfunktionen

    static func missingAsZero(_ value: Value, _ expression: Expression) -> Value {
        if case .missing = expression { return .number(0) }
        return value
    }

    static func isRange(_ expression: Expression) -> Bool {
        switch expression {
        case .area, .cell: return true
        default: return false
        }
    }

    static func isArrayValue(_ value: Value) -> Bool {
        if case .array = value { return true }
        return false
    }

    static func flatten(_ value: Value) -> [Value] {
        if case .array(let matrix) = value { return matrix.items }
        return [value]
    }

    static func shape(_ value: Value) -> (rows: Int, columns: Int) {
        if case .array(let matrix) = value { return (matrix.rows, matrix.columns) }
        return (1, 1)
    }

    static func logical(_ value: Value) -> Bool? {
        switch value {
        case .bool(let flag): return flag
        case .number(let number): return number != 0
        default: return nil
        }
    }

    static func numeric(_ value: Value, _ transform: (Double) -> Value) -> Value {
        map(value) { item in
            switch item.coercedNumber() {
            case .success(let number): return transform(number)
            case .failure(let error): return .error(error)
            }
        }
    }

    static func percentile(_ numbers: [Double], _ k: Double) -> Double? {
        guard !numbers.isEmpty else { return nil }
        let sorted = numbers.sorted()
        let position = k * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let fraction = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }

    static func round(_ value: Double, digits: Int, mode: FunctionName) -> Double {
        let factor = pow(10.0, Double(digits))
        // Rundungsfehler der Binärdarstellung ausgleichen (2,675 → 2,68 wie in Excel)
        let scaled = Double(String(format: "%.15g", value * factor)) ?? value * factor
        let rounded: Double
        switch mode {
        case .ROUNDUP: rounded = scaled < 0 ? scaled.rounded(.down) : scaled.rounded(.up)
        case .ROUNDDOWN, .TRUNC: rounded = scaled.rounded(.towardZero)
        default: rounded = scaled.rounded(.toNearestOrAwayFromZero)
        }
        return rounded / factor
    }

    static func match(_ lookup: Value, in list: [Value], type: Double) -> Value {
        let target = lookup.scalar
        if type == 0 {
            for (index, item) in list.enumerated() {
                if case .string(let pattern) = target, case .string(let text) = item,
                   pattern.contains("*") || pattern.contains("?") {
                    if Criterion.wildcardMatch(text, pattern) { return .number(Double(index + 1)) }
                    continue
                }
                if sameKind(target, item) && compare(target, item) == 0 { return .number(Double(index + 1)) }
            }
            return .error(.na)
        }
        // Sortierte Suche: letzter Eintrag ≤ (bzw. ≥) dem Suchwert
        var result: Int?
        for (index, item) in list.enumerated() where sameKind(target, item) {
            let order = compare(item, target)
            if type > 0 {
                if order <= 0 { result = index } else { break }
            } else {
                if order >= 0 { result = index } else { break }
            }
        }
        return result.map { .number(Double($0 + 1)) } ?? .error(.na)
    }

    private static func sameKind(_ a: Value, _ b: Value) -> Bool {
        switch (a, b) {
        case (.number, .number), (.string, .string), (.bool, .bool): return true
        default: return false
        }
    }

    /// Inverse der Standardnormalverteilung (Acklam, relative Genauigkeit ~1e-9).
    static func inverseNormal(_ p: Double) -> Double {
        let a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02,
                 -3.066479806614716e+01, 2.506628277459239e+00]
        let b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01,
                 -1.328068155288572e+01]
        let c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00,
                 4.374664141464968e+00, 2.938163982698783e+00]
        let d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00]
        let low = 0.02425, high = 1 - low
        if p < low {
            let q = sqrt(-2 * log(p))
            return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5])
                / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1)
        }
        if p > high {
            let q = sqrt(-2 * log(1 - p))
            return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5])
                / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1)
        }
        let q = p - 0.5, r = q * q
        return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q
            / (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1)
    }
}

/// Suchkriterium für ZÄHLENWENN, SUMMEWENN, MINWENNS … (z. B. `">="&2034`, `"Ja"`, `5`).
struct Criterion {
    enum Operation { case equal, notEqual, less, lessEqual, greater, greaterEqual }

    let operation: Operation
    let number: Double?
    let text: String?
    let bool: Bool?
    let matchesEmpty: Bool

    init(_ raw: Value) {
        switch raw.scalar {
        case .number(let value):
            operation = .equal; number = value; text = nil; bool = nil; matchesEmpty = false
        case .bool(let flag):
            operation = .equal; number = nil; text = nil; bool = flag; matchesEmpty = false
        case .empty:
            operation = .equal; number = nil; text = ""; bool = nil; matchesEmpty = true
        case .error:
            operation = .equal; number = nil; text = nil; bool = nil; matchesEmpty = false
        case .array:
            operation = .equal; number = nil; text = nil; bool = nil; matchesEmpty = false
        case .string(let string):
            var rest = Substring(string)
            var op = Operation.equal
            for (prefix, candidate) in [("<=", Operation.lessEqual), (">=", .greaterEqual), ("<>", .notEqual),
                                        ("<", .less), (">", .greater), ("=", .equal)] where rest.hasPrefix(prefix) {
                op = candidate
                rest = rest.dropFirst(prefix.count)
                break
            }
            operation = op
            let operandText = String(rest)
            if let value = Value.parseNumber(operandText) {
                number = value; text = nil; bool = nil
            } else if operandText.uppercased() == "TRUE" || operandText.uppercased() == "WAHR" {
                number = nil; text = nil; bool = true
            } else if operandText.uppercased() == "FALSE" || operandText.uppercased() == "FALSCH" {
                number = nil; text = nil; bool = false
            } else {
                number = nil; text = operandText; bool = nil
            }
            matchesEmpty = operandText.isEmpty
        }
    }

    func matches(_ value: Value) -> Bool {
        if let number {
            guard case .number(let x) = value else { return operation == .notEqual }
            return evaluate(x < number ? -1 : (x > number ? 1 : 0))
        }
        if let bool {
            guard case .bool(let x) = value else { return operation == .notEqual }
            return evaluate(x == bool ? 0 : (x ? 1 : -1))
        }
        guard let text else { return false }
        if matchesEmpty {
            let isBlank: Bool
            switch value {
            case .empty: isBlank = true
            case .string(let s): isBlank = s.isEmpty
            default: isBlank = false
            }
            return operation == .notEqual ? !isBlank : isBlank
        }
        guard case .string(let candidate) = value else { return operation == .notEqual }
        if operation == .equal || operation == .notEqual {
            let equal = text.contains("*") || text.contains("?")
                ? Criterion.wildcardMatch(candidate, text)
                : candidate.caseInsensitiveCompare(text) == .orderedSame
            return operation == .equal ? equal : !equal
        }
        let order = candidate.compare(text, options: .caseInsensitive)
        return evaluate(order == .orderedAscending ? -1 : (order == .orderedDescending ? 1 : 0))
    }

    private func evaluate(_ order: Int) -> Bool {
        switch operation {
        case .equal: return order == 0
        case .notEqual: return order != 0
        case .less: return order < 0
        case .lessEqual: return order <= 0
        case .greater: return order > 0
        case .greaterEqual: return order >= 0
        }
    }

    static func wildcardMatch(_ text: String, _ pattern: String) -> Bool {
        let t = Array(text.lowercased()), p = Array(pattern.lowercased())
        var ti = 0, pi = 0, star = -1, mark = 0
        while ti < t.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == t[ti]) {
                ti += 1; pi += 1
            } else if pi < p.count && p[pi] == "*" {
                star = pi; mark = ti; pi += 1
            } else if star >= 0 {
                pi = star + 1; mark += 1; ti = mark
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}
