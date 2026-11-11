import Charts
import RetirementCore
import SwiftUI

struct AnalysisView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { RetirementFinderView() } label: {
                        AnalysisLink(title: "Frühestes Arbeitsende", subtitle: "Welches Jahr ist machbar?",
                                     icon: "calendar.badge.clock")
                    }
                    NavigationLink { PensionChoiceView() } label: {
                        AnalysisLink(title: "Rente mit 63 oder 67?", subtitle: "Alle vier Kombinationen im Vergleich",
                                     icon: "person.2.fill")
                    }
                    NavigationLink { StressTestView() } label: {
                        AnalysisLink(title: "Stresstest Börsencrash", subtitle: "Was passiert bei einem Crash?",
                                     icon: "chart.line.downtrend.xyaxis")
                    }
                    NavigationLink { MonteCarloView() } label: {
                        AnalysisLink(title: "Monte-Carlo-Simulation", subtitle: "Erfolgswahrscheinlichkeit bei schwankenden Renditen",
                                     icon: "dice.fill")
                    }
                } footer: {
                    Text("Alle Analysen gehen vom Szenario im Reiter „Was wäre wenn“ aus.")
                }

                Section("Gespeicherte Szenarien") {
                    if store.savedScenarios.isEmpty {
                        Text("Noch keine – im Reiter „Was wäre wenn“ oben rechts speichern.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.savedScenarios) { saved in
                        SavedScenarioRow(saved: saved)
                    }
                    .onDelete { offsets in store.savedScenarios.remove(atOffsets: offsets) }
                }
            }
            .navigationTitle("Analysen")
        }
    }
}

private struct AnalysisLink: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint).frame(width: 30)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct SavedScenarioRow: View {
    @Environment(PlanStore.self) private var store
    let saved: SavedScenario

    var body: some View {
        let result = store.run(saved.scenario)
        Button {
            store.scenario = saved.scenario
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(saved.name).font(.headline)
                    Spacer()
                    if let result {
                        Image(systemName: result.isFeasible ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(result.isFeasible ? Color.green : Color.red)
                    }
                }
                Text(verbatim: "Arbeitsende \(Fmt.year(saved.scenario.workStopYear)) · Rendite \(Fmt.percent(saved.scenario.nominalReturn)) · Bedarf \(Fmt.euro(saved.scenario.monthlyNeed))/Monat")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let result {
                    Text(verbatim: "Depot am Ende: \(Fmt.compact(result.endCapital)) (heutige €) – Tippen zum Laden")
                        .font(.caption)
                }
            }
        }
        .foregroundStyle(.primary)
    }
}

// MARK: - Frühestes Arbeitsende

struct RetirementFinderView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        let candidates = store.inputs.flatMap { inputs in
            store.scenario.map { RetirementFinder.candidates(inputs, scenario: $0) }
        } ?? []
        let earliest = candidates.first { $0.feasible }

        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Frühestes machbares Arbeitsende").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: earliest.map { Fmt.year($0.year) } ?? "keines im Suchbereich")
                        .font(.largeTitle.bold())
                    Text("„Machbar“ heißt: Das Depot wird bis zum Modellende nie negativ.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Chart(candidates) { candidate in
                    BarMark(x: .value("Arbeitsende", candidate.year),
                            y: .value("Depot am Ende", max(0, candidate.endCapital)))
                        .foregroundStyle(candidate.feasible ? Color.green : Color.red.opacity(0.6))
                }
                .yearAxis()
                .euroAxis()
                .frame(height: 220)
            }
            Section("Je Arbeitsende-Jahr (heutige €)") {
                ForEach(candidates) { candidate in
                    HStack {
                        Text(verbatim: Fmt.year(candidate.year)).monospacedDigit().fontWeight(.semibold)
                        Image(systemName: candidate.feasible ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(candidate.feasible ? Color.green : Color.red)
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(verbatim: "Ende: \(Fmt.compact(candidate.endCapital))").font(.subheadline)
                            if let year = candidate.depletionYear {
                                Text(verbatim: "aufgebraucht \(Fmt.year(year))").font(.caption).foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Frühestes Arbeitsende")
    }
}

// MARK: - 63 oder 67

struct PensionChoiceView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        let outcomes = store.inputs.flatMap { inputs in
            store.scenario.map { PensionChoiceComparison.outcomes(inputs, scenario: $0) }
        } ?? []
        let best = outcomes.max { $0.endCapital < $1.endCapital }

        List {
            Section {
                Chart(outcomes) { outcome in
                    BarMark(x: .value("Kombination", label(outcome)), y: .value("Depot am Ende", outcome.endCapital))
                        .foregroundStyle(outcome.id == best?.id ? Color.green : Color.accentColor)
                }
                .euroAxis()
                .frame(height: 220)
            } footer: {
                Text("Depot am Modellende in heutigen €. Die App berechnet je Kombination Rentenhöhe, Steuern, PKV-Zuschuss und Zeitwertkonto-Punkte neu.")
            }
            ForEach(outcomes) { outcome in
                Section(label(outcome)) {
                    LabeledContent("Depot am Ende", value: Fmt.compact(outcome.endCapital))
                    LabeledContent("Tiefster Stand Brückenphase", value: Fmt.compact(outcome.minimumBridgeCapital))
                    LabeledContent("Netto-Renten (voll) / Monat", value: Fmt.euro(outcome.monthlyNetPensionAtFullRetirement))
                    LabeledContent("Machbar", value: outcome.feasible ? "Ja" : "Nein")
                }
            }
        }
        .navigationTitle("63 oder 67?")
    }

    private func label(_ outcome: PensionChoiceOutcome) -> String {
        "\(store.personA) \(outcome.personA67 ? "67" : "63") · \(store.personB) \(outcome.personB67 ? "67" : "63")"
    }
}

// MARK: - Stresstest

struct StressTestView: View {
    @Environment(PlanStore.self) private var store
    @State private var startYear: Int?
    @State private var duration = 3
    @State private var crashReturn = -0.15

    var body: some View {
        Group {
            if let inputs = store.inputs, let scenario = store.scenario {
                content(inputs: inputs, scenario: scenario)
            }
        }
        .navigationTitle("Stresstest")
    }

    @ViewBuilder
    private func content(inputs: ModelInputs, scenario: Scenario) -> some View {
        let year = startYear ?? scenario.workStopYear
        let base = Simulator.run(inputs, scenario: scenario)
        let crash = Simulator.run(inputs, scenario: stressed(scenario, year: year))

        Form {
            Section {
                ChartCard(model: ChartFactory.comparison(title: "Depot mit und ohne Crash (heutige Kaufkraft)", [
                    (name: "Mit Crash", color: ChartFactory.Palette.comparison, dash: .solid, result: crash),
                    (name: "Ohne Crash", color: ChartFactory.Palette.depot, dash: .dashed, result: base)
                ]), subtitle: "live berechnet")
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
                LabeledContent("Depot am Ende mit Crash", value: Fmt.compact(crash.endCapital))
                LabeledContent("Depot am Ende ohne Crash", value: Fmt.compact(base.endCapital))
                LabeledContent("Ergebnis", value: crash.isFeasible ? "Plan trägt weiterhin"
                                                   : "Depot leer ab \(crash.depletionYear.map(Fmt.year) ?? "")")
            }
            Section("Crash einstellen") {
                Stepper(value: Binding(get: { year }, set: { startYear = $0 }),
                        in: inputs.startYear...inputs.endYear) {
                    LabeledContent("Crash-Beginn", value: Fmt.year(year))
                }
                Stepper(value: $duration, in: 1...10) {
                    LabeledContent("Dauer", value: "\(duration) Jahre")
                }
                PercentSlider(title: "Rendite je Crash-Jahr", value: $crashReturn, range: -0.5...0)
            }
            Section("Schnellauswahl") {
                Button("Crash direkt bei Arbeitsende") { startYear = scenario.workStopYear }
                Button("Crash 5 Jahre vor Arbeitsende") { startYear = scenario.workStopYear - 5 }
                Button("Crash im späten Ruhestand (\(Fmt.year(min(inputs.endYear - 10, scenario.workStopYear + 25))))") {
                    startYear = min(inputs.endYear - 10, scenario.workStopYear + 25)
                }
            }
        }
    }
}

extension StressTestView {
    private func stressed(_ scenario: Scenario, year: Int) -> Scenario {
        var copy = scenario
        copy.stress = StressTest(startYear: year, duration: duration, crashReturn: crashReturn)
        return copy
    }
}

// MARK: - Monte Carlo

struct MonteCarloView: View {
    @Environment(PlanStore.self) private var store
    @State private var volatility = 0.15
    @State private var runs = 1000
    @State private var result: MonteCarloResult?
    @State private var isRunning = false

    var body: some View {
        Form {
            Section {
                PercentSlider(title: "Schwankung (Volatilität) p.a.", value: $volatility, range: 0.05...0.30)
                Picker("Anzahl Läufe", selection: $runs) {
                    Text("500").tag(500)
                    Text("1.000").tag(1000)
                    Text("5.000").tag(5000)
                }
                .pickerStyle(.segmented)
                Button {
                    Task { await calculate() }
                } label: {
                    if isRunning { ProgressView() } else { Text("Simulation starten") }
                }
                .disabled(isRunning)
            } footer: {
                Text("Jede Jahresrendite wird zufällig um die erwartete Rendite gezogen (lognormal). Ein globales Aktien-ETF-Portfolio hatte historisch etwa 15–18 % Schwankung.")
            }

            if let result {
                Section("Ergebnis") {
                    VStack(alignment: .leading) {
                        Text("Erfolgswahrscheinlichkeit").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: Fmt.percent(result.successRate, digits: 0))
                            .font(.largeTitle.bold())
                            .foregroundStyle(result.successRate >= 0.9 ? Color.green : result.successRate >= 0.75 ? Color.orange : Color.red)
                        Text(verbatim: "In \(Fmt.percent(result.successRate, digits: 0)) der \(result.runs) Läufe reicht das Depot bis \(Fmt.year(result.horizonYear)).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Chart(result.bands) { band in
                        AreaMark(x: .value("Jahr", band.year), yStart: .value("P10", band.p10), yEnd: .value("P90", band.p90))
                            .foregroundStyle(Color.accentColor.opacity(0.15))
                        AreaMark(x: .value("Jahr", band.year), yStart: .value("P25", band.p25), yEnd: .value("P75", band.p75))
                            .foregroundStyle(Color.accentColor.opacity(0.3))
                        LineMark(x: .value("Jahr", band.year), y: .value("Median", band.p50))
                            .foregroundStyle(Color.accentColor)
                    }
                    .yearAxis()
                    .euroAxis()
                    .frame(height: 240)
                    Text("Dunkles Band: mittlere 50 % der Läufe · helles Band: 10–90 % · Linie: Median (heutige €)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    LabeledContent("Median Depot am Ende", value: Fmt.compact(result.medianEndCapital))
                    LabeledContent("Ungünstige 10 % am Ende", value: Fmt.compact(result.p10EndCapital))
                }
                if !result.depletionYears.isEmpty {
                    Section("Wann wird es in den gescheiterten Läufen knapp?") {
                        let first = result.depletionYears.keys.min() ?? 0
                        let mostCommon = result.depletionYears.max { $0.value < $1.value }?.key ?? 0
                        LabeledContent("Frühestes Aufbrauchen", value: Fmt.year(first))
                        LabeledContent("Häufigstes Jahr", value: Fmt.year(mostCommon))
                    }
                }
            }
        }
        .navigationTitle("Monte Carlo")
        .onChange(of: store.scenario) { _, _ in result = nil }
    }

    private func calculate() async {
        guard let inputs = store.inputs, let scenario = store.scenario else { return }
        isRunning = true
        let volatility = volatility
        let runs = runs
        result = await Task.detached(priority: .userInitiated) {
            MonteCarlo.run(inputs, scenario: scenario, volatility: volatility, runs: runs)
        }.value
        isRunning = false
    }
}
