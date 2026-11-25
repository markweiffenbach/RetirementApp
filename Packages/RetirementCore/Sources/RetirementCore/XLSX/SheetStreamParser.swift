import Foundation

/// Rohdaten einer Zelle aus dem Tabellen-XML.
struct RawCellData {
    enum FormulaKind {
        case normal
        case shared(index: String, ref: String?)
        case array(ref: String)
    }

    var row: Int
    var column: Int
    var style: Int
    var type: String
    var value: String?
    var inlineText: String?
    var formula: String?
    var formulaKind: FormulaKind?
}

struct RawValidation {
    var type: String
    var sqref: String
    var formula1: String?
    var formula2: String?
    var prompt: String
}

/// Liest ein Tabellenblatt direkt aus den Bytes (ohne XMLParser). Tabellen-XML ist einfach aufgebaut,
/// kann aber sehr groß sein (Google Sheets schreibt z. B. 50 MB in eine einzige Zeile – daran scheitert
/// der Standard-Parser). Dieser Leser braucht nur einen Durchlauf und wenig Speicher.
final class SheetStreamParser {
    private(set) var cells: [RawCellData] = []
    private(set) var validations: [RawValidation] = []

    static func parse(_ data: Data) throws -> SheetStreamParser {
        let parser = SheetStreamParser()
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            try parser.scan(buffer.bindMemory(to: UInt8.self))
        }
        return parser
    }

    private enum Capture { case none, value, formula, inline, validationFormula1, validationFormula2, sqref }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func scan(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        let count = bytes.count
        var index = 0
        var current: RawCellData?
        var capture = Capture.none
        var captured: [UInt8] = []
        var inInline = false
        var inPhonetic = false
        var validation: RawValidation?

        func finishCapture() -> String {
            let text = SheetStreamParser.decode(captured)
            captured.removeAll(keepingCapacity: true)
            return text
        }

        while index < count {
            // Text bis zum nächsten Tag
            let lt = UInt8(ascii: "<")
            var end = index
            while end < count && bytes[end] != lt { end += 1 }
            if capture != .none && end > index {
                captured.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[index..<end]))
            }
            index = end
            guard index < count else { break }
            index += 1 // „<“
            guard index < count else { break }

            let first = bytes[index]
            if first == UInt8(ascii: "?") || first == UInt8(ascii: "!") {
                // Verarbeitungsanweisung, Kommentar oder CDATA
                if index + 7 < count && bytes[index + 1] == UInt8(ascii: "[") && bytes[index + 2] == UInt8(ascii: "C") {
                    var close = index + 8
                    while close + 2 < count && !(bytes[close] == UInt8(ascii: "]") && bytes[close + 1] == UInt8(ascii: "]")
                                                   && bytes[close + 2] == UInt8(ascii: ">")) { close += 1 }
                    if capture != .none {
                        // CDATA-Inhalt unverändert übernehmen (ohne Entitäten-Auflösung markieren wir ihn roh)
                        let raw = Array(UnsafeBufferPointer(rebasing: bytes[(index + 8)..<min(close, count)]))
                        captured.append(contentsOf: SheetStreamParser.escape(raw))
                    }
                    index = close + 3
                } else if index + 2 < count && bytes[index + 1] == UInt8(ascii: "-") {
                    var close = index + 3
                    while close + 2 < count && !(bytes[close] == UInt8(ascii: "-") && bytes[close + 1] == UInt8(ascii: "-")
                                                   && bytes[close + 2] == UInt8(ascii: ">")) { close += 1 }
                    index = close + 3
                } else {
                    while index < count && bytes[index] != UInt8(ascii: ">") { index += 1 }
                    index += 1
                }
                continue
            }

            let closing = first == UInt8(ascii: "/")
            if closing { index += 1 }
            // Elementname (ohne Namensraum-Präfix)
            var nameStart = index
            while index < count, !SheetStreamParser.isNameEnd(bytes[index]) {
                if bytes[index] == UInt8(ascii: ":") { nameStart = index + 1 }
                index += 1
            }
            let name = SheetStreamParser.tagName(bytes, nameStart, index)

            if closing {
                while index < count && bytes[index] != UInt8(ascii: ">") { index += 1 }
                index += 1
                switch name {
                case .c:
                    if let cell = current { cells.append(cell) }
                    current = nil
                    inInline = false
                case .f:
                    if capture == .formula {
                        let text = finishCapture()
                        if !text.isEmpty { current?.formula = text }
                        capture = .none
                    } else if capture == .validationFormula1 || capture == .validationFormula2 {
                        // <x14:formula1><xm:f>…</xm:f></x14:formula1> – Text sammelt weiter
                    }
                case .v:
                    if capture == .value {
                        current?.value = finishCapture()
                        capture = .none
                    }
                case .t:
                    if capture == .inline {
                        let previous = current?.inlineText ?? ""
                        current?.inlineText = previous + finishCapture()
                        capture = .none
                    }
                case .rPh:
                    inPhonetic = false
                case .formula1:
                    if capture == .validationFormula1 { validation?.formula1 = finishCapture(); capture = .none }
                case .formula2:
                    if capture == .validationFormula2 { validation?.formula2 = finishCapture(); capture = .none }
                case .sqref:
                    if capture == .sqref { validation?.sqref = finishCapture(); capture = .none }
                case .dataValidation:
                    if let rule = validation { validations.append(rule) }
                    validation = nil
                case .is:
                    inInline = false
                default:
                    break
                }
                continue
            }

            // Attribute lesen
            var attributes: [(String, String)] = []
            var selfClosing = false
            while index < count {
                let byte = bytes[index]
                if byte == UInt8(ascii: ">") { index += 1; break }
                if byte == UInt8(ascii: "/") && index + 1 < count && bytes[index + 1] == UInt8(ascii: ">") {
                    selfClosing = true
                    index += 2
                    break
                }
                if SheetStreamParser.isSpace(byte) { index += 1; continue }
                guard name != .other else { index += 1; continue }
                var keyStart = index
                while index < count, bytes[index] != UInt8(ascii: "="), !SheetStreamParser.isSpace(bytes[index]),
                      bytes[index] != UInt8(ascii: ">") {
                    if bytes[index] == UInt8(ascii: ":") { keyStart = index + 1 }
                    index += 1
                }
                let key = String(decoding: UnsafeBufferPointer(rebasing: bytes[keyStart..<index]), as: UTF8.self)
                while index < count && bytes[index] != UInt8(ascii: "\"") && bytes[index] != UInt8(ascii: "'") {
                    if bytes[index] == UInt8(ascii: ">") { break }
                    index += 1
                }
                guard index < count, bytes[index] != UInt8(ascii: ">") else { continue }
                let quote = bytes[index]
                index += 1
                let valueStart = index
                while index < count && bytes[index] != quote { index += 1 }
                let raw = Array(UnsafeBufferPointer(rebasing: bytes[valueStart..<min(index, count)]))
                attributes.append((key, SheetStreamParser.decode(raw)))
                index += 1
            }
            func attribute(_ key: String) -> String? { attributes.first { $0.0 == key }?.1 }

            switch name {
            case .c:
                if let reference = attribute("r"), let address = CellAddress(reference) {
                    current = RawCellData(row: address.row, column: address.column, style: Int(attribute("s") ?? "") ?? 0,
                                          type: attribute("t") ?? "n", value: nil, inlineText: nil, formula: nil,
                                          formulaKind: nil)
                    if selfClosing {
                        cells.append(current!)
                        current = nil
                    }
                } else {
                    current = nil
                }
            case .f where current != nil:
                switch attribute("t") {
                case "shared": current?.formulaKind = .shared(index: attribute("si") ?? "", ref: attribute("ref"))
                case "array": current?.formulaKind = .array(ref: attribute("ref") ?? "")
                case "dataTable": current?.formulaKind = nil
                default: current?.formulaKind = .normal
                }
                if !selfClosing, attribute("t") != "dataTable" {
                    capture = .formula
                    captured.removeAll(keepingCapacity: true)
                }
            case .v where current != nil && !selfClosing:
                capture = .value
                captured.removeAll(keepingCapacity: true)
            case .is where current != nil:
                inInline = !selfClosing
                current?.inlineText = ""
            case .t where inInline && !inPhonetic && !selfClosing:
                capture = .inline
                captured.removeAll(keepingCapacity: true)
            case .rPh:
                inPhonetic = !selfClosing
            case .dataValidation:
                let rule = RawValidation(type: attribute("type") ?? "", sqref: attribute("sqref") ?? "",
                                         formula1: nil, formula2: nil, prompt: attribute("prompt") ?? "")
                if selfClosing { validations.append(rule) } else { validation = rule }
            case .formula1 where validation != nil && !selfClosing:
                capture = .validationFormula1
                captured.removeAll(keepingCapacity: true)
            case .formula2 where validation != nil && !selfClosing:
                capture = .validationFormula2
                captured.removeAll(keepingCapacity: true)
            case .sqref where validation != nil && !selfClosing:
                capture = .sqref
                captured.removeAll(keepingCapacity: true)
            default:
                break
            }
        }
    }

    private enum Tag { case c, f, v, t, `is`, rPh, dataValidation, formula1, formula2, sqref, other }

    private static func tagName(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int) -> Tag {
        let length = end - start
        switch length {
        case 1:
            switch bytes[start] {
            case UInt8(ascii: "c"): return .c
            case UInt8(ascii: "f"): return .f
            case UInt8(ascii: "v"): return .v
            case UInt8(ascii: "t"): return .t
            default: return .other
            }
        case 2:
            if bytes[start] == UInt8(ascii: "i") && bytes[start + 1] == UInt8(ascii: "s") { return .is }
            return .other
        case 3:
            return matches(bytes, start, "rPh") ? .rPh : .other
        case 5:
            return matches(bytes, start, "sqref") ? .sqref : .other
        case 8:
            if matches(bytes, start, "formula1") { return .formula1 }
            if matches(bytes, start, "formula2") { return .formula2 }
            return .other
        case 14:
            return matches(bytes, start, "dataValidation") ? .dataValidation : .other
        default:
            return .other
        }
    }

    private static func matches(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ text: StaticString) -> Bool {
        let length = text.utf8CodeUnitCount
        guard start + length <= bytes.count else { return false }
        let pointer = text.utf8Start
        for offset in 0..<length where bytes[start + offset] != pointer[offset] { return false }
        return true
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09
    }

    private static func isNameEnd(_ byte: UInt8) -> Bool {
        isSpace(byte) || byte == UInt8(ascii: ">") || byte == UInt8(ascii: "/")
    }

    /// Ersetzt XML-Entitäten (`&amp;`, `&lt;`, `&#228;` …).
    static func decode(_ bytes: [UInt8]) -> String {
        guard bytes.contains(UInt8(ascii: "&")) else { return String(decoding: bytes, as: UTF8.self) }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            guard byte == UInt8(ascii: "&"), let semicolon = bytes[index...].prefix(12).firstIndex(of: UInt8(ascii: ";"))
            else {
                result.append(byte)
                index += 1
                continue
            }
            let entity = String(decoding: bytes[(index + 1)..<semicolon], as: UTF8.self)
            switch entity {
            case "amp": result.append(UInt8(ascii: "&"))
            case "lt": result.append(UInt8(ascii: "<"))
            case "gt": result.append(UInt8(ascii: ">"))
            case "quot": result.append(UInt8(ascii: "\""))
            case "apos": result.append(UInt8(ascii: "'"))
            default:
                var scalar: UInt32?
                if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                    scalar = UInt32(entity.dropFirst(2), radix: 16)
                } else if entity.hasPrefix("#") {
                    scalar = UInt32(entity.dropFirst())
                }
                if let scalar, let unicode = UnicodeScalar(scalar) {
                    result.append(contentsOf: Array(String(Character(unicode)).utf8))
                } else {
                    result.append(contentsOf: bytes[index...semicolon])
                }
            }
            index = semicolon + 1
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// Für CDATA: „&“ maskieren, damit `decode` den Text unverändert lässt.
    private static func escape(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        for byte in bytes {
            if byte == UInt8(ascii: "&") { result.append(contentsOf: Array("&amp;".utf8)) } else { result.append(byte) }
        }
        return result
    }
}
