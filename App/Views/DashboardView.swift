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
        let horizonYear = result.horizonYear
        let horizonAge = horizonYear - inputs.personA.birthYear
        let maxNeed = SustainableSpending.maxMonthlyNeed(inputs, scenario: scenario)
        let inheritanceDetail: String = scenario.inheritanceAmount > 0
            ? "ohne PKV · mit Erbe \(Fmt.compact(scenario.inheritanceAmount))"
            : "ohne PKV · ohne Erbe"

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
                MetricTile(title: "Depot im Zieljahr \(Fmt.year(horizonYear))",
                           value: Fmt.compact(result.row(horizonYear).map(store.capital) ?? 0),
                           detail: "Alter \(horizonAge) · \(store.valueSuffix)",
                           systemImage: "target", tint: .teal)
                MetricTile(title: "Höchster Monatsbedarf bis \(Fmt.year(horizonYear))",
                           value: Fmt.euro(maxNeed), detail: inheritanceDetail,
                           systemImage: "arrow.up.right.circle", tint: .teal)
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

            ExcelChartsSection()

            if store.plan?.charts.isEmpty ?? true {
                // Datei ohne Diagramme: gleiche Darstellung, live aus der App-Rechnung
                ChartCard(model: ChartFactory.capital(result), subtitle: "berechnet von der App")
                ChartCard(model: ChartFactory.coverage(result, personA: store.personA, personB: store.personB),
                          subtitle: "berechnet von der App", height: 320)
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

/// Alle Diagramme aus der Excel-Datei, gruppiert nach Tabellenblatt (Dashboard zuerst).
struct ExcelChartsSection: View {
    @Environment(PlanStore.self) private var store

    private var groups: [(sheet: String, charts: [ChartModel])] {
        let charts = store.plan?.charts ?? []
        var order: [String] = []
        var bySheet: [String: [ChartModel]] = [:]
        for chart in charts {
            let sheet = chart.sheet ?? "Excel"
            if bySheet[sheet] == nil { order.append(sheet) }
            bySheet[sheet, default: []].append(chart)
        }
        let ordered = order.filter { $0 == "Dashboard" } + order.filter { $0 != "Dashboard" }
        return ordered.map { ($0, bySheet[$0] ?? []) }
    }

    var body: some View {
        ForEach(groups, id: \.sheet) { group in
            VStack(alignment: .leading, spacing: 12) {
                Label(group.sheet == "Dashboard" ? "Dein Excel-Dashboard" : "Excel: \(group.sheet)",
                      systemImage: "tablecells")
                    .font(.headline)
                    .padding(.top, 4)
                ForEach(group.charts) { chart in
                    ChartCard(model: chart, subtitle: "aus der Excel-Datei · Stand \(Fmt.date(store.plan?.importedAt ?? Date()))",
                              height: chart.hasBars && chart.categories.count > 12 ? 320 : 260)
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
                    Text(verbatim: "Das Depot reicht bei den Excel-Annahmen bis \(Fmt.year(result.horizonYear)). Niedrigster Stand in der Brückenphase: \(Fmt.compact(result.minimumBridgeCapital)).")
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
        for (year, amount) in d.bavPayouts.sorted(by: { $0.key < $1.key }) where amount > 1 {
            list.append(Event(year: year, title: "Betriebliche Versorgung: Auszahlung netto \(Fmt.compact(amount))", icon: "building.columns"))
        }
        if d.riesterLumpNet > 0 {
            list.append(Event(year: inputs.riesterA.startYear, title: "Riester \(store.personA): Teilkapital netto \(Fmt.compact(d.riesterLumpNet))", icon: "banknote"))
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
        if d.propertySaleValue > 0 {
            list.append(Event(year: s.workStopYear, title: "Verkauf der Immobilie (\(Fmt.compact(d.propertySaleValue))), danach Miete", icon: "house"))
        }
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
