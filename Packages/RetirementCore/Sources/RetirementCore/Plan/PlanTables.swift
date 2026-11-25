import Foundation

/// Jahr-für-Jahr-Tabelle aus dem Blatt „Simulation“ (Kopfzeile mit „Jahr“, darunter je Jahr eine Zeile).
public struct YearTable: Hashable, Sendable {
    public struct Row: Hashable, Sendable, Identifiable {
        public var id: Int { year }
        public let year: Int
        public let sheetRow: Int
        public let cells: [DisplayValue]
    }

    public let sheetName: String
    public let headers: [String]
    public let rows: [Row]

    /// Spaltenindex (in `headers`) der ersten Überschrift, die alle Stichworte enthält.
    public func column(_ keywords: String...) -> Int? {
        headers.firstIndex { header in
            let lower = header.lowercased()
            return keywords.allSatisfy { lower.contains($0.lowercased()) }
        }
    }

    public func row(year: Int) -> Row? { rows.first { $0.year == year } }

    public func number(_ column: Int?, year: Int) -> Double? {
        guard let column, let row = row(year: year), row.cells.indices.contains(column) else { return nil }
        return row.cells[column].number
    }

    /// Spalte „Depot Jahresende (heutige €)“ bzw. die erste Depot-Jahresende-Spalte.
    public var realDepotColumn: Int? {
        column("depot", "jahresende", "heutige") ?? column("depot", "jahresende", "real") ?? column("depot", "jahresende")
    }

    public var nominalDepotColumn: Int? { column("depot", "jahresende", "nominal") }
    public var withdrawalColumn: Int? { column("entnahme", "netto") ?? column("entnahme") }
    public var contributionColumn: Int? { column("einzahlung") }

    /// Personen aus Überschriften wie „Alter Alex“.
    public var persons: [String] {
        headers.compactMap { header in
            let parts = header.split(separator: " ")
            guard parts.count == 2, parts[0].lowercased() == "alter" else { return nil }
            return String(parts[1])
        }
    }

    /// Nur Jahr → Depot (heutige €), ohne die übrigen Spalten zu formatieren (schneller für Analysen).
    public static func depotSeries(sheet name: String = "Simulation", calculation: Calculation) -> [Int: Double] {
        let workbook = calculation.workbook
        guard let sheetIndex = workbook.sheetIndex(name) else { return [:] }
        let sheet = workbook.sheets[sheetIndex]
        guard sheet.rowCount > 0, sheet.columnCount > 0 else { return [:] }
        var headerRow = 0, yearColumn = 0
        var headers: [Int: String] = [:]
        search: for row in 1...min(10, sheet.rowCount) {
            for column in 1...sheet.columnCount {
                if let text = sheet.cell(row: row, column: column)?.cached.string,
                   text.trimmingCharacters(in: .whitespaces).lowercased() == "jahr" {
                    headerRow = row
                    yearColumn = column
                    break search
                }
            }
        }
        guard headerRow > 0 else { return [:] }
        for column in 1...sheet.columnCount {
            if let text = sheet.cell(row: headerRow, column: column)?.cached.string { headers[column] = text.lowercased() }
        }
        func find(_ keywords: [String]) -> Int? {
            headers.keys.sorted().first { column in keywords.allSatisfy { headers[column]!.contains($0) } }
        }
        guard let depotColumn = find(["depot", "jahresende", "heutige"]) ?? find(["depot", "jahresende", "real"])
                ?? find(["depot", "jahresende"]), headerRow < sheet.rowCount else { return [:] }
        var result: [Int: Double] = [:]
        for row in (headerRow + 1)...sheet.rowCount {
            guard case .number(let year) = calculation.value(sheet: sheetIndex, row: row, column: yearColumn) else { continue }
            if let value = calculation.value(sheet: sheetIndex, row: row, column: depotColumn).number {
                result[Int(year)] = value
            }
        }
        return result
    }

    public static func build(sheet name: String = "Simulation", calculation: Calculation) -> YearTable? {
        let workbook = calculation.workbook
        guard let sheetIndex = workbook.sheetIndex(name) else { return nil }
        let sheet = workbook.sheets[sheetIndex]
        guard sheet.rowCount > 0, sheet.columnCount > 0 else { return nil }
        // Kopfzeile: erste Zeile, in der eine Zelle „Jahr“ heißt
        var headerRow = 0, yearColumn = 0
        search: for row in 1...min(10, sheet.rowCount) {
            for column in 1...sheet.columnCount {
                if let text = sheet.cell(row: row, column: column)?.cached.string,
                   text.trimmingCharacters(in: .whitespaces).lowercased() == "jahr" {
                    headerRow = row
                    yearColumn = column
                    break search
                }
            }
        }
        guard headerRow > 0 else { return nil }
        let lastColumn = (1...sheet.columnCount).last { sheet.cell(row: headerRow, column: $0) != nil } ?? sheet.columnCount
        let headers = (1...lastColumn).map {
            calculation.value(sheet: sheetIndex, row: headerRow, column: $0).concatenationText
        }
        var rows: [Row] = []
        if headerRow < sheet.rowCount {
            for row in (headerRow + 1)...sheet.rowCount {
                guard case .number(let year) = calculation.value(sheet: sheetIndex, row: row, column: yearColumn) else {
                    continue
                }
                let cells = (1...lastColumn).map { column -> DisplayValue in
                    let value = calculation.value(sheet: sheetIndex, row: row, column: column)
                    let style = workbook.style(of: sheet.cell(row: row, column: column))
                    return DisplayValue(text: NumberFormat.display(value, code: style.numberFormat), number: value.number,
                                        key: CellKey(sheet: sheetIndex, row: row, column: column))
                }
                rows.append(Row(year: Int(year), sheetRow: row, cells: cells))
            }
        }
        return YearTable(sheetName: sheet.name, headers: headers, rows: rows)
    }
}

/// Eintrag im Blatt „Updates-Log“.
public struct LogEntry: Hashable, Sendable, Identifiable {
    public var id: Int { row }
    public let row: Int
    public let date: String
    public let parameter: String
    public let value: String
    public let source: String
    public let note: String
    public let isActive: Bool
}

/// Absatz eines reinen Textblatts (Anleitung, Change-Log).
public struct TextParagraph: Hashable, Sendable, Identifiable {
    public var id: Int { row }
    public let row: Int
    public let heading: String?
    public let body: String
    public let isTitle: Bool
}

public enum PlanTables {
    /// Einträge des Updates-Logs, neueste zuerst.
    public static func updatesLog(sheet name: String = "Updates-Log", calculation: Calculation) -> [LogEntry] {
        let workbook = calculation.workbook
        guard let sheetIndex = workbook.sheetIndex(name) else { return [] }
        let sheet = workbook.sheets[sheetIndex]
        guard sheet.rowCount > 0 else { return [] }
        let headerRow = (1...min(10, sheet.rowCount)).first { row in
            sheet.cell(row: row, column: 2)?.cached.string?.lowercased().contains("parameter") == true
        } ?? 4
        func text(_ row: Int, _ column: Int) -> String {
            let value = calculation.value(sheet: sheetIndex, row: row, column: column)
            let style = workbook.style(of: sheet.cell(row: row, column: column))
            return NumberFormat.display(value, code: style.numberFormat)
        }
        var entries: [(serial: Double, entry: LogEntry)] = []
        guard headerRow < sheet.rowCount else { return [] }
        for row in (headerRow + 1)...sheet.rowCount {
            let parameter = text(row, 2).trimmingCharacters(in: .whitespaces)
            guard !parameter.isEmpty, case .number(let serial) = calculation.value(sheet: sheetIndex, row: row, column: 1)
            else { continue }
            let dateText = NumberFormat.format(serial, code: "dd.mm.yyyy")
            let activeText = text(row, 6).lowercased()
            let entry = LogEntry(row: row, date: dateText, parameter: parameter, value: text(row, 3),
                                 source: text(row, 4), note: text(row, 5),
                                 isActive: activeText.hasPrefix("ja") || activeText.contains("✓") || activeText == "wahr")
            entries.append((serial, entry))
        }
        return entries.sorted { $0.serial > $1.serial || ($0.serial == $1.serial && $0.entry.row > $1.entry.row) }.map(\.entry)
    }

    /// Text eines Blatts als Absätze (z. B. „Anleitung“, „Change-Log“).
    public static func paragraphs(sheet name: String, calculation: Calculation) -> [TextParagraph] {
        let workbook = calculation.workbook
        guard let sheetIndex = workbook.sheetIndex(name) else { return [] }
        let sheet = workbook.sheets[sheetIndex]
        var rows: [Int: [(Int, String)]] = [:]
        for cell in sheet.cells {
            let value = calculation.value(sheet: sheetIndex, row: cell.row, column: cell.column)
            let text = NumberFormat.display(value, code: workbook.style(of: cell).numberFormat)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            rows[cell.row, default: []].append((cell.column, text))
        }
        var result: [TextParagraph] = []
        for row in rows.keys.sorted() {
            let cells = rows[row]!.sorted { $0.0 < $1.0 }.map(\.1)
            if cells.count == 1 {
                result.append(TextParagraph(row: row, heading: nil, body: cells[0], isTitle: result.isEmpty))
            } else {
                result.append(TextParagraph(row: row, heading: cells[0], body: cells.dropFirst().joined(separator: "\n"),
                                            isTitle: false))
            }
        }
        return result
    }
}
