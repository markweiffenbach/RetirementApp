import Foundation

/// Aufbereitete Zahlen für die Grafiken der Übersicht (alle Beträge in heutigen €).
public struct PlanChartData: Hashable, Sendable {
    /// Monte-Carlo-Bandbreite je Jahr.
    public struct FanPoint: Hashable, Sendable, Identifiable {
        public var id: Int { year }
        public let year: Int
        public let p10: Double
        public let p25: Double
        public let median: Double
        public let p75: Double
        public let p90: Double
        public let fixed: Double?
    }

    /// Monatliche Einnahmen nach Quelle und Bedarf.
    public struct IncomePoint: Hashable, Sendable, Identifiable {
        public var id: Int { year }
        public let year: Int
        /// Bedarf inkl. Krankenversicherung, € pro Monat.
        public let need: Double
        /// Laufende Einnahmen (Gehalt, Zeitwertkonto, Renten je Person) – Reihenfolge wie `incomeSources`.
        public let incomes: [Double]
        /// Lücke gedeckt durch Einmalzahlungen, Depot und – falls leer – gar nicht.
        public let fromLumpSums: Double
        public let fromDepot: Double
        public let uncovered: Double
    }

    public struct RatePoint: Hashable, Sendable, Identifiable {
        public var id: Int { year }
        public let year: Int
        /// Entnahme (brutto) in Prozent des Depots zu Jahresbeginn, 0…1.
        public let rate: Double
    }

    public let fan: [FanPoint]
    public let incomeSources: [String]
    public let income: [IncomePoint]
    public let withdrawalRate: [RatePoint]
    /// Alter je Person und Jahr (Reihenfolge wie `persons`).
    public let persons: [String]
    public let ages: [Int: [Int]]
    public let workStopYear: Int?
    /// Beginn der ersten gesetzlichen Rente (Ende der „Brücke“).
    public let pensionStartYear: Int?
    public let targetYear: Int?
    public let depotByYear: [Int: Double]

    public static let empty = PlanChartData(fan: [], incomeSources: [], income: [], withdrawalRate: [], persons: [],
                                            ages: [:], workStopYear: nil, pensionStartYear: nil, targetYear: nil,
                                            depotByYear: [:])

    public static func build(table: YearTable?, monteCarlo: [ReportBlock], metrics: PlanMetrics,
                             timeline: [TimelineEvent]) -> PlanChartData {
        let fan = fanPoints(monteCarlo)
        guard let table else {
            return PlanChartData(fan: fan, incomeSources: [], income: [], withdrawalRate: [], persons: [], ages: [:],
                                 workStopYear: metrics.workStopYear, pensionStartYear: nil,
                                 targetYear: metrics.targetYear, depotByYear: metrics.depotByYear)
        }
        let headers = table.headers.map { $0.lowercased() }
        func column(_ keywords: String...) -> Int? {
            headers.firstIndex { header in keywords.allSatisfy { header.contains($0) } }
        }
        func exact(_ name: String) -> Int? { headers.firstIndex { $0.trimmingCharacters(in: .whitespaces) == name } }
        func number(_ row: YearTable.Row, _ index: Int?) -> Double {
            guard let index, row.cells.indices.contains(index) else { return 0 }
            return row.cells[index].number ?? 0
        }

        let persons = table.persons
        var ages: [Int: [Int]] = [:]
        let ageColumns = persons.compactMap { person in headers.firstIndex(of: "alter \(person.lowercased())") }
        for row in table.rows {
            ages[row.year] = ageColumns.map { Int(number(row, $0)) }
        }

        // Einnahmen je Monat
        var sources: [(String, Int)] = []
        if let index = column("gehalt", "netto") { sources.append(("Gehalt", index)) }
        if let index = column("zeitwertkonto", "netto") { sources.append(("Zeitwertkonto", index)) }
        for person in persons {
            if let index = column("renten", person.lowercased(), "netto") { sources.append(("Renten \(person)", index)) }
        }
        let needColumn = exact("ausgaben") ?? column("ausgaben")
        let lumpColumn = column("einmalzahlungen", "netto")
        let withdrawalColumn = column("entnahme", "netto")
        let grossWithdrawalColumn = column("entnahme", "brutto")
        let depotStartColumn = column("depot", "jahresanfang")
        let shareColumn = column("anteil des jahres")

        let target = metrics.targetYear ?? table.rows.last?.year ?? 0
        var income: [IncomePoint] = []
        var rates: [RatePoint] = []
        for row in table.rows where row.year <= target {
            // Das erste Jahr zählt oft nur anteilig (ab dem Datum des Depotstands) – nicht vergleichbar
            if let shareColumn, number(row, shareColumn) < 0.999, number(row, shareColumn) > 0 { continue }
            if needColumn != nil {
                let need = number(row, needColumn) / 12
                let values = sources.map { max(0, number(row, $0.1)) / 12 }
                var gap = max(0, need - values.reduce(0, +))
                let lump = min(gap, max(0, number(row, lumpColumn)) / 12)
                gap -= lump
                let depot = min(gap, max(0, number(row, withdrawalColumn)) / 12)
                gap -= depot
                income.append(IncomePoint(year: row.year, need: need, incomes: values, fromLumpSums: lump,
                                          fromDepot: depot, uncovered: gap < 1 ? 0 : gap))
            }
            if let workStop = metrics.workStopYear, row.year >= workStop {
                let start = number(row, depotStartColumn)
                let withdrawal = number(row, grossWithdrawalColumn ?? withdrawalColumn)
                if start > 1, withdrawal > 0 { rates.append(RatePoint(year: row.year, rate: withdrawal / start)) }
            }
        }

        let pensionStart = timeline.filter { $0.kind == .pension && $0.title.lowercased().contains("gesetzlich") }
            .map(\.year).min() ?? timeline.filter { $0.kind == .pension }.map(\.year).min()
        return PlanChartData(fan: fan, incomeSources: sources.map(\.0), income: income, withdrawalRate: rates,
                             persons: persons, ages: ages, workStopYear: metrics.workStopYear,
                             pensionStartYear: pensionStart, targetYear: metrics.targetYear,
                             depotByYear: metrics.depotByYear)
    }

    /// Liest die Bandbreiten-Tabelle des Monte-Carlo-Blatts (Kopf mit „Jahr“, „Median“, Perzentilen).
    static func fanPoints(_ blocks: [ReportBlock]) -> [FanPoint] {
        for block in blocks {
            guard case .table(let header, let rows) = block else { continue }
            let lower = header.map { $0.lowercased() }
            guard let median = lower.firstIndex(where: { $0.contains("median") }),
                  let year = lower.firstIndex(where: { $0 == "jahr" }) else { continue }
            func find(_ test: (String) -> Bool) -> Int? { lower.firstIndex(where: test) }
            guard let p10 = find({ $0.contains("schlecht") || $0.contains("10 %") || $0.contains("10%") }),
                  let p25 = find({ $0.hasPrefix("25") }), let p75 = find({ $0.hasPrefix("75") }),
                  let p90 = find({ $0.contains("beste") || $0.contains("90") }) else { continue }
            let fixed = find { $0.contains("feste") }
            return rows.compactMap { row in
                guard let yearValue = row[year].number, let m = row[median].number,
                      let a = row[p10].number, let b = row[p25].number, let c = row[p75].number,
                      let d = row[p90].number else { return nil }
                return FanPoint(year: Int(yearValue), p10: a, p25: b, median: m, p75: c, p90: d,
                                fixed: fixed.flatMap { row[$0].number })
            }
        }
        return []
    }
}
