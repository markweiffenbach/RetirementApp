import Foundation

public struct FormulaSyntaxError: Error, LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { "Formel nicht lesbar: \(message)" }
}

/// Zerlegt Excel-Formeln (englische Funktionsnamen, Komma als Trenner – so stehen sie in .xlsx-Dateien).
struct FormulaTokenizer {
    enum Token: Equatable {
        case number(Double)
        case string(String)
        case error(FormulaError)
        case identifier(String)
        /// Zellbezug oder Bereich, optional mit Blattname.
        case reference(sheet: String?, start: RawCell, end: RawCell?)
        case op(String)
        case leftParen, rightParen, comma, semicolon, leftBrace, rightBrace
    }

    struct RawCell: Equatable {
        var row: Int
        var column: Int
        var rowAbsolute: Bool
        var columnAbsolute: Bool
    }

    static func tokenize(_ formula: String) throws -> [Token] {
        var tokenizer = FormulaTokenizer(bytes: Array(formula.utf8))
        return try tokenizer.run()
    }

    private let bytes: [UInt8]
    private var index = 0

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private func peek(_ offset: Int = 0) -> UInt8? {
        let position = index + offset
        return position < bytes.count ? bytes[position] : nil
    }

    private mutating func run() throws -> [Token] {
        var tokens: [Token] = []
        if peek() == UInt8(ascii: "=") { index += 1 }
        while let byte = peek() {
            switch byte {
            case UInt8(ascii: " "), UInt8(ascii: "\n"), UInt8(ascii: "\r"), UInt8(ascii: "\t"):
                index += 1
            case UInt8(ascii: "\""):
                tokens.append(.string(try readString()))
            case UInt8(ascii: "'"):
                let sheet = try readQuotedSheet()
                tokens.append(try readReference(sheet: sheet))
            case UInt8(ascii: "#"):
                tokens.append(.error(readError()))
            case UInt8(ascii: "("): tokens.append(.leftParen); index += 1
            case UInt8(ascii: ")"): tokens.append(.rightParen); index += 1
            case UInt8(ascii: ","): tokens.append(.comma); index += 1
            case UInt8(ascii: ";"): tokens.append(.semicolon); index += 1
            case UInt8(ascii: "{"): tokens.append(.leftBrace); index += 1
            case UInt8(ascii: "}"): tokens.append(.rightBrace); index += 1
            case UInt8(ascii: "<"):
                if peek(1) == UInt8(ascii: "=") { tokens.append(.op("<=")); index += 2 }
                else if peek(1) == UInt8(ascii: ">") { tokens.append(.op("<>")); index += 2 }
                else { tokens.append(.op("<")); index += 1 }
            case UInt8(ascii: ">"):
                if peek(1) == UInt8(ascii: "=") { tokens.append(.op(">=")); index += 2 }
                else { tokens.append(.op(">")); index += 1 }
            case UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "/"), UInt8(ascii: "^"),
                 UInt8(ascii: "&"), UInt8(ascii: "="), UInt8(ascii: "%"):
                tokens.append(.op(String(UnicodeScalar(byte)))); index += 1
            case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."):
                if let reference = try tryRowRangeOrNumber() { tokens.append(reference) }
            default:
                if isIdentifierStart(byte) {
                    tokens.append(try readWord())
                } else {
                    throw FormulaSyntaxError(message: "unerwartetes Zeichen „\(UnicodeScalar(byte))“")
                }
            }
        }
        return tokens
    }

    private func isIdentifierStart(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == UInt8(ascii: "_")
            || byte == UInt8(ascii: "$") || byte == UInt8(ascii: "\\") || byte >= 0x80
    }

    private func isIdentifierPart(_ byte: UInt8) -> Bool {
        isIdentifierStart(byte) || (byte >= 48 && byte <= 57) || byte == UInt8(ascii: ".")
    }

    private mutating func readString() throws -> String {
        index += 1
        var buffer: [UInt8] = []
        while true {
            guard let byte = peek() else { throw FormulaSyntaxError(message: "Text ohne Ende") }
            index += 1
            if byte == UInt8(ascii: "\"") {
                if peek() == UInt8(ascii: "\"") {
                    buffer.append(byte)
                    index += 1
                } else {
                    break
                }
            } else {
                buffer.append(byte)
            }
        }
        return String(decoding: buffer, as: UTF8.self)
    }

    private mutating func readQuotedSheet() throws -> String {
        index += 1
        var buffer: [UInt8] = []
        while true {
            guard let byte = peek() else { throw FormulaSyntaxError(message: "Blattname ohne Ende") }
            index += 1
            if byte == UInt8(ascii: "'") {
                if peek() == UInt8(ascii: "'") {
                    buffer.append(byte)
                    index += 1
                } else {
                    break
                }
            } else {
                buffer.append(byte)
            }
        }
        guard peek() == UInt8(ascii: "!") else { throw FormulaSyntaxError(message: "„!“ nach Blattname fehlt") }
        index += 1
        return String(decoding: buffer, as: UTF8.self)
    }

    private mutating func readError() -> FormulaError {
        let start = index
        index += 1
        while let byte = peek(), byte != UInt8(ascii: ","), byte != UInt8(ascii: ")"), byte != UInt8(ascii: " "),
              byte != UInt8(ascii: ";"), byte != UInt8(ascii: "}") {
            index += 1
            if byte == UInt8(ascii: "!") || byte == UInt8(ascii: "?") { break }
            if String(decoding: bytes[start..<index], as: UTF8.self) == "#N/A" { break }
        }
        return FormulaError(code: String(decoding: bytes[start..<index], as: UTF8.self))
    }

    /// Zahl (oder – selten – ein Zeilenbereich wie `1:1`, der hier nicht unterstützt wird).
    private mutating func tryRowRangeOrNumber() throws -> Token? {
        let start = index
        while let byte = peek(), (byte >= 48 && byte <= 57) || byte == UInt8(ascii: ".") { index += 1 }
        if let byte = peek(), byte == UInt8(ascii: "e") || byte == UInt8(ascii: "E") {
            let save = index
            index += 1
            if let sign = peek(), sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") { index += 1 }
            if let digit = peek(), digit >= 48 && digit <= 57 {
                while let digit = peek(), digit >= 48 && digit <= 57 { index += 1 }
            } else {
                index = save
            }
        }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        guard let value = Double(text) else { throw FormulaSyntaxError(message: "Zahl „\(text)“") }
        return .number(value)
    }

    /// Bezeichner, Funktionsname, Zellbezug oder Blattname mit „!“.
    private mutating func readWord() throws -> Token {
        let start = index
        while let byte = peek(), isIdentifierPart(byte) { index += 1 }
        let word = String(decoding: bytes[start..<index], as: UTF8.self)
        if peek() == UInt8(ascii: "!") {
            index += 1
            return try readReference(sheet: word)
        }
        if peek() != UInt8(ascii: "("), let cell = FormulaTokenizer.parseCell(word) {
            return try finishReference(sheet: nil, start: cell)
        }
        return .identifier(word)
    }

    private mutating func readReference(sheet: String) throws -> Token {
        let start = index
        while let byte = peek(), isIdentifierPart(byte) { index += 1 }
        let word = String(decoding: bytes[start..<index], as: UTF8.self)
        guard let cell = FormulaTokenizer.parseCell(word) else {
            throw FormulaSyntaxError(message: "Bezug „\(sheet)!\(word)“")
        }
        return try finishReference(sheet: sheet, start: cell)
    }

    private mutating func finishReference(sheet: String?, start: RawCell) throws -> Token {
        guard peek() == UInt8(ascii: ":") else { return .reference(sheet: sheet, start: start, end: nil) }
        index += 1
        if peek() == UInt8(ascii: "'") {
            _ = try readQuotedSheet()
        }
        let begin = index
        while let byte = peek(), isIdentifierPart(byte) { index += 1 }
        var word = String(decoding: bytes[begin..<index], as: UTF8.self)
        if peek() == UInt8(ascii: "!") {
            index += 1
            let second = index
            while let byte = peek(), isIdentifierPart(byte) { index += 1 }
            word = String(decoding: bytes[second..<index], as: UTF8.self)
        }
        guard let end = FormulaTokenizer.parseCell(word) else {
            throw FormulaSyntaxError(message: "Bereichsende „\(word)“")
        }
        return .reference(sheet: sheet, start: start, end: end)
    }

    /// `$B$12`, `c7` → Zeile/Spalte (1-basiert). Höchstens drei Buchstaben (bis XFD).
    static func parseCell(_ word: String) -> RawCell? {
        var bytes = Array(word.utf8)
        return bytes.withUnsafeMutableBufferPointer { parseCell($0, 0, $0.count) }
    }

    static func parseCell(_ word: UnsafeMutableBufferPointer<UInt8>, _ start: Int, _ end: Int) -> RawCell? {
        var column = 0, row = 0, letters = 0, digits = 0
        var columnAbsolute = false, rowAbsolute = false
        var phase = 0 // 0: vor Spalte, 1: Spalte, 2: Zeile
        for position in start..<end {
            let byte = word[position]
            switch byte {
            case UInt8(ascii: "$"):
                if phase == 0 && letters == 0 { columnAbsolute = true }
                else if phase == 1 && digits == 0 { rowAbsolute = true; phase = 2 }
                else { return nil }
            case 65...90, 97...122:
                guard phase <= 1, digits == 0 else { return nil }
                phase = 1
                letters += 1
                guard letters <= 3 else { return nil }
                column = column * 26 + Int((byte & 0xDF) - 64)
            case 48...57:
                guard letters > 0 else { return nil }
                phase = 2
                digits += 1
                guard digits <= 7 else { return nil }
                row = row * 10 + Int(byte - 48)
            default:
                return nil
            }
        }
        guard (1...3).contains(letters), digits > 0, row > 0, row <= 1_048_576, column <= 16_384 else { return nil }
        return RawCell(row: row, column: column, rowAbsolute: rowAbsolute, columnAbsolute: columnAbsolute)
    }
}

/// Übersetzt Formeln in `Expression`-Bäume. Benannte Bereiche und Blattnamen werden dabei aufgelöst.
struct FormulaParser {
    typealias Token = FormulaTokenizer.Token

    /// Liefert den Index eines Blatts (Groß-/Kleinschreibung egal) oder `nil`.
    let sheetIndex: (String) -> Int?
    /// Löst einen benannten Bereich auf (z. B. `RealReturn` → `Berechnung!$C$6`).
    let definedName: (String) -> Expression?

    /// Schneller Schlüssel direkt aus dem Formeltext: Zellbezüge werden relativ zur Formelzelle geschrieben
    /// (wie R1C1), alles andere bleibt unverändert. Gleicher Schlüssel = gleiche Formel.
    static func relativeKey(_ formula: String, row: Int, column: Int) -> [UInt8] {
        var key: [UInt8] = []
        var storage = Array(formula.utf8)
        storage.append(0)
        key.reserveCapacity(storage.count + 16)
        let count = storage.count - 1
        return storage.withUnsafeMutableBufferPointer { bytes -> [UInt8] in
        var index = 0
        func isWordByte(_ byte: UInt8) -> Bool {
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57)
                || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "$") || byte == UInt8(ascii: ".")
                || byte == UInt8(ascii: "\\") || byte >= 0x80
        }
        func appendNumber(_ number: Int) {
            key.append(contentsOf: Array(String(number).utf8))
        }
        while index < count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                // Text bzw. Blattname unverändert übernehmen
                key.append(byte)
                index += 1
                while index < count {
                    key.append(bytes[index])
                    if bytes[index] == byte {
                        if bytes[index + 1] == byte {
                            key.append(byte)
                            index += 2
                            continue
                        }
                        index += 1
                        break
                    }
                    index += 1
                }
                continue
            }
            let startsWord = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == UInt8(ascii: "$")
                || byte == UInt8(ascii: "_") || byte >= 0x80
            guard startsWord else {
                key.append(byte)
                index += 1
                continue
            }
            let start = index
            while index < count && isWordByte(bytes[index]) { index += 1 }
            let next = bytes[index]
            if next != UInt8(ascii: "("), next != UInt8(ascii: "!"),
               let cell = FormulaTokenizer.parseCell(bytes, start, index) {
                key.append(0x01)
                if cell.rowAbsolute { key.append(UInt8(ascii: "R")); appendNumber(cell.row) }
                else { key.append(UInt8(ascii: "r")); appendNumber(cell.row - row) }
                if cell.columnAbsolute { key.append(UInt8(ascii: "C")); appendNumber(cell.column) }
                else { key.append(UInt8(ascii: "c")); appendNumber(cell.column - column) }
                key.append(0x02)
            } else {
                key.append(contentsOf: UnsafeMutableBufferPointer(rebasing: bytes[start..<index]))
            }
        }
        return key
        }
    }

    /// Schlüssel, der für alle Zellen mit „gleicher“ Formel (gleiche R1C1-Form) identisch ist.
    static func canonicalKey(tokens: [Token], row: Int, column: Int) -> String {
        var key = ""
        key.reserveCapacity(tokens.count * 6)
        func cellKey(_ cell: FormulaTokenizer.RawCell) -> String {
            (cell.rowAbsolute ? "R\(cell.row)" : "R[\(cell.row - row)]")
                + (cell.columnAbsolute ? "C\(cell.column)" : "C[\(cell.column - column)]")
        }
        for token in tokens {
            switch token {
            case .number(let value): key += "n\(value)"
            case .string(let text): key += "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\""
            case .error(let error): key += error.rawValue
            case .identifier(let name): key += "i" + name.uppercased()
            case .reference(let sheet, let start, let end):
                key += "r" + (sheet.map { "'\($0.uppercased())'!" } ?? "") + cellKey(start)
                if let end { key += ":" + cellKey(end) }
            case .op(let op): key += op
            case .leftParen: key += "("
            case .rightParen: key += ")"
            case .comma: key += ","
            case .semicolon: key += ";"
            case .leftBrace: key += "{"
            case .rightBrace: key += "}"
            }
            key += " "
        }
        return key
    }

    func parse(tokens: [Token], row: Int, column: Int) throws -> CompiledFormula {
        var state = ParserState(tokens: tokens, row: row, column: column, parser: self)
        let expression = try state.parseExpression()
        guard state.position == tokens.count else {
            throw FormulaSyntaxError(message: "überzählige Zeichen am Ende")
        }
        return CompiledFormula(expression: expression, localCount: state.localCount)
    }

    func parse(_ formula: String, row: Int, column: Int) throws -> CompiledFormula {
        try parse(tokens: FormulaTokenizer.tokenize(formula), row: row, column: column)
    }

    /// Entfernt Präfixe, mit denen Excel neuere Funktionen und `LET`-Variablen kennzeichnet.
    static func cleanName(_ name: String) -> String {
        var text = name
        for prefix in ["_xlfn.", "_xlws.", "_xlpm.", "_XLFN.", "_XLWS.", "_XLPM."] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        return text
    }
}

private struct ParserState {
    typealias Token = FormulaTokenizer.Token

    let tokens: [Token]
    let row: Int
    let column: Int
    let parser: FormulaParser
    var position = 0
    var localCount = 0
    var scopes: [[String: Int]] = []

    init(tokens: [Token], row: Int, column: Int, parser: FormulaParser) {
        self.tokens = tokens
        self.row = row
        self.column = column
        self.parser = parser
    }

    private var current: Token? { position < tokens.count ? tokens[position] : nil }

    private mutating func advance() { position += 1 }

    private func isOperator(_ text: String) -> Bool {
        if case .op(let op) = current, op == text { return true }
        return false
    }

    mutating func parseExpression() throws -> Expression {
        try parseComparison()
    }

    private mutating func parseComparison() throws -> Expression {
        var left = try parseConcat()
        while case .op(let op) = current, ["=", "<>", "<", ">", "<=", ">="].contains(op) {
            advance()
            let right = try parseConcat()
            left = .binary(BinaryOperator(rawValue: op)!, left, right)
        }
        return left
    }

    private mutating func parseConcat() throws -> Expression {
        var left = try parseAdditive()
        while isOperator("&") {
            advance()
            left = .binary(.concat, left, try parseAdditive())
        }
        return left
    }

    private mutating func parseAdditive() throws -> Expression {
        var left = try parseMultiplicative()
        while case .op(let op) = current, op == "+" || op == "-" {
            advance()
            left = .binary(op == "+" ? .add : .subtract, left, try parseMultiplicative())
        }
        return left
    }

    private mutating func parseMultiplicative() throws -> Expression {
        var left = try parsePower()
        while case .op(let op) = current, op == "*" || op == "/" {
            advance()
            left = .binary(op == "*" ? .multiply : .divide, left, try parsePower())
        }
        return left
    }

    private mutating func parsePower() throws -> Expression {
        var left = try parseUnary()
        while isOperator("^") {
            advance()
            left = .binary(.power, left, try parseUnary())
        }
        return left
    }

    private mutating func parseUnary() throws -> Expression {
        if isOperator("-") {
            advance()
            return .unary(.negate, try parseUnary())
        }
        if isOperator("+") {
            advance()
            return .unary(.plus, try parseUnary())
        }
        var operand = try parsePrimary()
        while isOperator("%") {
            advance()
            operand = .unary(.percent, operand)
        }
        return operand
    }

    private func target(_ cell: FormulaTokenizer.RawCell, sheet: Int) -> CellTarget {
        CellTarget(sheet: sheet,
                   row: cell.rowAbsolute ? cell.row : cell.row - row,
                   column: cell.columnAbsolute ? cell.column : cell.column - column,
                   rowAbsolute: cell.rowAbsolute, columnAbsolute: cell.columnAbsolute)
    }

    private mutating func parsePrimary() throws -> Expression {
        guard let token = current else { throw FormulaSyntaxError(message: "Ausdruck fehlt") }
        switch token {
        case .number(let value):
            advance()
            return .number(value)
        case .string(let text):
            advance()
            return .string(text)
        case .error(let error):
            advance()
            return .error(error)
        case .reference(let sheetName, let start, let end):
            advance()
            var sheet = -1
            if let sheetName {
                guard let index = parser.sheetIndex(sheetName) else { return .error(.ref) }
                sheet = index
            }
            if let end {
                return .area(target(start, sheet: sheet), target(end, sheet: sheet))
            }
            return .cell(target(start, sheet: sheet))
        case .leftParen:
            advance()
            let inner = try parseExpression()
            guard current == .rightParen else { throw FormulaSyntaxError(message: "„)“ fehlt") }
            advance()
            return inner
        case .leftBrace:
            advance()
            return try parseArrayLiteral()
        case .identifier(let raw):
            advance()
            let name = FormulaParser.cleanName(raw)
            if current == .leftParen {
                advance()
                return try parseCall(name: name)
            }
            return resolveName(name)
        default:
            throw FormulaSyntaxError(message: "unerwartetes Zeichen")
        }
    }

    private func resolveName(_ name: String) -> Expression {
        let upper = name.uppercased()
        for scope in scopes.reversed() {
            if let slot = scope[upper] { return .local(slot) }
        }
        if upper == "TRUE" { return .bool(true) }
        if upper == "FALSE" { return .bool(false) }
        if let resolved = parser.definedName(name) { return resolved }
        return .unknownName(name)
    }

    private mutating func parseArguments() throws -> [Expression] {
        var arguments: [Expression] = []
        if current == .rightParen {
            advance()
            return arguments
        }
        while true {
            if current == .comma || current == .rightParen {
                arguments.append(.missing)
            } else {
                arguments.append(try parseExpression())
            }
            if current == .comma {
                advance()
                continue
            }
            guard current == .rightParen else { throw FormulaSyntaxError(message: "„)“ nach Argumenten fehlt") }
            advance()
            return arguments
        }
    }

    private mutating func parseCall(name: String) throws -> Expression {
        let upper = name.uppercased()
        if upper == "LET" { return try parseLet() }
        let arguments = try parseArguments()
        if let function = FunctionName(rawValue: upper) {
            switch function {
            case .TRUE: return .bool(true)
            case .FALSE: return .bool(false)
            default: return .call(function, arguments)
            }
        }
        return .unknownFunction(upper, arguments)
    }

    /// `LET(name1; wert1; name2; wert2; …; ergebnis)`
    private mutating func parseLet() throws -> Expression {
        scopes.append([:])
        defer { scopes.removeLast() }
        var slots: [Int] = []
        var values: [Expression] = []
        while true {
            // Ein Bezeichner gefolgt von einem Komma ist ein Variablenname, sonst beginnt das Ergebnis
            if case .identifier(let raw) = current, position + 1 < tokens.count, tokens[position + 1] == .comma {
                advance()
                advance()
                let value = try parseExpression()
                guard current == .comma else { throw FormulaSyntaxError(message: "LET ohne Ergebnis") }
                advance()
                let slot = localCount
                localCount += 1
                scopes[scopes.count - 1][FormulaParser.cleanName(raw).uppercased()] = slot
                slots.append(slot)
                values.append(value)
            } else {
                let body = try parseExpression()
                guard current == .rightParen else { throw FormulaSyntaxError(message: "„)“ nach LET fehlt") }
                advance()
                return .letBinding(slots: slots, values: values, body: body)
            }
        }
    }

    private mutating func parseArrayLiteral() throws -> Expression {
        var rows: [[Expression]] = [[]]
        while true {
            var negative = false
            if isOperator("-") {
                negative = true
                advance()
            }
            guard let token = current else { throw FormulaSyntaxError(message: "Feld ohne Ende") }
            advance()
            let item: Expression
            switch token {
            case .number(let value): item = .number(negative ? -value : value)
            case .string(let text): item = .string(text)
            case .error(let error): item = .error(error)
            case .identifier(let name) where name.uppercased() == "TRUE": item = .bool(true)
            case .identifier(let name) where name.uppercased() == "FALSE": item = .bool(false)
            default: throw FormulaSyntaxError(message: "ungültiger Feldwert")
            }
            rows[rows.count - 1].append(item)
            switch current {
            case .comma: advance()
            case .semicolon: advance(); rows.append([])
            case .rightBrace:
                advance()
                let columns = rows.map(\.count).max() ?? 0
                let items = rows.flatMap { row in row + Array(repeating: Expression.error(.na), count: columns - row.count) }
                return .arrayLiteral(rows: rows.count, columns: columns, items: items)
            default: throw FormulaSyntaxError(message: "Feld ohne „}“")
            }
        }
    }
}
