import Foundation

/// Kennzahlen eines Durchlaufs, aus dem Blatt „Simulation“ und benannten Zellen.
public struct PlanMetrics: Hashable, Sendable {
    public let workStopYear: Int?
    public let targetYear: Int?
    public let endYear: Int?
    /// Depot (heutige €) am Ende des Zieljahres bzw. des letzten Jahres.
    public let depotAtTarget: Double?
    public let depotAtEnd: Double?
    /// Niedrigster Depotstand ab Arbeitsende bis zum Zieljahr.
    public let minimumAfterWorkStop: Double?
    /// Erstes Jahr ab Arbeitsende, in dem das Depot leer ist.
    public let depletionYear: Int?
    /// Depot (heutige €) je Jahr.
    public let depotByYear: [Int: Double]

    /// Reicht das Depot bis zum Zieljahr (ohne leer zu werden)?
    public var reachesTarget: Bool { (minimumAfterWorkStop ?? 0) > 0 }

    public static func compute(_ calculation: Calculation, table: YearTable? = nil) -> PlanMetrics {
        func year(_ name: String) -> Int? { calculation.value(named: name)?.number.map { Int($0) } }
        var depot: [Int: Double] = [:]
        if let table {
            if let column = table.realDepotColumn {
                for row in table.rows {
                    if let value = row.cells[column].number { depot[row.year] = value }
                }
            }
        } else {
            depot = YearTable.depotSeries(calculation: calculation)
        }
        let workStop = year("WorkStopYear")
        let end = year("EndYear") ?? depot.keys.max()
        let target = year("ZielJahr") ?? end
        let from = workStop ?? (depot.keys.min() ?? 0)
        let to = target ?? (depot.keys.max() ?? 0)
        let window = depot.filter { $0.key >= from && $0.key <= to }
        let minimum = window.values.min()
        let depletion = depot.filter { $0.key >= from && $0.value <= 0 }.keys.min()
        return PlanMetrics(workStopYear: workStop, targetYear: target, endYear: end,
                           depotAtTarget: target.flatMap { depot[$0] }, depotAtEnd: end.flatMap { depot[$0] },
                           minimumAfterWorkStop: minimum, depletionYear: depletion, depotByYear: depot)
    }
}

/// Analysen, die das Modell mit geänderten Eingaben mehrfach durchrechnen.
public enum PlanAnalyses {
    public struct WorkStopCandidate: Hashable, Sendable, Identifiable {
        public var id: Int { year }
        public let year: Int
        public let metrics: PlanMetrics
        /// Erfolgswahrscheinlichkeit laut Monte Carlo (0…1), falls berechnet.
        public let probability: Double?
    }

    /// Benannte Zellen, die die Analysen brauchen.
    public static let requiredNames = ["StartYear", "WorkStopYear", "ZielJahr", "EndYear", "RealReturn"]

    /// Fehlende benannte Zellen (z. B. nach einer Umbenennung im Sheet).
    public static func missingNames(in workbook: WorkbookModel) -> [String] {
        var missing = requiredNames.filter { workbook.definedName($0) == nil }
        if workbook.definedName("WorkStopYear") != nil, PlanInputs.inputCell(forName: "WorkStopYear", in: workbook) == nil {
            missing.append("WorkStopYear (führt zu keiner Eingabezelle)")
        }
        return missing
    }

    /// Mögliche Arbeitsende-Jahre (ab Startjahr + 1, höchstens 25 Jahre, nicht nach dem Zieljahr)
    /// und die Eingabezelle, die dafür verändert wird.
    public static func workStopYears(_ workbook: WorkbookModel, overrides: [CellKey: Value]) -> WorkStopPlan? {
        guard let input = PlanInputs.inputCell(forName: "WorkStopYear", in: workbook) else { return nil }
        let base = Calculation(workbook: workbook, overrides: overrides)
        let start = base.value(named: "StartYear")?.number.map { Int($0) } ?? Calendar.current.component(.year, from: Date())
        let target = base.value(named: "ZielJahr")?.number.map { Int($0) } ?? start + 30
        guard target > start else { return nil }
        return WorkStopPlan(input: input, years: Array((start + 1)...min(start + 25, target)))
    }

    public struct WorkStopPlan: Hashable, Sendable {
        public let input: CellKey
        public let years: [Int]
    }

    /// Rechnet ein Arbeitsende-Jahr durch; mit `probabilityCell` zusätzlich die Monte-Carlo-Wahrscheinlichkeit.
    public static func workStopCandidate(_ workbook: WorkbookModel, overrides: [CellKey: Value], input: CellKey,
                                         year: Int, probabilityCell: CellKey? = nil) -> WorkStopCandidate {
        var changed = overrides
        changed[input] = .number(Double(year))
        let calculation = Calculation(workbook: workbook, overrides: changed)
        let metrics = PlanMetrics.compute(calculation)
        let probability = probabilityCell.flatMap { probabilityValue(calculation.value($0)) }
        return WorkStopCandidate(year: year, metrics: metrics, probability: probability)
    }

    /// Rechnet jedes mögliche Arbeitsende-Jahr durch (feste Rendite).
    public static func workStopCandidates(_ workbook: WorkbookModel, overrides: [CellKey: Value]) -> [WorkStopCandidate] {
        guard let plan = workStopYears(workbook, overrides: overrides) else { return [] }
        return plan.years.map { workStopCandidate(workbook, overrides: overrides, input: plan.input, year: $0) }
    }

    /// Zelle mit der Erfolgswahrscheinlichkeit: die Kachel „Erfolgswahrscheinlichkeit …“ im Dashboard.
    public static func successProbabilityCell(in blocks: [ReportBlock]) -> CellKey? {
        for block in blocks {
            guard case .tiles(let tiles) = block else { continue }
            if let tile = tiles.first(where: { $0.label.lowercased().contains("erfolgswahrscheinlichkeit") }) {
                return tile.value.key
            }
        }
        return nil
    }

    /// „39%“, „39 %“ oder 0,39 → 0,39.
    public static func probabilityValue(_ value: Value) -> Double? {
        switch value {
        case .number(let number): return number > 1 ? number / 100 : number
        case .string(let text): return Value.parseNumber(text.replacingOccurrences(of: " ", with: ""))
        default: return nil
        }
    }

    public struct ChoiceOutcome: Hashable, Sendable, Identifiable {
        public var id: String { choices.map(\.1).joined(separator: "|") }
        /// (Beschriftung der Eingabe, gewählte Option)
        public let choices: [(String, String)]
        public let metrics: PlanMetrics

        public static func == (lhs: ChoiceOutcome, rhs: ChoiceOutcome) -> Bool { lhs.id == rhs.id }
        public func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// Eingaben mit genau zwei Optionen zum Rentenbeginn (z. B. „63 (mit Abschlag)“ / „67 (ohne Abschlag)“).
    public static func pensionStartInputs(_ items: [InputItem]) -> [InputItem] {
        items.filter { item in
            guard case .choice(let options) = item.control, options.count == 2 else { return false }
            let label = item.label.lowercased()
            return label.contains("rente") && (label.contains("beginn") || label.contains("start"))
                && options.allSatisfy { $0.contains("6") }
        }
        .prefix(3)
        .map { $0 }
    }

    /// Alle Kombinationen der Rentenbeginn-Optionen.
    public static func pensionCombinations(_ workbook: WorkbookModel, items: [InputItem],
                                           overrides: [CellKey: Value]) -> [ChoiceOutcome] {
        let inputs = pensionStartInputs(items)
        guard !inputs.isEmpty else { return [] }
        var combinations: [[(InputItem, String)]] = [[]]
        for input in inputs {
            guard case .choice(let options) = input.control else { continue }
            combinations = combinations.flatMap { partial in options.map { partial + [(input, $0)] } }
        }
        return combinations.map { combination in
            var changed = overrides
            for (input, option) in combination { changed[input.key] = .string(option) }
            let calculation = Calculation(workbook: workbook, overrides: changed)
            return ChoiceOutcome(choices: combination.map { ($0.0.label, $0.1) }, metrics: PlanMetrics.compute(calculation))
        }
    }

    public struct StressResult: Sendable {
        public let base: PlanMetrics
        public let stressed: PlanMetrics
    }

    /// Börsencrash: In den Crash-Jahren gilt im Blatt „Simulation“ statt der realen Rendite `crashReturn`.
    public static func stressTest(_ workbook: WorkbookModel, overrides: [CellKey: Value], startYear: Int, years: Int,
                                  crashReturn: Double) -> StressResult? {
        guard let realReturn = workbook.definedName("RealReturn")?.area,
              let simulation = workbook.sheetIndex("Simulation") else { return nil }
        let base = Calculation(workbook: workbook, overrides: overrides)
        guard let table = YearTable.build(calculation: base) else { return nil }
        let rows = Set(table.rows.filter { $0.year >= startYear && $0.year < startYear + years }.map(\.sheetRow))
        let rule = ContextualOverride(target: CellKey(sheet: realReturn.sheet, row: realReturn.top, column: realReturn.left),
                                      contextSheet: simulation, contextRows: rows, value: .number(crashReturn))
        let stressed = Calculation(workbook: workbook, overrides: overrides, contextualOverrides: [rule])
        return StressResult(base: PlanMetrics.compute(base, table: table), stressed: PlanMetrics.compute(stressed))
    }
}
