import Foundation

/// Eine Annahme aus dem Blatt „Eingaben“ (Zeile mit Beschriftung in B, Wert in C, Einheit in D, Hinweis in E).
public struct InputItem: Identifiable, Hashable, Sendable {
    public enum Control: Hashable, Sendable {
        /// Auswahl aus festen Texten (Auswahlliste der Zelle oder Texte, mit denen Formeln die Zelle vergleichen).
        case choice([String])
        case percent(minimum: Double?, maximum: Double?)
        case year(minimum: Double?, maximum: Double?)
        case date
        case amount(unit: String, minimum: Double?, maximum: Double?)
        case number(unit: String, minimum: Double?, maximum: Double?)
        case text
        /// Formel – wird berechnet, nicht eingegeben.
        case computed
        /// Feste Tatsache (z. B. Geburtsjahr, Jahr des Rentenbeginns mit 63/67) – nur zur Anzeige.
        case fixed
    }

    public var id: CellKey { key }
    public let key: CellKey
    public let section: String
    public let label: String
    public let unit: String
    public let hint: String
    public let control: Control
    /// Wert aus der Datei.
    public let original: Value

    public var address: String { key.a1 }
    public var isEditable: Bool { control != .computed && control != .fixed }
}

public enum PlanInputs {
    public static let sheetName = "Eingaben"

    /// Alle Eingabezeilen in Blatt-Reihenfolge.
    public static func items(in workbook: WorkbookModel) -> [InputItem] {
        guard let sheetIndex = workbook.sheetIndex(sheetName) else { return [] }
        let sheet = workbook.sheets[sheetIndex]
        let comparedTexts = comparisonLiterals(in: workbook)
        let headerRow = (1...min(10, max(1, sheet.rowCount))).first { row in
            sheet.cell(row: row, column: 3).flatMap { $0.cached.string }?.lowercased() == "wert"
        } ?? 0

        var items: [InputItem] = []
        var section = ""
        for row in (headerRow + 1)...max(headerRow + 1, sheet.rowCount) {
            let sectionText = sheet.cell(row: row, column: 1)?.cached.string ?? ""
            if !sectionText.isEmpty { section = sectionText }
            guard let labelCell = sheet.cell(row: row, column: 2), let label = labelCell.cached.string, !label.isEmpty,
                  let valueCell = sheet.cell(row: row, column: 3) else { continue }
            let key = CellKey(sheet: sheetIndex, row: row, column: 3)
            let unit = (sheet.cell(row: row, column: 4)?.cached.concatenationText ?? "").trimmingCharacters(in: .whitespaces)
            let hint = sheet.cell(row: row, column: 5)?.cached.concatenationText ?? ""
            var control = makeControl(cell: valueCell, unit: unit, validation: sheet.validation(row: row, column: 3),
                                      literals: comparedTexts[key] ?? [], style: workbook.style(of: valueCell))
            if control != .computed && isFixedFact(label) { control = .fixed }
            let original: Value
            if case .constant(let value) = valueCell.content { original = value } else { original = valueCell.cached }
            items.append(InputItem(key: key, section: section, label: label, unit: unit, hint: hint, control: control,
                                   original: original))
        }
        return items
    }

    /// Eingaben, die feste Tatsachen sind und in der App nicht verstellt werden sollen.
    static func isFixedFact(_ label: String) -> Bool {
        let lower = label.lowercased()
        if lower.contains("geburtsjahr") { return true }
        // „Person A: Rentenbeginn mit 63 (Jahr, mit Abschlag)“ – das Jahr steht fest, die Wahl 63/67 nicht
        if lower.contains("rentenbeginn mit 63 (jahr") || lower.contains("rentenbeginn mit 67 (jahr") { return true }
        return false
    }

    private static func makeControl(cell: CellModel, unit: String, validation: DataValidation?, literals: Set<String>,
                                    style: CellStyle) -> InputItem.Control {
        guard case .constant(let value) = cell.content else { return .computed }
        if let validation, validation.kind == .list, !validation.options.isEmpty {
            return .choice(validation.options)
        }
        let lowerUnit = unit.lowercased()
        switch value {
        case .string(let text):
            var options = literals
            options.insert(text)
            if ["ja", "nein"].contains(text.lowercased()) { options.formUnion(["Ja", "Nein"]) }
            if options.count > 1 {
                // „Ja“ vor „Nein“, sonst in Dateireihenfolge der Vergleiche alphabetisch
                let sorted = options.sorted { a, b in
                    if a == "Ja" { return true }
                    if b == "Ja" { return false }
                    return a.localizedStandardCompare(b) == .orderedAscending
                }
                return .choice(sorted)
            }
            return .text
        case .number:
            let minimum = validation?.minimum, maximum = validation?.maximum
            if lowerUnit.hasPrefix("%") || style.numberFormat.contains("%") {
                return .percent(minimum: minimum, maximum: maximum)
            }
            if lowerUnit == "jahr" { return .year(minimum: minimum, maximum: maximum) }
            if lowerUnit == "datum" || style.numberFormat.lowercased().contains("yy") { return .date }
            if lowerUnit.contains("€") || style.numberFormat.contains("€") {
                return .amount(unit: unit, minimum: minimum, maximum: maximum)
            }
            return .number(unit: unit, minimum: minimum, maximum: maximum)
        case .bool:
            return .choice(["WAHR", "FALSCH"])
        default:
            return .text
        }
    }

    /// Texte, mit denen Formeln eine Eingabezelle vergleichen (`=WENN(Eingaben!C8="67 (ohne Abschlag)";…)`),
    /// auch über reine Verweiszellen und benannte Bereiche hinweg. So lassen sich Auswahlmöglichkeiten
    /// anbieten, auch wenn die Zelle keine Auswahlliste hat.
    static func comparisonLiterals(in workbook: WorkbookModel) -> [CellKey: Set<String>] {
        // Reine Verweiszellen (=Eingaben!C8) auf ihr Ziel abbilden
        var alias: [CellKey: CellKey] = [:]
        for (sheetIndex, sheet) in workbook.sheets.enumerated() {
            for cell in sheet.cells {
                guard case .formula(let id) = cell.content, workbook.formulas.indices.contains(id),
                      case .cell(let target) = workbook.formulas[id].expression else { continue }
                let context = EvaluationContext(sheet: sheetIndex, row: cell.row, column: cell.column)
                let resolved = target.resolve(context)
                alias[CellKey(sheet: sheetIndex, row: cell.row, column: cell.column)] =
                    CellKey(sheet: resolved.sheet, row: resolved.row, column: resolved.column)
            }
        }
        func root(_ key: CellKey) -> CellKey {
            var current = key
            var steps = 0
            while let next = alias[current], steps < 20 {
                current = next
                steps += 1
            }
            return current
        }

        var result: [CellKey: Set<String>] = [:]
        func visit(_ expression: Expression) {
            switch expression {
            case .binary(let op, let lhs, let rhs):
                if op == .equal || op == .notEqual {
                    for (reference, literal) in [(lhs, rhs), (rhs, lhs)] {
                        guard case .string(let text) = literal, !text.isEmpty,
                              case .cell(let target) = reference, target.sheet >= 0,
                              target.rowAbsolute, target.columnAbsolute else { continue }
                        let key = root(CellKey(sheet: target.sheet, row: target.row, column: target.column))
                        result[key, default: []].insert(text)
                    }
                }
                visit(lhs)
                visit(rhs)
            case .unary(_, let operand):
                visit(operand)
            case .call(_, let arguments), .unknownFunction(_, let arguments):
                arguments.forEach(visit)
            case .letBinding(_, let values, let body):
                values.forEach(visit)
                visit(body)
            default:
                break
            }
        }
        workbook.formulas.forEach { visit($0.expression) }
        return result
    }

    /// Eingabezelle hinter einem benannten Bereich (folgt Verweisen wie `Berechnung!C5 = Eingaben!C7`).
    public static func inputCell(forName name: String, in workbook: WorkbookModel) -> CellKey? {
        guard let area = workbook.definedName(name)?.area else { return nil }
        var key = CellKey(sheet: area.sheet, row: area.top, column: area.left)
        for _ in 0..<20 {
            guard let cell = workbook.sheets[key.sheet].cell(row: key.row, column: key.column) else { return nil }
            switch cell.content {
            case .constant:
                return key
            case .formula(let id):
                guard case .cell(let target) = workbook.formulas[id].expression else { return nil }
                let resolved = target.resolve(EvaluationContext(sheet: key.sheet, row: key.row, column: key.column))
                key = CellKey(sheet: resolved.sheet, row: resolved.row, column: resolved.column)
            default:
                return nil
            }
        }
        return nil
    }
}
