import Foundation

/// Eintrag aus dem Blatt „Updates-Log“ (dokumentierte Vertragswerte).
public struct UpdateLogEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(parameter)|\(date.timeIntervalSince1970)|\(row)" }
    public let row: Int
    public let date: Date
    public let parameter: String
    public let value: Double
    public let source: String
    public let note: String
    public let isActive: Bool
}

/// Eine editierbare Annahme aus dem Blatt „Eingaben“ (nur zur Anzeige).
public struct InputItem: Identifiable, Codable, Hashable, Sendable {
    public var id: Int { row }
    public let row: Int
    public let category: String
    public let label: String
    public let value: CellValue
    public let unit: String
    public let hint: String
}

public enum PlanDataError: Error, LocalizedError {
    case personsNotDetected
    case missingParameters([String])

    public var errorDescription: String? {
        switch self {
        case .personsNotDetected:
            return "Die beiden Personen konnten in der Excel-Datei nicht erkannt werden (benannte Zellen wie „…AZKPoints_63“ und „…Statutory_63“ fehlen)."
        case .missingParameters(let names):
            return "In der Excel-Datei fehlen benannte Zellen: \(names.prefix(12).joined(separator: ", "))\(names.count > 12 ? " …" : ""). Die App braucht die Tabelle im Stand ab 14.11.2026 (ein Modell, Blatt „Simulation“)."
        }
    }
}

/// Alle aus der Excel-Datei gelesenen Daten. Wird nur auf dem Gerät gehalten.
public struct PlanData: Sendable {
    /// Person mit Zeitwertkonto (AZK), z. B. Präfix der benannten Zellen.
    public let personA: String
    /// Zweite Person.
    public let personB: String
    public let parameters: [String: CellValue]
    public let inputs: [InputItem]
    public let updatesLog: [UpdateLogEntry]
    /// In der Datei gespeichertes Depot je Jahresende in heutigen € (Blatt „Simulation“), zum Abgleich der Rechnung.
    public let excelRealCapital: [Int: Double]
    /// Feste Zahlungen je Jahr in heutigen € (negativ = Ausgabe), z. B. die Mehrbeiträge einer Vertragsdynamik
    /// (benannte Bereiche `BAVYears` und `SignalMehrbeitragGlobal`).
    public let extraFlows: [Int: Double]
    public let importedAt: Date

    public init(personA: String, personB: String, parameters: [String: CellValue], inputs: [InputItem],
                updatesLog: [UpdateLogEntry], excelRealCapital: [Int: Double],
                extraFlows: [Int: Double] = [:], importedAt: Date) {
        self.personA = personA
        self.personB = personB
        self.parameters = parameters
        self.inputs = inputs
        self.updatesLog = updatesLog
        self.excelRealCapital = excelRealCapital
        self.extraFlows = extraFlows
        self.importedAt = importedAt
    }

    /// Ersetzt `{A}`/`{B}` durch die Personen-Präfixe.
    public func key(_ template: String) -> String {
        template.replacingOccurrences(of: "{A}", with: personA).replacingOccurrences(of: "{B}", with: personB)
    }

    public func number(_ template: String) -> Double? {
        parameters[key(template)]?.number
    }

    public func text(_ template: String) -> String? {
        parameters[key(template)]?.text
    }
}

public enum PlanImporter {
    public static let inputsSheet = "Eingaben"
    public static let updatesSheet = "Updates-Log"
    public static let simulationSheet = "Simulation"
    /// Kopfzeile der Spalte mit dem Depot am Jahresende in heutigen € (Blatt „Simulation“).
    public static let capitalColumnHeader = "Depot Jahresende (heutige"
    public static let yearRangeName = "BAVYears"
    public static let extraFlowRangeName = "SignalMehrbeitragGlobal"

    public static func load(url: URL) throws -> PlanData {
        try load(workbook: XLSXWorkbook(url: url))
    }

    public static func load(data: Data) throws -> PlanData {
        try load(workbook: XLSXWorkbook(data: data))
    }

    public static func load(workbook: XLSXWorkbook) throws -> PlanData {
        let parameters = try workbook.resolvedDefinedNames()
        let (personA, personB) = try detectPersons(in: Array(parameters.keys))

        let inputs = (try? readInputs(workbook)) ?? []
        let updates = (try? readUpdatesLog(workbook)) ?? []
        let excelCapital = (try? readExcelCapital(workbook)) ?? [:]
        let extraFlows = (try? readYearSeries(workbook, years: yearRangeName, values: extraFlowRangeName)) ?? [:]

        let data = PlanData(personA: personA, personB: personB, parameters: parameters, inputs: inputs,
                            updatesLog: updates, excelRealCapital: excelCapital,
                            extraFlows: extraFlows, importedAt: Date())
        _ = try ModelInputs(plan: data) // prüft, ob alle benötigten Werte vorhanden sind
        return data
    }

    /// Person A ist die Person mit Zeitwertkonto (`<Name>AZKPoints_63`), Person B die andere mit
    /// gesetzlicher Rente (`<Name>Statutory_63`).
    static func detectPersons(in names: [String]) throws -> (String, String) {
        func prefix(of name: String, suffix: String) -> String? {
            guard name.hasSuffix(suffix) else { return nil }
            let candidate = String(name.dropLast(suffix.count))
            guard let first = candidate.first, first.isUppercase, candidate.allSatisfy(\.isLetter) else { return nil }
            return candidate
        }
        guard let personA = names.compactMap({ prefix(of: $0, suffix: "AZKPoints_63") }).sorted().first else {
            throw PlanDataError.personsNotDetected
        }
        let others = names.compactMap { prefix(of: $0, suffix: "Statutory_63") }.filter { $0 != personA }.sorted()
        guard let personB = others.first else { throw PlanDataError.personsNotDetected }
        return (personA, personB)
    }

    static func readInputs(_ workbook: XLSXWorkbook) throws -> [InputItem] {
        let sheet = try workbook.sheet(named: inputsSheet)
        var items: [InputItem] = []
        var category = ""
        for row in 1...max(1, sheet.maxRow) {
            // Abschnittsüberschriften stehen als Text in Spalte A; Zahlen dort sind Jahre von Tabellenzeilen
            if case .string(let header)? = sheet.value(column: 1, row: row), !header.isEmpty, row > 5 {
                category = header
            }
            guard row > 5, let label = sheet.value(column: 2, row: row)?.text, !label.isEmpty,
                  let value = sheet.value(column: 3, row: row) else { continue }
            items.append(InputItem(row: row, category: category, label: label, value: value,
                                   unit: sheet.value(column: 4, row: row)?.text ?? "",
                                   hint: sheet.value(column: 5, row: row)?.text ?? ""))
        }
        return items
    }

    static func readUpdatesLog(_ workbook: XLSXWorkbook) throws -> [UpdateLogEntry] {
        let sheet = try workbook.sheet(named: updatesSheet)
        var raw: [(row: Int, date: Double, parameter: String, value: Double, source: String, note: String)] = []
        for row in 5...max(5, sheet.maxRow) {
            guard let serial = sheet.value(column: 1, row: row)?.number,
                  let parameter = sheet.value(column: 2, row: row)?.text, !parameter.isEmpty,
                  let value = sheet.value(column: 3, row: row)?.number else { continue }
            raw.append((row, serial, parameter, value,
                        sheet.value(column: 4, row: row)?.text ?? "",
                        sheet.value(column: 5, row: row)?.text ?? ""))
        }
        var latest: [String: Double] = [:]
        for entry in raw { latest[entry.parameter] = max(latest[entry.parameter] ?? -.infinity, entry.date) }
        return raw.map {
            UpdateLogEntry(row: $0.row, date: XLSXWorkbook.date(fromSerial: $0.date), parameter: $0.parameter,
                           value: $0.value, source: $0.source, note: $0.note, isActive: latest[$0.parameter] == $0.date)
        }
        .sorted { $0.date > $1.date }
    }

    /// Liest zwei gleich lange benannte Bereiche (Jahre, Beträge) als Jahr → Betrag; Nullen entfallen.
    static func readYearSeries(_ workbook: XLSXWorkbook, years: String, values: String) throws -> [Int: Double] {
        guard let yearCells = try workbook.values(inRange: years),
              let valueCells = try workbook.values(inRange: values) else { return [:] }
        var result: [Int: Double] = [:]
        for (yearCell, valueCell) in zip(yearCells, valueCells) {
            guard let year = yearCell?.number, let value = valueCell?.number, value != 0 else { continue }
            result[Int(year.rounded()), default: 0] += value
        }
        return result
    }

    /// Liest das Depot je Jahresende aus dem Blatt „Simulation“. Die Spalte wird über ihre Kopfzeile gefunden,
    /// damit zusätzliche Spalten in der Tabelle den Abgleich nicht stören.
    static func readExcelCapital(_ workbook: XLSXWorkbook) throws -> [Int: Double] {
        let sheet = try workbook.sheet(named: simulationSheet)
        var column: Int?
        for (address, value) in sheet.cells {
            guard case .string(let header) = value, header.hasPrefix(capitalColumnHeader),
                  let cell = CellAddress(address), cell.row == 1 else { continue }
            column = cell.column
        }
        guard let column else { return [:] }
        var result: [Int: Double] = [:]
        for row in 2...max(2, sheet.maxRow) {
            guard let year = sheet.value(column: 1, row: row)?.number,
                  let capital = sheet.value(column: column, row: row)?.number else { continue }
            result[Int(year)] = capital
        }
        return result
    }
}
