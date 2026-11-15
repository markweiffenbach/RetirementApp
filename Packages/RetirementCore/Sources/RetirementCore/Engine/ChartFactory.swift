import Foundation

/// Baut die Diagramme der App aus der laufenden Rechnung – im selben Aufbau und mit denselben Farben wie das Dashboard der Tabelle.
public enum ChartFactory {
    /// Farben der Diagramme (helle Variante; die App wählt im Dunkelmodus die passende dunkle Stufe).
    /// Die Reihenfolge im Stapel ist so gewählt, dass benachbarte Farben auch bei Farbsehschwäche
    /// unterscheidbar bleiben.
    public enum Palette {
        public static let salary = "008300"
        public static let timeAccount = "E87BA4"
        public static let pensionA = "EDA100"
        public static let pensionB = "1BAF7A"
        public static let oneOff = "EB6834"
        public static let depot = "2A78D6"
        public static let uncovered = "D03B3B"
        public static let ink = "0B0B0B"
        public static let comparison = "EB6834"
    }

    /// „Womit werden die Jahresausgaben bezahlt?“: Jede Säule steht für die Ausgaben eines Jahres
    /// (Bedarf inkl. Miete und PKV plus Versicherungs-Mehrbeiträge). Die Farben zeigen, woraus sie bezahlt
    /// werden; jede Quelle zählt nur so weit, wie sie für die Ausgaben gebraucht wird. Was darüber hinaus
    /// hereinkommt (Sparrate, Rest von Einmalzahlungen und Erbe), fließt ins Depot.
    public static func coverage(_ result: SimulationResult, personA: String, personB: String,
                                title: String = "Womit werden die Jahresausgaben bezahlt? (€ pro Jahr)") -> ChartModel {
        let rows = result.rows
        // Je Jahr: Anteil jeder Quelle an den Ausgaben, in fester Reihenfolge aufgefüllt
        var parts = Array(repeating: [Double](), count: 7)
        for row in rows {
            var open = row.spending
            func take(_ amount: Double) -> Double {
                let used = max(0, min(amount, open))
                open -= used
                return used
            }
            parts[0].append(take(row.salary))
            parts[1].append(take(row.azk))
            parts[2].append(take(row.pensionsA))
            parts[3].append(take(row.pensionsB))
            parts[4].append(take(row.oneOffPayments))
            // Den Rest trägt das Depot – außer es ist leer: Dann bleibt die Lücke (aufs ganze Jahr gerechnet) offen
            let uncovered = row.shortfall > 0 ? min(open, row.shortfall / max(row.yearFraction, 0.01)) : 0
            parts[5].append(max(0, open - uncovered))
            parts[6].append(uncovered)
        }
        func bar(_ id: String, _ name: String, _ color: String, _ index: Int) -> ChartSeries {
            ChartSeries(id: id, name: name, kind: .bar, colorHex: color, values: parts[index])
        }
        var series = [
            bar("salary", "Gehalt", Palette.salary, 0),
            bar("azk", "Zeitwertkonto", Palette.timeAccount, 1),
            bar("pensionA", "Renten \(personA)", Palette.pensionA, 2),
            bar("pensionB", "Renten \(personB)", Palette.pensionB, 3),
            bar("lump", "Einmalzahlungen", Palette.oneOff, 4),
            bar("withdrawal", "Depot-Entnahme", Palette.depot, 5)
        ]
        if parts[6].contains(where: { $0 > 0.5 }) {
            series.append(bar("shortfall", "Nicht gedeckt (Depot leer)", Palette.uncovered, 6))
        }
        series.append(ChartSeries(id: "need", name: "Jahresausgaben", kind: .line, colorHex: Palette.ink, lineWidth: 1.5,
                                  values: rows.map(\.spending)))
        let hasPremiums = rows.contains { $0.extraPremiums > 0 }
        let note = "Jede Säule = Ausgaben eines Jahres (Bedarf, Miete, PKV"
            + (hasPremiums ? ", Versicherungs-Mehrbeiträge" : "")
            + "). Die Farben zeigen, woraus sie nach Steuern bezahlt werden. Was darüber hinaus hereinkommt, fließt ins Depot."
        return ChartModel(id: "app-coverage-\(result.scenario.hashValue)", title: title, xAxisTitle: "",
                          yAxisTitle: "", stackedBars: true, categories: rows.map { String($0.year) },
                          series: series, note: note)
    }

    /// Depotverlauf in heutiger Kaufkraft mit Meilensteinen (Arbeitsende, Erbe, Zieljahr).
    public static func capital(_ result: SimulationResult,
                               title: String = "Wie entwickelt sich das Depot? (heutige Kaufkraft)") -> ChartModel {
        let rows = result.rows
        return ChartModel(id: "app-capital-\(result.scenario.hashValue)", title: title, xAxisTitle: "",
                          yAxisTitle: "", categories: rows.map { String($0.year) }, series: [
                            ChartSeries(id: "real", name: "Depot (heutige Kaufkraft)", colorHex: Palette.depot,
                                        lineWidth: 2.5, values: rows.map(\.endCapital))
                          ], markers: milestones(result),
                          note: "Punkte = Meilensteine. Einmalzahlungen, Erbe und Immobilienverkauf lassen das Depot sprunghaft steigen.")
    }

    /// Meilensteine des Plans: Arbeitsende, Immobilienverkauf, Erbe und das Jahr, bis zu dem das Geld reichen soll.
    public static func milestones(_ result: SimulationResult) -> [ChartMarker] {
        let scenario = result.scenario
        var entries: [(year: Int, label: String)] = [(scenario.workStopYear, "Arbeitsende")]
        if scenario.sellProperty { entries.append((scenario.propertySaleYear, "Immobilienverkauf")) }
        if scenario.inheritanceAmount > 0 { entries.append((scenario.inheritanceYear, "Erbe")) }
        if let age = result.row(result.horizonYear)?.ageA {
            entries.append((result.horizonYear, "Ziel: Alter \(age)"))
        }
        var seen: Set<Int> = []
        return entries.sorted { $0.year < $1.year }.compactMap { entry in
            guard let row = result.row(entry.year), seen.insert(entry.year).inserted else { return nil }
            return ChartMarker(category: String(entry.year), label: entry.label, value: row.endCapital)
        }
    }

    /// Vergleich mehrerer Depotverläufe (real), z. B. mit und ohne Crash.
    public static func comparison(title: String, _ entries: [(name: String, color: String, dash: ChartSeries.Dash,
                                                               result: SimulationResult)],
                                  markers: [ChartMarker] = []) -> ChartModel {
        let years = entries.first?.result.rows.map(\.year) ?? []
        let series = entries.enumerated().map { index, entry in
            ChartSeries(id: "cmp\(index)", name: entry.name, colorHex: entry.color, lineWidth: 2.25, dash: entry.dash,
                        values: years.map { year in entry.result.row(year)?.endCapital })
        }
        return ChartModel(id: "app-cmp-\(title)-\(entries.map { $0.result.scenario.hashValue })", title: title,
                          xAxisTitle: "", yAxisTitle: "", categories: years.map(String.init),
                          series: series, markers: markers)
    }
}
