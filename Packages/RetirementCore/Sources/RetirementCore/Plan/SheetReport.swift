import Foundation

/// Ein angezeigter Zellwert: formatierter Text plus Zahl (für Vergleiche).
public struct DisplayValue: Hashable, Sendable {
    public let text: String
    public let number: Double?
    public let key: CellKey?

    public init(text: String, number: Double?, key: CellKey? = nil) {
        self.text = text
        self.number = number
        self.key = key
    }

    public var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Eine Kennzahl-Kachel (Beschriftung, Wert, Erläuterung) – z. B. „Depot im Zieljahr“.
public struct ReportTile: Hashable, Sendable, Identifiable {
    public var id: String { value.key.map { "\($0.sheet)-\($0.row)-\($0.column)" } ?? label }
    public let label: String
    public let value: DisplayValue
    public let detail: String
}

/// Inhaltsblöcke eines Tabellenblatts, wie die App sie darstellt.
public enum ReportBlock: Hashable, Sendable {
    case title(String)
    case section(String)
    case tiles([ReportTile])
    case bullet(String)
    case text(String)
    case table(header: [String], rows: [[DisplayValue]])
    case chart(ChartModel)
}

/// Erkennt den Aufbau eines „Bericht“-Blatts (Dashboard, Monte Carlo …) und liefert ihn als Blöcke:
/// Überschriften, Kachelreihen (Beschriftung / Wert / Erläuterung in Spalten mit Abstand),
/// Tabellen (zusammenhängende Spalten mit Kopfzeile), Aufzählungen und Diagramme an ihrer Position.
public enum SheetReport {
    public static func blocks(sheet name: String, calculation: Calculation) -> [ReportBlock] {
        let workbook = calculation.workbook
        guard let sheetIndex = workbook.sheetIndex(name) else { return [] }
        let sheet = workbook.sheets[sheetIndex]

        // Zeilen mit sichtbarem Inhalt
        var rows: [Int: [(column: Int, value: DisplayValue, style: CellStyle)]] = [:]
        for cell in sheet.cells {
            let value = calculation.value(sheet: sheetIndex, row: cell.row, column: cell.column)
            let style = workbook.style(of: cell)
            let text = NumberFormat.display(value, code: style.numberFormat).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if case .error(.na) = value { continue }
            let display = DisplayValue(text: text, number: value.number,
                                       key: CellKey(sheet: sheetIndex, row: cell.row, column: cell.column))
            rows[cell.row, default: []].append((cell.column, display, style))
        }
        for key in rows.keys { rows[key]?.sort { $0.column < $1.column } }
        let rowNumbers = rows.keys.sorted()

        var placed: [(row: Int, order: Int, block: ReportBlock)] = []
        var index = 0
        var sawTitle = false
        while index < rowNumbers.count {
            let row = rowNumbers[index]
            let cells = rows[row] ?? []
            if cells.count == 1 {
                let text = cells[0].value.text
                if !sawTitle {
                    placed.append((row, 0, .title(text)))
                    sawTitle = true
                } else if isSectionHeader(text, style: cells[0].style) {
                    placed.append((row, 0, .section(text)))
                } else if text.hasPrefix("▸") || text.hasPrefix("•") || text.hasPrefix("-") {
                    placed.append((row, 0, .bullet(text.trimmingCharacters(in: CharacterSet(charactersIn: "▸•- ")))))
                } else {
                    placed.append((row, 0, .text(text)))
                }
                index += 1
                continue
            }

            let columns = cells.map(\.column)
            let contiguous = (columns.last! - columns.first! + 1) == columns.count
            if !contiguous {
                // Kachelreihe: Beschriftungen, darunter Werte, darunter optional Erläuterungen
                let labelColumns = Set(columns)
                var consumed = 1
                var values: [Int: DisplayValue] = [:]
                var details: [Int: String] = [:]
                if index + 1 < rowNumbers.count, rowNumbers[index + 1] == row + 1,
                   let next = rows[row + 1], Set(next.map(\.column)).isSubset(of: labelColumns) {
                    for cell in next { values[cell.column] = cell.value }
                    consumed = 2
                    if index + 2 < rowNumbers.count, rowNumbers[index + 2] == row + 2,
                       let third = rows[row + 2], Set(third.map(\.column)).isSubset(of: labelColumns),
                       !(index + 3 < rowNumbers.count && rowNumbers[index + 3] == row + 3
                         && Set(rows[row + 3]?.map(\.column) ?? []).isSubset(of: labelColumns)
                         && (rows[row + 3]?.count ?? 0) > 1) {
                        for cell in third { details[cell.column] = cell.value.text }
                        consumed = 3
                    }
                }
                if consumed == 1 {
                    // Nur eine Zeile mit Lücken: als Text zusammenfassen
                    placed.append((row, 0, .text(cells.map(\.value.text).joined(separator: " · "))))
                } else {
                    let tiles = cells.map { cell in
                        ReportTile(label: cell.value.text,
                                   value: values[cell.column] ?? DisplayValue(text: "–", number: nil),
                                   detail: details[cell.column] ?? "")
                    }
                    placed.append((row, 0, .tiles(tiles)))
                }
                index += consumed
                continue
            }

            // Tabelle: Kopfzeile mit zusammenhängenden Spalten, danach Zeilen bis zur nächsten Leerzeile
            let first = columns.first!, last = columns.last!
            let header = (first...last).map { column in cells.first { $0.column == column }?.value.text ?? "" }
            var tableRows: [[DisplayValue]] = []
            var cursor = index + 1
            while cursor < rowNumbers.count, rowNumbers[cursor] == rowNumbers[cursor - 1] + 1,
                  let cellsInRow = rows[rowNumbers[cursor]], cellsInRow.count > 1 || header.count == 1,
                  cellsInRow.allSatisfy({ $0.column >= first && $0.column <= last }) {
                tableRows.append((first...last).map { column in
                    cellsInRow.first { $0.column == column }?.value ?? DisplayValue(text: "", number: nil)
                })
                cursor += 1
            }
            if tableRows.isEmpty {
                placed.append((row, 0, .text(cells.map(\.value.text).joined(separator: " · "))))
                index += 1
            } else {
                placed.append((row, 0, .table(header: header, rows: tableRows)))
                index = cursor
            }
        }

        // Diagramme an ihrer Position auf dem Blatt
        for (order, spec) in workbook.charts.enumerated() where spec.sheet == sheet.name {
            placed.append((spec.anchorRow == Int.max ? Int.max - 1 : spec.anchorRow, order + 1,
                           .chart(spec.chart(using: calculation))))
        }
        return placed.sorted { ($0.row, $0.order) < ($1.row, $1.order) }.map(\.block)
    }

    /// Abschnittsüberschrift: „1 · AUF EINEN BLICK“, „HINWEISE“ o. ä.
    static func isSectionHeader(_ text: String, style: CellStyle) -> Bool {
        guard text.count <= 120 else { return false }
        let letters = text.filter(\.isLetter)
        guard !letters.isEmpty else { return false }
        let upper = letters.filter(\.isUppercase).count
        if Double(upper) / Double(letters.count) > 0.7 { return true }
        if let first = text.first, first.isNumber, text.contains("·") { return true }
        return style.bold && text.count < 60 && !text.hasSuffix(".")
    }
}
