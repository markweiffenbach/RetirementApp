import RetirementCore
import SwiftUI

/// Übersicht für die aktuellen Eingaben: Kennzahlen, Diagramme und Zeitstrahl – alles live gerechnet.
struct DashboardView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        NavigationStack {
            ScrollView {
                if let result = store.result, let inputs = store.inputs {
                    content(result: result, inputs: inputs)
                        .padding()
                }
            }
            .navigationTitle("Übersicht")
        }
    }

    @ViewBuilder
    private func content(result: SimulationResult, inputs: ModelInputs) -> some View {
        let scenario = result.scenario
        let derived = result.derived
        let fullPensionYear = min(max(derived.pensionStartA, derived.pensionStartB) + 1, inputs.endYear)
        let pensionRow = result.row(fullPensionYear)
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        let horizonYear = result.horizonYear
        let horizonAge = horizonYear - inputs.personA.birthYear
        let inheritanceDetail: String = scenario.inheritanceAmount > 0
            ? "ohne PKV · mit Erbe \(Fmt.compact(scenario.inheritanceAmount))"
            : "ohne PKV · ohne Erbe"

        VStack(alignment: .leading, spacing: 16) {
            StatusBanner(result: result, isModified: store.isModified)

            ValueModePicker()

            LazyVGrid(columns: columns, spacing: 12) {
                MetricTile(title: "Depot heute", value: Fmt.compact(scenario.initialCapital),
                           detail: store.isModified ? "aktuelle Eingabe" : "Stand Updates-Log", systemImage: "banknote")
                MetricTile(title: "Depot bei Arbeitsende \(Fmt.year(scenario.workStopYear))",
                           value: Fmt.compact(result.row(scenario.workStopYear).map(store.capital) ?? 0),
                           detail: store.valueSuffix, systemImage: "flag.checkered")
                MetricTile(title: "Depot am Ende \(Fmt.year(inputs.endYear))",
                           value: Fmt.compact(result.rows.last.map(store.capital) ?? 0),
                           detail: store.valueSuffix, systemImage: "hourglass.bottomhalf.filled")
                MetricTile(title: "Depot im Zieljahr \(Fmt.year(horizonYear))",
                           value: Fmt.compact(result.row(horizonYear).map(store.capital) ?? 0),
                           detail: "Alter \(horizonAge) · \(store.valueSuffix)",
                           systemImage: "target", tint: .teal)
                MetricTile(title: "Höchster Monatsbedarf bis \(Fmt.year(horizonYear))",
                           value: Fmt.euro(store.maxMonthlyNeed), detail: inheritanceDetail,
                           systemImage: "arrow.up.right.circle", tint: .teal)
                MetricTile(title: "Frühestes Arbeitsende",
                           value: store.earliestWorkStop.map(Fmt.year) ?? "–",
                           detail: "geplant: \(Fmt.year(scenario.workStopYear))", systemImage: "calendar.badge.clock",
                           tint: .green)
                MetricTile(title: "Netto-Renten \(Fmt.year(fullPensionYear))",
                           value: Fmt.euro(((pensionRow?.pensionsA ?? 0) + (pensionRow?.pensionsB ?? 0)) / 12),
                           detail: "pro Monat nach Steuern, heutige €", systemImage: "person.2.fill", tint: .indigo)
                MetricTile(title: "Bedarf ab Arbeitsende",
                           value: Fmt.euro(scenario.monthlyNeed),
                           detail: "pro Monat + PKV", systemImage: "cart.fill", tint: .orange)
            }

            ChartCard(model: ChartFactory.capital(result), subtitle: "live berechnet")
            ChartCard(model: ChartFactory.coverage(result, personA: store.personA, personB: store.personB),
                      subtitle: "live berechnet", height: 320)

            GroupBox("Zeitstrahl") {
                TimelineList(result: result, inputs: inputs)
            }

            GroupBox("Aktuelle Eingaben") {
                VStack(spacing: 8) {
                    AssumptionRow(label: "Arbeitsende", value: Fmt.year(scenario.workStopYear))
                    AssumptionRow(label: "Rente \(store.personA)", value: Fmt.choice(scenario.personA67))
                    AssumptionRow(label: "Rente \(store.personB)", value: Fmt.choice(scenario.personB67))
                    AssumptionRow(label: "Rendite nominal", value: Fmt.percent(scenario.nominalReturn))
                    AssumptionRow(label: "Inflation", value: Fmt.percent(scenario.inflation))
                    AssumptionRow(label: "Rendite real", value: Fmt.percent(scenario.realReturn, digits: 2))
                    AssumptionRow(label: "Sparrate bis Arbeitsende", value: Fmt.euro(scenario.etfMonthly) + " / Monat")
                    AssumptionRow(label: "Immobilie", value: scenario.sellProperty
                                    ? "Verkauf \(Fmt.year(scenario.propertySaleYear)) · \(Fmt.compact(derived.propertyProceeds))"
                                    : "kein Verkauf")
                    AssumptionRow(label: "Erbe", value: scenario.inheritanceAmount > 0
                                    ? "\(Fmt.year(scenario.inheritanceYear)) · \(Fmt.compact(scenario.inheritanceAmount))"
                                    : "nicht berücksichtigt")
                    Text("Ändern im Reiter „Eingaben“ – alles rechnet sofort neu.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

struct AssumptionRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: value).monospacedDigit()
        }
        .font(.subheadline)
    }
}

struct StatusBanner: View {
    let result: SimulationResult
    let isModified: Bool

    var body: some View {
        let ok = result.isFeasible
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(ok ? Color.green : Color.red)
            VStack(alignment: .leading, spacing: 4) {
                Text(ok ? "Der Plan trägt" : "Achtung: Deckungslücke")
                    .font(.headline)
                if ok {
                    Text(verbatim: "Das Depot reicht mit den aktuellen Eingaben bis \(Fmt.year(result.horizonYear)). Niedrigster Stand ab dem Arbeitsende: \(Fmt.compact(result.minimumCapitalAfterWorkStop)).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "Das Depot ist \(result.depletionYear.map(Fmt.year) ?? "") aufgebraucht.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if isModified {
                    Text("Eingaben weichen vom Stand der Excel-Datei ab.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background((ok ? Color.green : Color.red).opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct TimelineList: View {
    @Environment(PlanStore.self) private var store
    let result: SimulationResult
    let inputs: ModelInputs

    private struct Event: Identifiable {
        let id = UUID()
        let year: Int
        let title: String
        let icon: String
    }

    private var events: [Event] {
        let d = result.derived
        let s = result.scenario
        var list: [Event] = [
            Event(year: s.workStopYear, title: "Arbeitsende (beide)", icon: "briefcase"),
            Event(year: d.pensionStartA, title: "Gesetzliche Rente \(store.personA) (\(s.personA67 ? "67" : "63"))", icon: "person.fill"),
            Event(year: d.pensionStartB, title: "Gesetzliche Rente \(store.personB) (\(s.personB67 ? "67" : "63"))", icon: "person.fill"),
            Event(year: inputs.lumpYear, title: "Kapitalzahlung Direktversicherung (\(Fmt.compact(inputs.lumpGross)) vor Steuern)", icon: "gift")
        ]
        // Laufende Renten aus Verträgen – nur, wenn der Baustein als Rente läuft (nicht bei Kapitalauszahlung)
        let streams: [(monthly: Double, year: Int, title: String)] = [
            (d.privateBMonthly, inputs.privateB.startYear, "Private Rente \(store.personB)"),
            (d.riesterAEffective, inputs.riesterA.startYear, "Riester \(store.personA)"),
            (d.riesterBMonthly, inputs.riesterB.startYear, "Riester \(store.personB)"),
            (d.ruerupAEffective, inputs.ruerupA.startYear, "Rürup \(store.personA)"),
            (d.dv2AMonthly, inputs.dv2A.startYear, "Direktversicherung \(store.personA) als Rente")
        ]
        for stream in streams where stream.monthly > 0 {
            list.append(Event(year: stream.year, title: stream.title, icon: "doc.text"))
        }
        for (year, amount) in d.bavPayouts.sorted(by: { $0.key < $1.key }) where amount > 1 {
            list.append(Event(year: year, title: "Versorgungskonten: Auszahlung \(Fmt.compact(amount)) vor Steuern", icon: "building.columns"))
        }
        if d.riesterACapital > 0 {
            list.append(Event(year: inputs.riesterA.startYear, title: "Riester \(store.personA): Teilkapital \(Fmt.compact(d.riesterACapital)) vor Steuern", icon: "banknote"))
        }
        if d.riesterBCapital > 0 {
            list.append(Event(year: inputs.riesterB.startYear, title: "Riester \(store.personB): Teilkapital \(Fmt.compact(d.riesterBCapital)) vor Steuern", icon: "banknote"))
        }
        if d.privateBCapital > 0 {
            list.append(Event(year: inputs.privateBCapitalYear, title: "Private Rentenversicherung \(store.personB): Kapital \(Fmt.compact(d.privateBCapital))", icon: "banknote"))
        }
        if s.inheritanceAmount > 0 {
            list.append(Event(year: s.inheritanceYear, title: "Erbe (\(Fmt.compact(s.inheritanceAmount)), heutige Kaufkraft)", icon: "gift"))
        }
        let premiumYears = result.rows.filter { $0.extraPremiums > 0 }
        if let first = premiumYears.first, let last = premiumYears.last {
            let total = premiumYears.map(\.extraPremiums).reduce(0, +)
            list.append(Event(year: first.year, title: "Versicherungs-Mehrbeiträge (SIGNAL-Dynamik) bis \(Fmt.year(last.year)), zusammen \(Fmt.compact(total))", icon: "arrow.up.forward"))
        }
        list.append(Event(year: result.horizonYear, title: "Ziel: Bis hier soll das Geld reichen (Alter \(result.horizonYear - inputs.personA.birthYear))", icon: "target"))
        if s.sellProperty {
            list.append(Event(year: s.propertySaleYear, title: "Verkauf der Immobilie (\(Fmt.compact(d.propertyProceeds)) in heutiger Kaufkraft), danach Miete", icon: "house"))
        }
        if d.azkReleaseAllowed {
            list.append(Event(year: s.workStopYear, title: "Zeitwertkonto: Freistellung für \(inputs.azkYears) Jahre", icon: "clock.arrow.circlepath"))
        } else {
            // Arbeitsende vor dem Freistellungsalter: Auszahlung auf einmal im letzten Jahr mit Gehalt
            let payoutYear = s.workStopYear - 1
            let releaseYear = inputs.personA.birthYear + Int(inputs.azkReleaseMinAge.rounded(.up))
            let tax = result.row(payoutYear)?.incomeTax ?? 0
            list.append(Event(year: payoutYear, title: "Zeitwertkonto: Auszahlung auf einmal (\(Fmt.compact(d.azkGrossTotal)) vor Steuern, \(Fmt.compact(tax)) Einkommensteuer in dem Jahr) – Freistellung erst ab Arbeitsende \(Fmt.year(releaseYear))", icon: "exclamationmark.circle"))
        }
        return list.filter { $0.year >= inputs.startYear && $0.year <= inputs.endYear }.sorted { $0.year < $1.year }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(events) { event in
                HStack(spacing: 12) {
                    Text(verbatim: Fmt.year(event.year))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .frame(width: 48, alignment: .leading)
                    Image(systemName: event.icon).foregroundStyle(.tint).frame(width: 20)
                    Text(event.title).font(.subheadline)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
