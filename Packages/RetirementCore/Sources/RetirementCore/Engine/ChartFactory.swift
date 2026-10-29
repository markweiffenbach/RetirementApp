import Foundation

/// Baut Diagramme aus einer App-Simulation – im selben Aufbau und mit denselben Farben wie das Excel-Dashboard.
public enum ChartFactory {
    /// „Wie wird der Bedarf gedeckt?“: gestapelte Einnahmequellen, Jahresbedarf als Linie und
    /// der Depotstand als gestrichelte Linie auf der rechten Achse.
    public static func coverage(_ result: SimulationResult, personA: String, personB: String,
                                title: String = "Wie wird der Bedarf gedeckt? (real, € pro Jahr) – mit Depotstand") -> ChartModel {
        let rows = result.rows
        func bar(_ id: String, _ name: String, _ color: String, _ value: (YearRow) -> Double) -> ChartSeries {
            ChartSeries(id: id, name: name, kind: .bar, colorHex: color, values: rows.map { value($0) })
        }
        var series = [
            bar("salary", "Gehalt netto", "7F8EA5") { $0.salary },
            bar("azk", "Zeitwertkonto (netto)", "2D75B5") { $0.azk },
            bar("pensionA", "Rente \(personA) (netto)", "70AD47") { $0.pensionsA },
            bar("pensionB", "Rente \(personB) (netto)", "A8D18E") { $0.pensionsB },
            bar("lump", "Einmalzahlungen (netto)", "FFBF00") { $0.lumpSums },
            bar("withdrawal", "Entnahme aus Depot", "C63333") { $0.withdrawal - $0.shortfall },
            ChartSeries(id: "need", name: "Jahresbedarf inkl. PKV", kind: .line, colorHex: "191919", lineWidth: 1.5,
                        values: rows.map(\.need)),
            ChartSeries(id: "capital", name: "Depot real (heutige €)", kind: .line, colorHex: "7C44AA", lineWidth: 2.25,
                        dash: .dashed, secondaryAxis: true, values: rows.map(\.endCapital))
        ]
        if result.totalShortfall > 0 {
            series.insert(bar("shortfall", "Deckungslücke (Depot leer)", "BFBFBF") { $0.shortfall }, at: 6)
        }
        return ChartModel(id: "app-coverage-\(result.scenario.hashValue)", title: title, xAxisTitle: "Jahr",
                          yAxisTitle: "€ pro Jahr", secondaryAxisTitle: "Depot (€)", stackedBars: true,
                          categories: rows.map { String($0.year) }, series: series)
    }

    /// Depotverlauf real (heutige €) vs. nominal.
    public static func capital(_ result: SimulationResult,
                               title: String = "Depotverlauf: real (heutige €) vs. nominal") -> ChartModel {
        let rows = result.rows
        return ChartModel(id: "app-capital-\(result.scenario.hashValue)", title: title, xAxisTitle: "Jahr",
                          yAxisTitle: "Depot (€)", categories: rows.map { String($0.year) }, series: [
                            ChartSeries(id: "real", name: "Depot real (heutige €)", colorHex: "2F5597", lineWidth: 2.25,
                                        values: rows.map(\.endCapital)),
                            ChartSeries(id: "nominal", name: "Depot nominal (Geldwert des Jahres)", colorHex: "C55A11",
                                        lineWidth: 2.25, values: rows.map { $0.endCapital * $0.nominalCapitalFactor })
                          ])
    }

    /// Vergleich mehrerer Depotverläufe (real), z. B. Szenario gegen Excel-Basis oder Crash gegen kein Crash.
    public static func comparison(title: String, _ entries: [(name: String, color: String, dash: ChartSeries.Dash,
                                                               result: SimulationResult)]) -> ChartModel {
        let years = entries.first?.result.rows.map(\.year) ?? []
        let series = entries.enumerated().map { index, entry in
            ChartSeries(id: "cmp\(index)", name: entry.name, colorHex: entry.color, lineWidth: 2.25, dash: entry.dash,
                        values: years.map { year in entry.result.row(year)?.endCapital })
        }
        return ChartModel(id: "app-cmp-\(title)-\(entries.map { $0.result.scenario.hashValue })", title: title,
                          xAxisTitle: "Jahr", yAxisTitle: "Depot (€, real)", categories: years.map(String.init),
                          series: series)
    }
}
