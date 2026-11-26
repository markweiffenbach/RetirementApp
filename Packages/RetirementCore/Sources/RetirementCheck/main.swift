import Foundation
import RetirementCore

// Entwickler-Werkzeug: liest eine .xlsx-Datei, rechnet alle Formeln neu und vergleicht mit den
// in der Datei gespeicherten Ergebnissen. Läuft nur lokal; die Ausgabe bleibt auf dem Rechner.
//   swift run -c release RetirementCheck <datei.xlsx> [--details] [--report] [--bench]
let arguments = CommandLine.arguments
guard arguments.count > 1 else {
    print("Aufruf: RetirementCheck <datei.xlsx> [--details]")
    exit(1)
}
let start = Date()
let model = try WorkbookLoader.load(url: URL(fileURLWithPath: arguments[1]))
let loaded = Date()
print("Geladen in \(String(format: "%.2f", loaded.timeIntervalSince(start))) s: \(model.sheets.count) Blätter, \(model.formulas.count) verschiedene Formeln, \(model.formulaCellCount) Formelzellen, \(model.charts.count) Diagramme")
@inline(never) func benchSimulation(_ model: WorkbookModel) {
    for _ in 0..<3 {
        let c = Calculation(workbook: model)
        _ = c.value("Simulation", "BE40")
    }
}
if arguments.contains("--profile") {
    benchSimulation(model)
    exit(0)
}
let calculation = Calculation(workbook: model)
if arguments.contains("--cold") {
    // Tiefste Rekursion: zuerst Ergebnisse ganz am Ende der Rechenkette abfragen
    for (sheet, address) in [("Dashboard", "H12"), ("Monte Carlo", "C14"), ("Dashboard", "F12")] {
        print("\(sheet)!\(address) berechnet: \(calculation.value(sheet, address).isError ? "Fehler" : "ok")")
    }
}
let report = ConsistencyCheck.run(model, calculation: calculation)
print("Berechnet in \(String(format: "%.2f", Date().timeIntervalSince(loaded))) s")
print(report.summary)
if arguments.contains("--details") {
    for mismatch in report.mismatches.prefix(60) {
        print("  \(mismatch.sheetName)!\(mismatch.address): \(mismatch.formula.prefix(160))")
        print("      App: \(mismatch.appText.prefix(80))   Datei: \(mismatch.fileText.prefix(80))")
    }
}

if arguments.contains("--report") {
    let document = PlanDocument(workbook: model)
    let snapshot = document.snapshot()
    print(String(format: "Snapshot in %.2f s", snapshot.duration))
    func show(_ blocks: [ReportBlock]) {
        for block in blocks {
            switch block {
            case .title(let text): print("TITEL  \(text.prefix(90))")
            case .section(let text): print("ABSCHN \(text.prefix(90))")
            case .tiles(let tiles): print("KACHELN " + tiles.map { "[\($0.label.prefix(30)) = \($0.value.text) | \($0.detail.prefix(25))]" }.joined(separator: " "))
            case .bullet(let text): print("  ▸ \(text.prefix(100))")
            case .text(let text): print("TEXT   \(text.prefix(100))")
            case .table(let header, let rows): print("TABELLE \(header.map { String($0.prefix(14)) }) × \(rows.count) Zeilen; 1. Zeile: \(rows.first?.map { String($0.text.prefix(20)) } ?? [])")
            case .chart(let chart): print("DIAGRAMM \(chart.title) – \(chart.series.count) Reihen, \(chart.categories.count) Kategorien, Reihen: \(chart.series.map(\.name))")
            }
        }
    }
    print("=== Dashboard"); show(snapshot.dashboard)
    print("=== Monte Carlo"); show(snapshot.monteCarlo)
    print("=== Kennzahlen: \(snapshot.metrics.workStopYear ?? 0) Ziel \(snapshot.metrics.targetYear ?? 0) Depot Ziel \(snapshot.metrics.depotAtTarget ?? -1) min \(snapshot.metrics.minimumAfterWorkStop ?? -1) leer \(snapshot.metrics.depletionYear ?? 0)")
    print("=== Zeitstrahl"); for event in snapshot.timeline { print("  \(event.year) [\(event.kind)] \(event.title)") }
    let cd = snapshot.charts
    print("=== Grafikdaten: Fächer \(cd.fan.count) Jahre (erstes: \(cd.fan.first.map { "\($0.year) p10 \(Int($0.p10)) med \(Int($0.median)) p90 \(Int($0.p90)) fest \(Int($0.fixed ?? -1))" } ?? "-")), Quellen \(cd.incomeSources), Einkommen \(cd.income.count) Jahre, Brücke \(cd.workStopYear ?? 0)–\(cd.pensionStartYear ?? 0)")
    for point in cd.income where [2027, 2035, 2041, 2050, 2070].contains(point.year) {
        print("  \(point.year): Bedarf \(Int(point.need)) Einnahmen \(point.incomes.map { Int($0) }) Einmal \(Int(point.fromLumpSums)) Depot \(Int(point.fromDepot)) offen \(Int(point.uncovered))")
    }
    print("  Entnahmequote: " + cd.withdrawalRate.prefix(8).map { "\($0.year): \(String(format: "%.1f", $0.rate * 100)) %" }.joined(separator: ", "))
    print("  Alter 2034: \(cd.ages[2034] ?? [])")
    print("=== Jahre: \(snapshot.years?.rows.count ?? 0) Zeilen, Personen \(snapshot.years?.persons ?? []), Depotspalte \(snapshot.years?.realDepotColumn ?? -1)")
    print("=== Eingaben: \(document.inputs.count)")
    for item in document.inputs.prefix(400) {
        var control = ""
        switch item.control {
        case .choice(let options): control = "Auswahl \(options)"
        case .percent: control = "%"
        case .year: control = "Jahr"
        case .date: control = "Datum"
        case .amount(let unit, _, _): control = "Betrag \(unit)"
        case .number(let unit, _, _): control = "Zahl \(unit)"
        case .text: control = "Text"
        case .computed: control = "berechnet"
        case .fixed: control = "FEST"
        }
        print("  \(item.address) [\(item.section.prefix(20))] \(item.label.prefix(50)) → \(control)")
    }
    let calc = Calculation(workbook: model)
    let log = PlanTables.updatesLog(calculation: calc)
    print("=== Updates-Log: \(log.count) Einträge, aktiv \(log.filter(\.isActive).count); erster: \(log.first.map { "\($0.date) \($0.parameter) \($0.value)" } ?? "")")
    print("=== Anleitung: \(PlanTables.paragraphs(sheet: "Anleitung", calculation: calc).count) Absätze; Change-Log: \(PlanTables.paragraphs(sheet: "Change-Log", calculation: calc).count)")
    let t0 = Date()
    let candidates = PlanAnalyses.workStopCandidates(model, overrides: [:])
    print(String(format: "=== Arbeitsende-Kandidaten (%.2f s): ", Date().timeIntervalSince(t0)) + candidates.map { "\($0.year):\($0.metrics.reachesTarget ? "ok" : "–")" }.joined(separator: " "))
    let t1 = Date()
    let combos = PlanAnalyses.pensionCombinations(model, items: document.inputs, overrides: [:])
    print(String(format: "=== Rentenkombinationen (%.2f s): ", Date().timeIntervalSince(t1)) + combos.map { "\($0.choices.map { $0.1.prefix(2) }) → \(Int($0.metrics.depotAtTarget ?? -1))" }.joined(separator: "; "))
    if let stress = PlanAnalyses.stressTest(model, overrides: [:], startYear: snapshot.metrics.workStopYear ?? 2034, years: 3, crashReturn: -0.15) {
        print("=== Stresstest: Basis \(Int(stress.base.depotAtTarget ?? -1)) → Crash \(Int(stress.stressed.depotAtTarget ?? -1)), leer \(stress.stressed.depletionYear ?? 0)")
    }
}

if arguments.contains("--bench") {
    var t = Date()
    for _ in 0..<5 { _ = Calculation(workbook: model) }
    print(String(format: "5× leere Berechnung: %.3f s", Date().timeIntervalSince(t)))
    t = Date()
    for _ in 0..<5 {
        let c = Calculation(workbook: model)
        _ = c.value("Simulation", "BE40")
    }
    print(String(format: "5× Simulation BE40: %.3f s", Date().timeIntervalSince(t)))
    t = Date()
    for _ in 0..<5 {
        let c = Calculation(workbook: model)
        _ = PlanMetrics.compute(c)
    }
    print(String(format: "5× PlanMetrics: %.3f s", Date().timeIntervalSince(t)))
}

if arguments.contains("--probability") {
    let document = PlanDocument(workbook: model)
    let snapshot = document.snapshot()
    let cell = PlanAnalyses.successProbabilityCell(in: snapshot.dashboard)
    print("Wahrscheinlichkeits-Zelle: \(cell.map { "\(model.sheets[$0.sheet].name)!\($0.a1)" } ?? "–"), fehlende Namen: \(PlanAnalyses.missingNames(in: model))")
    if let plan = PlanAnalyses.workStopYears(model, overrides: [:]) {
        let t = Date()
        for year in plan.years.prefix(12) {
            let c = PlanAnalyses.workStopCandidate(model, overrides: [:], input: plan.input, year: year, probabilityCell: cell)
            print("  \(year): \(c.probability.map { String(format: "%.0f %%", $0 * 100) } ?? "–")")
        }
        print(String(format: "12 Jahre in %.1f s", Date().timeIntervalSince(t)))
    }
}
