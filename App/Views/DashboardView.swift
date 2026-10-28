import RetirementCore
import SwiftUI

struct DashboardView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        NavigationStack {
            ScrollView {
                if let result = store.baseResult, let inputs = store.inputs {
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
        let fullPensionYear = max(derived.pensionStartA, derived.pensionStartB)
        let pensionRow = result.row(fullPensionYear)
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

        VStack(alignment: .leading, spacing: 16) {
            StatusBanner(result: result, earliest: store.earliestWorkStop)

            ValueModePicker()

            LazyVGrid(columns: columns, spacing: 12) {
                MetricTile(title: "Depot heute", value: Fmt.compact(scenario.initialCapital),
                           detail: "Stand Updates-Log", systemImage: "banknote")
                MetricTile(title: "Depot bei Arbeitsende \(Fmt.year(scenario.workStopYear))",
                           value: Fmt.compact(result.row(scenario.workStopYear).map(store.capital) ?? 0),
                           detail: store.valueSuffix, systemImage: "flag.checkered")
                MetricTile(title: "Depot am Ende \(Fmt.year(inputs.endYear))",
                           value: Fmt.compact(result.rows.last.map(store.capital) ?? 0),
                           detail: store.valueSuffix, systemImage: "hourglass.bottomhalf.filled")
                MetricTile(title: "Frühestes Arbeitsende",
                           value: store.earliestWorkStop.map(Fmt.year) ?? "–",
                           detail: "geplant: \(Fmt.year(scenario.workStopYear))", systemImage: "calendar.badge.clock",
                           tint: .green)
                MetricTile(title: "Netto-Renten ab \(Fmt.year(fullPensionYear))",
                           value: Fmt.euro(((pensionRow?.pensionsA ?? 0) + (pensionRow?.pensionsB ?? 0)) / 12),
                           detail: "pro Monat, heutige €", systemImage: "person.2.fill", tint: .indigo)
                MetricTile(title: "Bedarf im Ruhestand",
                           value: Fmt.euro(scenario.monthlyNeed),
                           detail: "pro Monat + PKV", systemImage: "cart.fill", tint: .orange)
            }

            GroupBox("Depotverlauf (\(store.valueSuffix))") {
                CapitalChart(result: result)
            }

            GroupBox("Woher kommt das Geld?") {
                IncomeChart(result: result)
            }

            GroupBox("Zeitstrahl") {
                TimelineList(result: result, inputs: inputs)
            }

            GroupBox("Annahmen aus Excel") {
                VStack(spacing: 8) {
                    AssumptionRow(label: "Rendite nominal", value: Fmt.percent(scenario.nominalReturn))
                    AssumptionRow(label: "Inflation", value: Fmt.percent(scenario.inflation))
                    AssumptionRow(label: "Rendite real", value: Fmt.percent(scenario.realReturn, digits: 2))
                    AssumptionRow(label: "Bedarf Erwerbsphase", value: Fmt.euro(scenario.annualNeedWorkPhase) + " / Jahr")
                    AssumptionRow(label: "ETF-Sparrate", value: Fmt.euro(scenario.etfMonthly) + " / Monat")
                    AssumptionRow(label: "Rente \(store.personA)", value: Fmt.choice(scenario.personA67))
                    AssumptionRow(label: "Rente \(store.personB)", value: Fmt.choice(scenario.personB67))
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
    let earliest: Int?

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
                    Text(verbatim: "Das Depot reicht bei den Excel-Annahmen bis \(Fmt.year(result.rows.last?.year ?? 0)). Niedrigster Stand in der Brückenphase: \(Fmt.compact(result.minimumBridgeCapital)).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "Das Depot ist \(result.depletionYear.map(Fmt.year) ?? "") aufgebraucht.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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
            Event(year: inputs.lumpYear, title: "Einmalzahlung Direktversicherung (netto \(Fmt.compact(d.lumpNet)))", icon: "gift"),
            Event(year: inputs.privateB.startYear, title: "Private Rente \(store.personB)", icon: "doc.text"),
            Event(year: inputs.riesterA.startYear, title: "Riester \(store.personA)", icon: "doc.text"),
            Event(year: inputs.riesterB.startYear, title: "Riester \(store.personB)", icon: "doc.text"),
            Event(year: inputs.ruerupA.startYear, title: "Rürup \(store.personA)", icon: "doc.text")
        ]
        if d.azkReleaseAllowed {
            list.append(Event(year: s.workStopYear, title: "Zeitwertkonto: Freistellung für \(inputs.azkYears) Jahre", icon: "clock.arrow.circlepath"))
        } else {
            list.append(Event(year: s.workStopYear - 1, title: "Zeitwertkonto: Störfall-Einmalzahlung", icon: "exclamationmark.circle"))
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
