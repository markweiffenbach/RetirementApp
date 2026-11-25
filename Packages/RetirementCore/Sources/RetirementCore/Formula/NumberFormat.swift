import Foundation

/// Wendet Excel-Zahlenformate (z. B. `#,##0" €"`, `0.0%`, `dd.mm.yyyy`) an – Ausgabe in deutscher
/// Schreibweise (Punkt als Tausender-, Komma als Dezimaltrennzeichen), so wie Google Sheets mit
/// deutschem Gebietsschema sie zeigt.
public enum NumberFormat {
    /// Formatcode zu einer eingebauten Format-ID (ECMA-376, Teil 1, 18.8.30).
    public static func builtIn(_ id: Int) -> String {
        switch id {
        case 1: return "0"
        case 2: return "0.00"
        case 3: return "#,##0"
        case 4: return "#,##0.00"
        case 9: return "0%"
        case 10: return "0.00%"
        case 11: return "0.00E+00"
        case 14: return "dd.mm.yyyy"
        case 15: return "d-mmm-yy"
        case 16: return "d-mmm"
        case 17: return "mmm-yy"
        case 18: return "h:mm AM/PM"
        case 20: return "h:mm"
        case 22: return "dd.mm.yyyy hh:mm"
        case 37: return "#,##0 ;(#,##0)"
        case 38: return "#,##0 ;[Red](#,##0)"
        case 39: return "#,##0.00;(#,##0.00)"
        case 40: return "#,##0.00;[Red](#,##0.00)"
        case 49: return "@"
        default: return "General"
        }
    }

    /// Formatiert einen Zellwert für die Anzeige.
    public static func display(_ value: Value, code: String) -> String {
        switch value {
        case .number(let number): return format(number, code: code)
        case .string(let text):
            // Textabschnitt (4. Abschnitt) wird selten genutzt – Text bleibt Text
            return text
        case .bool(let flag): return flag ? "WAHR" : "FALSCH"
        case .error(let error): return error.rawValue
        case .empty: return ""
        case .array(let matrix): return display(matrix.items.first ?? .empty, code: code)
        }
    }

    /// Formatiert eine Zahl mit einem Formatcode (auch für die Tabellenfunktion TEXT).
    public static func format(_ value: Double, code rawCode: String) -> String {
        let code = rawCode.trimmingCharacters(in: .whitespaces)
        if code.isEmpty || code.caseInsensitiveCompare("General") == .orderedSame || code == "@" {
            return NumberFormatter.general(value)
        }
        let sections = splitSections(code)
        var section = sections[0]
        var number = value
        if value < 0, sections.count > 1 {
            section = sections[1]
            number = -value
        } else if value == 0, sections.count > 2 {
            section = sections[2]
        }
        // Ohne eigenen Abschnitt für negative Zahlen setzt `render` das Minuszeichen davor
        return render(number, section: section)
    }

    private static func splitSections(_ code: String) -> [String] {
        var sections: [String] = []
        var current = ""
        var inQuotes = false
        var escape = false
        for char in code {
            if escape {
                current.append(char)
                escape = false
                continue
            }
            if char == "\\" { escape = true; current.append(char); continue }
            if char == "\"" { inQuotes.toggle() }
            if char == ";" && !inQuotes {
                sections.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        sections.append(current)
        return sections
    }

    private static func isDateCode(_ section: String) -> Bool {
        let stripped = stripLiterals(section).lowercased()
        return stripped.contains("yy") || stripped.contains("dd") || stripped.contains("mmm")
            || (stripped.contains("d") && stripped.contains("m") && !stripped.contains("0") && !stripped.contains("#"))
            || stripped.contains("hh")
    }

    private static func stripLiterals(_ section: String) -> String {
        var result = ""
        var inQuotes = false
        var escape = false
        var inBracket = false
        for char in section {
            if escape { escape = false; continue }
            if char == "\\" { escape = true; continue }
            if char == "\"" { inQuotes.toggle(); continue }
            if inQuotes { continue }
            if char == "[" { inBracket = true; continue }
            if char == "]" { inBracket = false; continue }
            if inBracket { continue }
            result.append(char)
        }
        return result
    }

    private static func render(_ value: Double, section: String) -> String {
        if isDateCode(section) { return renderDate(value, section: section) }

        // Platzhalter-Teil und Literale trennen
        var prefix = "", suffix = ""
        var numberPart = ""
        var inQuotes = false
        var escape = false
        var inBracket = false
        var seenNumber = false
        var finishedNumber = false
        var percent = 0
        var scientific = false
        for char in section {
            if escape {
                if seenNumber { suffix.append(char) } else { prefix.append(char) }
                escape = false
                continue
            }
            if char == "\\" { escape = true; continue }
            if char == "\"" { inQuotes.toggle(); continue }
            if inQuotes {
                if seenNumber { suffix.append(char) } else { prefix.append(char) }
                continue
            }
            if char == "[" { inBracket = true; continue }
            if char == "]" { inBracket = false; continue }
            if inBracket { continue }
            if char == "_" || char == "*" { escape = true; continue } // Füll-/Abstandszeichen: nächstes Zeichen ignorieren
            if "0#?.,".contains(char) && !finishedNumber {
                numberPart.append(char)
                seenNumber = true
                continue
            }
            if (char == "E" || char == "e") && seenNumber {
                scientific = true
                numberPart.append("E")
                continue
            }
            if scientific && ("+-0123456789".contains(char)) {
                numberPart.append(char)
                continue
            }
            if char == "%" { percent += 1 }
            if seenNumber {
                finishedNumber = true
                suffix.append(char)
            } else {
                prefix.append(char)
            }
        }

        var number = value
        for _ in 0..<percent { number *= 100 }

        if scientific {
            let decimals = numberPart.split(separator: "E").first.map { part -> Int in
                guard let dot = part.firstIndex(of: ".") else { return 0 }
                return part[part.index(after: dot)...].filter { $0 == "0" || $0 == "#" }.count
            } ?? 2
            let text = String(format: "%.\(decimals)E", number).replacingOccurrences(of: ".", with: ",")
            return prefix + text + suffix
        }

        // Kommas am Ende des Zahlenteils skalieren durch 1000
        var integerSpec = numberPart
        var decimalSpec = ""
        if let dot = numberPart.firstIndex(of: ".") {
            integerSpec = String(numberPart[..<dot])
            decimalSpec = String(numberPart[numberPart.index(after: dot)...])
        }
        while integerSpec.hasSuffix(",") && decimalSpec.isEmpty {
            integerSpec.removeLast()
            number /= 1000
        }
        while decimalSpec.hasSuffix(",") {
            decimalSpec.removeLast()
            number /= 1000
        }
        let grouping = integerSpec.contains(",")
        let minIntegerDigits = integerSpec.filter { $0 == "0" }.count
        let fixedDecimals = decimalSpec.filter { $0 == "0" }.count
        let optionalDecimals = decimalSpec.filter { $0 == "#" || $0 == "?" }.count
        let decimals = fixedDecimals + optionalDecimals

        let negative = number < 0
        let rounded = roundHalfAwayFromZero(abs(number), digits: decimals)
        var text = String(format: "%.\(decimals)f", rounded)
        var integerText = text
        var fractionText = ""
        if let dot = text.firstIndex(of: ".") {
            integerText = String(text[..<dot])
            fractionText = String(text[text.index(after: dot)...])
        }
        // Optionale Nachkommastellen ohne Wert entfernen
        while fractionText.count > fixedDecimals && fractionText.hasSuffix("0") { fractionText.removeLast() }
        if integerText == "0" && minIntegerDigits == 0 { integerText = "" }
        while integerText.count < minIntegerDigits { integerText = "0" + integerText }
        if grouping { integerText = group(integerText) }
        text = integerText
        if !fractionText.isEmpty || (decimals > 0 && fixedDecimals > 0) {
            text += "," + fractionText
        } else if decimalSpec.isEmpty == false && fractionText.isEmpty && fixedDecimals == 0 {
            // Format wie "0." zeigt das Trennzeichen – selten, daher weglassen
        }
        if text.isEmpty { text = "0" }
        let isZero = rounded == 0
        return (negative && !isZero ? "-" : "") + prefix + text + suffix
    }

    static func roundHalfAwayFromZero(_ value: Double, digits: Int) -> Double {
        let factor = pow(10.0, Double(digits))
        let scaled = (value * factor * 1e9).rounded() / 1e9
        return scaled.rounded(.toNearestOrAwayFromZero) / factor
    }

    private static func group(_ digits: String) -> String {
        guard digits.count > 3 else { return digits }
        var result = ""
        for (index, char) in digits.reversed().enumerated() {
            if index > 0 && index % 3 == 0 { result.append(".") }
            result.append(char)
        }
        return String(result.reversed())
    }

    private static func renderDate(_ serial: Double, section: String) -> String {
        let date = SerialDate.components(fromSerial: serial)
        let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September",
                          "Oktober", "November", "Dezember"]
        var result = ""
        let chars = Array(section)
        var index = 0
        var inQuotes = false
        while index < chars.count {
            let char = chars[index]
            if char == "\"" { inQuotes.toggle(); index += 1; continue }
            if inQuotes { result.append(char); index += 1; continue }
            if char == "\\" {
                if index + 1 < chars.count { result.append(chars[index + 1]) }
                index += 2
                continue
            }
            if char == "[" {
                while index < chars.count && chars[index] != "]" { index += 1 }
                index += 1
                continue
            }
            let lower = Character(char.lowercased())
            if "ydmhs".contains(lower) {
                var count = 0
                while index < chars.count && Character(chars[index].lowercased()) == lower {
                    count += 1
                    index += 1
                }
                switch lower {
                case "y": result += count <= 2 ? String(format: "%02d", date.year % 100) : String(date.year)
                case "d": result += count == 1 ? String(date.day) : String(format: "%02d", date.day)
                case "m":
                    if count >= 4 { result += monthNames[date.month - 1] }
                    else if count == 3 { result += String(monthNames[date.month - 1].prefix(3)) }
                    else if count == 2 { result += String(format: "%02d", date.month) }
                    else { result += String(date.month) }
                case "h": result += count == 1 ? String(date.hour) : String(format: "%02d", date.hour)
                case "s": result += String(format: "%02d", date.second)
                default: break
                }
                continue
            }
            result.append(char)
            index += 1
        }
        return result
    }
}

/// Excel-Datumswerte (1900-System, Tag 1 = 1.1.1900; Excel zählt fälschlich den 29.2.1900 mit).
public enum SerialDate {
    public struct Components {
        public let year: Int
        public let month: Int
        public let day: Int
        public let hour: Int
        public let second: Int
    }

    public static func serial(year: Int, month: Int, day: Int) -> Double {
        var y = year
        var m = month
        // Monatsüberlauf wie Excel (DATE(2026;13;1) = 1.1.2027)
        y += (m - 1).floorDiv(12)
        m = (m - 1).floorMod(12) + 1
        let days = daysFromCivil(year: y, month: m, day: 1) + (day - 1)
        let base = daysFromCivil(year: 1899, month: 12, day: 30)
        return Double(days - base)
    }

    public static func components(fromSerial serial: Double) -> Components {
        let whole = Int(serial.rounded(.down))
        let base = daysFromCivil(year: 1899, month: 12, day: 30)
        let (year, month, day) = civilFromDays(whole + base)
        let seconds = Int(((serial - Double(whole)) * 86_400).rounded())
        return Components(year: year, month: month, day: day, hour: seconds / 3600, second: seconds % 60)
    }

    public static func date(fromSerial serial: Double) -> Date {
        Date(timeIntervalSince1970: (serial - 25_569) * 86_400)
    }

    // Algorithmen von Howard Hinnant (proleptischer gregorianischer Kalender)
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func civilFromDays(_ days: Int) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (m <= 2 ? y + 1 : y, m, d)
    }
}

private extension Int {
    func floorDiv(_ divisor: Int) -> Int {
        let quotient = self / divisor
        return (self % divisor != 0 && (self < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }

    func floorMod(_ divisor: Int) -> Int {
        let remainder = self % divisor
        return remainder < 0 ? remainder + divisor : remainder
    }
}
