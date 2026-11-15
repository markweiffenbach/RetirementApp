import RetirementCore
import SwiftUI

/// Jahr für Jahr mit den aktuellen Eingaben.
struct YearsView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ValueModePicker()
                }
                if let result = store.result {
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
                    Text(verbatim: "Einzahlung \(Fmt.compact(store.flow(row.deposit, in: row)))")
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
            Section {
                line("Gehälter (netto)", row.salary)
                line("Zeitwertkonto", row.azk)
                line("Renten \(store.personA)", row.pensionsA)
                line("Renten \(store.personB)", row.pensionsB)
                line("Einmalzahlungen", row.oneOffPayments)
                line("Summe", row.totalIncome, bold: true)
            } header: {
                Text("Einnahmen nach Steuern")
            } footer: {
                if row.incomeTax > 0 || row.socialContributions > 0 {
                    Text(verbatim: "Vor Steuern: Zeitwertkonto \(Fmt.euro(shown(row.azkGross))), Renten \(Fmt.euro(shown(row.pensionsAGross + row.pensionsBGross))), Einmalzahlungen \(Fmt.euro(shown(row.oneOffPaymentsGross))). Darauf nach Tarif \(Fmt.euro(shown(row.incomeTax))) Einkommensteuer und Soli\(row.socialContributions > 0 ? " sowie \(Fmt.euro(shown(row.socialContributions))) Sozialabgaben" : "").")
                }
            }
            Section {
                line("Bedarf inkl. PKV und Miete", row.need)
                if row.healthInsurance > 0 {
                    line("davon Krankenversicherung", row.healthInsurance)
                }
                if row.extraPremiums > 0 {
                    line("Versicherungs-Mehrbeitrag (SIGNAL-Dynamik)", row.extraPremiums)
                }
                line("Summe", row.spending, bold: true)
            } header: {
                Text("Ausgaben")
            } footer: {
                if row.yearFraction < 1 {
                    Text(verbatim: "Startjahr: Die Rechnung beginnt am Datum des Depotstands. Vom laufenden Jahr zählen nur noch \(Fmt.percent(row.yearFraction, digits: 0)) der Einnahmen, Ausgaben und der Rendite.")
                }
            }
            Section("Depot") {
                line("Depot Jahresbeginn", row.beginCapital)
                line("Einzahlung ins Depot", row.deposit)
                line("Entnahme (netto)", row.withdrawal)
                line("Verkauf inkl. Abgeltungsteuer", row.grossWithdrawal)
                line("Abgeltungsteuer + Soli", row.taxPaid)
                if row.shortfall > 0 {
                    line("Deckungslücke (Depot leer)", row.shortfall, bold: true)
                        .foregroundStyle(.red)
                }
                LabeledContent("Gewinnanteil im Depot", value: Fmt.percent(row.gainRatio))
                LabeledContent("Rendite nominal", value: Fmt.percent(row.nominalReturn))
                line("Depot Jahresende", row.endCapital, bold: true, nominalFactor: row.nominalCapitalFactor)
            }
            Section {
                Text("Beträge: \(store.valueSuffix). Umschalten im Reiter „Jahre“ oder „Übersicht“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Fmt.year(row.year))
    }

    /// Betrag in der gewählten Darstellung (heutige € oder nominal mit Inflation bis Jahresbeginn).
    private func shown(_ value: Double) -> Double {
        store.showNominal ? value * row.nominalFlowFactor : value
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
