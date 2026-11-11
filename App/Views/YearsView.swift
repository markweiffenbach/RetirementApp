import RetirementCore
import SwiftUI

struct YearsView: View {
    @Environment(PlanStore.self) private var store
    @State private var useScenario = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Grundlage", selection: $useScenario) {
                        Text("Excel-Basis").tag(false)
                        Text("Was-wäre-wenn").tag(true)
                    }
                    .pickerStyle(.segmented)
                    ValueModePicker()
                }
                if let result = useScenario ? store.result : store.baseResult {
                    ForEach(result.rows) { row in
                        NavigationLink {
                            YearDetailView(row: row)
                        } label: {
                            YearRowView(row: row, workStop: result.scenario.workStopYear)
                        }
                    }
                }
            }
            .navigationTitle("Jahr für Jahr")
        }
    }
}

private struct YearRowView: View {
    @Environment(PlanStore.self) private var store
    let row: YearRow
    let workStop: Int

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: Fmt.year(row.year)).font(.headline.monospacedDigit())
                Text(verbatim: "Alter \(row.ageA) / \(row.ageB)\(row.year == workStop ? " · Arbeitsende" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: Fmt.compact(store.capital(row)))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(row.unclampedEndCapital < 0 ? Color.red : Color.primary)
                if row.withdrawal > 0 {
                    Text(verbatim: "Entnahme \(Fmt.compact(store.flow(row.grossWithdrawal, in: row)))")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text(verbatim: "Sparen \(Fmt.compact(store.flow(row.etfContribution + row.extraContribution, in: row)))")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
    }
}

struct YearDetailView: View {
    @Environment(PlanStore.self) private var store
    let row: YearRow

    var body: some View {
        List {
            Section("Einnahmen (netto)") {
                line("Gehälter", row.salary)
                line("Zeitwertkonto", row.azk)
                line("Renten \(store.personA)", row.pensionsA)
                line("Renten \(store.personB)", row.pensionsB)
                line("Einmalzahlungen", row.oneOffPayments)
                line("Summe", row.grossIncome, bold: true)
            }
            Section {
                line("Bedarf inkl. PKV", row.need)
                if row.extraPremiums > 0 {
                    line("Versicherungs-Mehrbeitrag (SIGNAL-Dynamik)", row.extraPremiums)
                }
                line("Summe", row.spending, bold: true)
                line("ETF-Sparrate", row.etfContribution)
            } header: {
                Text("Ausgaben")
            } footer: {
                if row.extraPremiums > 0 {
                    Text("Der Mehrbeitrag ist eine Ausgabe für die Versicherung und keine Einmalzahlung. In Excel steht er als Abzug in der Spalte der Einmalzahlungen.")
                }
            }
            Section("Depot") {
                line("Kapital Jahresbeginn", row.beginCapital)
                line("Zusätzlich angelegt", row.extraContribution)
                line("Netto-Entnahme", row.withdrawal)
                line("Brutto-Verkauf inkl. Steuer", row.grossWithdrawal)
                line("Abgeltungsteuer + Soli", row.taxPaid)
                if row.shortfall > 0 {
                    line("Deckungslücke (Depot leer)", row.shortfall, bold: true)
                        .foregroundStyle(.red)
                }
                LabeledContent("Gewinnanteil im Depot", value: Fmt.percent(row.gainRatio))
                LabeledContent("Rendite nominal", value: Fmt.percent(row.nominalReturn))
                line("Kapital Jahresende", row.endCapital, bold: true, nominalFactor: row.nominalCapitalFactor)
            }
            Section {
                Text("Beträge: \(store.valueSuffix). Umschalten im Reiter „Jahre“ oder „Übersicht“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Fmt.year(row.year))
    }

    /// Jahresflüsse und Kapital zu Jahresbeginn: Inflation bis Jahresbeginn; Kapital zu Jahresende: bis Jahresende.
    private func line(_ label: String, _ value: Double, bold: Bool = false, nominalFactor: Double? = nil) -> some View {
        let shown = store.showNominal ? value * (nominalFactor ?? row.nominalFlowFactor) : value
        return LabeledContent {
            Text(verbatim: Fmt.euro(shown)).monospacedDigit().fontWeight(bold ? .semibold : .regular)
        } label: {
            Text(label).fontWeight(bold ? .semibold : .regular)
        }
    }
}
