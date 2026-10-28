import Charts
import RetirementCore
import SwiftUI

/// Kapitalverlauf des Depots, optional mit Vergleichslinie (z. B. Excel-Basis).
struct CapitalChart: View {
    @Environment(PlanStore.self) private var store
    let result: SimulationResult
    var comparison: SimulationResult?
    var comparisonLabel = "Excel-Basis"
    var mainLabel = "Szenario"

    var body: some View {
        Chart {
            if let comparison {
                ForEach(comparison.rows) { row in
                    LineMark(x: .value("Jahr", row.year), y: .value("Kapital", store.capital(row)),
                             series: .value("Reihe", comparisonLabel))
                        .foregroundStyle(by: .value("Reihe", comparisonLabel))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                }
            }
            ForEach(result.rows) { row in
                AreaMark(x: .value("Jahr", row.year), y: .value("Kapital", store.capital(row)))
                    .foregroundStyle(Color.accentColor.opacity(0.15))
                LineMark(x: .value("Jahr", row.year), y: .value("Kapital", store.capital(row)),
                         series: .value("Reihe", mainLabel))
                    .foregroundStyle(by: .value("Reihe", mainLabel))
                    .lineStyle(StrokeStyle(lineWidth: 3))
            }
            RuleMark(x: .value("Arbeitsende", result.scenario.workStopYear))
                .foregroundStyle(.orange)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .annotation(position: .top, alignment: .leading) {
                    Text("Arbeitsende").font(.caption2).foregroundStyle(.orange)
                }
            if let depletion = result.depletionYear {
                RuleMark(x: .value("Kapital aufgebraucht", depletion))
                    .foregroundStyle(.red)
                    .annotation(position: .top, alignment: .trailing) {
                        Text("Kapital aufgebraucht").font(.caption2).foregroundStyle(.red)
                    }
            }
        }
        .chartForegroundStyleScale([mainLabel: Color.accentColor, comparisonLabel: Color.gray])
        .chartLegend(comparison == nil ? .hidden : .visible)
        .yearAxis()
        .euroAxis()
        .frame(height: 240)
    }
}

/// Einkommensquellen (gestapelt) gegenüber dem Bedarf je Jahr.
struct IncomeChart: View {
    @Environment(PlanStore.self) private var store
    let result: SimulationResult

    private struct Slice: Identifiable {
        let id = UUID()
        let year: Int
        let source: String
        let amount: Double
    }

    private var slices: [Slice] {
        result.rows.flatMap { row -> [Slice] in
            let sources: [(String, Double)] = [
                ("Gehälter", row.salary),
                ("Zeitwertkonto", row.azk),
                ("Renten \(store.personA)", row.pensionsA),
                ("Renten \(store.personB)", row.pensionsB),
                ("Einmalzahlungen", row.lumpSums),
                ("Aus dem Depot", row.withdrawal)
            ]
            return sources.map { Slice(year: row.year, source: $0.0, amount: store.flow($0.1, in: row)) }
        }
    }

    var body: some View {
        Chart {
            ForEach(slices) { slice in
                BarMark(x: .value("Jahr", slice.year), y: .value("Betrag", slice.amount))
                    .foregroundStyle(by: .value("Quelle", slice.source))
            }
            ForEach(result.rows) { row in
                LineMark(x: .value("Jahr", row.year), y: .value("Bedarf", store.flow(row.need + row.etfContribution, in: row)),
                         series: .value("Reihe", "Bedarf"))
                    .foregroundStyle(.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
        }
        .chartForegroundStyleScale([
            "Gehälter": Color.blue,
            "Zeitwertkonto": Color.teal,
            "Renten \(store.personA)": Color.indigo,
            "Renten \(store.personB)": Color.purple,
            "Einmalzahlungen": Color.yellow,
            "Aus dem Depot": Color.orange
        ])
        .chartLegend(position: .bottom, alignment: .leading)
        .yearAxis()
        .euroAxis()
        .frame(height: 280)
    }
}
