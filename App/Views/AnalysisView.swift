import Charts
import RetirementCore
import SwiftUI

struct AnalysisView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.document?.hasMonteCarlo == true {
                        NavigationLink { MonteCarloReportView() } label: {
                            AnalysisLink(title: "Monte Carlo", subtitle: "Wie sicher reicht das Depot bei schwankenden Renditen?",
                                         icon: "dice.fill")
                        }
                    }
                    NavigationLink { WorkStopFinderView() } label: {
                        AnalysisLink(title: "Frühestes Arbeitsende", subtitle: "Welches Jahr ist machbar?",
                                     icon: "calendar.badge.clock")
                    }
                    NavigationLink { PensionChoiceView() } label: {
                        AnalysisLink(title: "Rente mit 63 oder 67?", subtitle: "Alle Kombinationen im Vergleich",
                                     icon: "person.2.fill")
                    }
                    NavigationLink { StressTestView() } label: {
                        AnalysisLink(title: "Stresstest Börsencrash", subtitle: "Was passiert bei einem Crash?",
                                     icon: "chart.line.downtrend.xyaxis")
                    }
                } footer: {
                    Text(store.hasChanges ? "Alle Analysen rechnen mit deinen Änderungen aus „Was wäre wenn“."
                                          : "Alle Analysen rechnen mit den Werten aus deiner Datei.")
                }

                Section("Gespeicherte Szenarien") {
                    if store.savedScenarios.isEmpty {
                        Text("Noch keine – im Reiter „Was wäre wenn“ oben rechts speichern.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.savedScenarios) { saved in
                        Button {
                            store.load(saved)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(saved.name).font(.headline)
                                Text(verbatim: saved.changes.map { "\($0.label): \($0.value.displayText)" }
                                    .joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                Text("Tippen zum Laden – dann unter „Was wäre wenn“ ansehen")
                                    .font(.caption2)
                                    .foregroundStyle(.tint)
                            }
                        }
                        .foregroundStyle(.primary)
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

// MARK: - Monte Carlo

struct MonteCarloReportView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        ScrollView {
            if let current = store.current {
                VStack(alignment: .leading, spacing: 16) {
                    if store.isCalculating {
                        ProgressView("Rechnet …").frame(maxWidth: .infinity)
                    }
                    if store.hasChanges {
                        Label("Mit deinen Änderungen aus „Was wäre wenn“", systemImage: "slider.horizontal.3")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    ReportView(blocks: current.monteCarlo,
                               subtitle: store.hasChanges ? "mit deinen Änderungen" : "berechnet aus deiner Datei",
                               showTitle: true)
                }
                .padding()
            }
        }
        .navigationTitle("Monte Carlo")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Frühestes Arbeitsende

struct WorkStopFinderView: View {
    @Environment(PlanStore.self) private var store
    @State private var candidates: [PlanAnalyses.WorkStopCandidate]?

    var body: some View {
        List {
            if let candidates {
                let earliest = candidates.first { $0.metrics.reachesTarget }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Frühestes machbares Arbeitsende").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: earliest.map { String($0.year) } ?? "keines im Suchbereich")
                            .font(.largeTitle.bold())
                        Text(verbatim: "„Machbar“ heißt: Das Depot wird bis zum Zieljahr \(candidates.first?.metrics.targetYear.map(String.init) ?? "") nie leer (feste Rendite).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Chart(candidates) { candidate in
                        BarMark(x: .value("Arbeitsende", candidate.year),
                                y: .value("Depot im Zieljahr", max(0, candidate.metrics.depotAtTarget ?? 0)))
                            .foregroundStyle(candidate.metrics.reachesTarget ? Color.green : Color.red.opacity(0.6))
                    }
                    .yearAxis()
                    .euroAxis()
                    .frame(height: 220)
                }
                Section("Je Arbeitsende-Jahr (heutige €)") {
                    ForEach(candidates) { candidate in
                        HStack {
                            Text(verbatim: String(candidate.year)).monospacedDigit().fontWeight(.semibold)
                            Image(systemName: candidate.metrics.reachesTarget ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(candidate.metrics.reachesTarget ? Color.green : Color.red)
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(verbatim: "Zieljahr: \(Fmt.compact(candidate.metrics.depotAtTarget ?? 0))")
                                    .font(.subheadline)
                                if let year = candidate.metrics.depletionYear, !candidate.metrics.reachesTarget {
                                    Text(verbatim: "leer ab \(year)").font(.caption).foregroundStyle(.red)
                                }
                            }
                        }
                    }
                }
            } else {
                HStack {
                    ProgressView()
                    Text("Rechnet alle Jahre durch …").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Frühestes Arbeitsende")
        .task(id: store.revision) {
            candidates = nil
            candidates = await store.analyze { document, overrides in
                PlanAnalyses.workStopCandidates(document.workbook, overrides: overrides)
            }
        }
    }
}

// MARK: - 63 oder 67

struct PensionChoiceView: View {
    @Environment(PlanStore.self) private var store
    @State private var outcomes: [PlanAnalyses.ChoiceOutcome]?

    var body: some View {
        List {
            if let outcomes {
                if outcomes.isEmpty {
                    Text("In der Datei wurde keine Auswahl zum Rentenbeginn gefunden.")
                        .foregroundStyle(.secondary)
                } else {
                    let best = outcomes.max { ($0.metrics.depotAtTarget ?? 0) < ($1.metrics.depotAtTarget ?? 0) }
                    Section {
                        Chart(outcomes) { outcome in
                            BarMark(x: .value("Kombination", shortLabel(outcome)),
                                    y: .value("Depot im Zieljahr", outcome.metrics.depotAtTarget ?? 0))
                                .foregroundStyle(outcome.id == best?.id ? Color.green : Color.accentColor)
                        }
                        .euroAxis()
                        .frame(height: 220)
                    } footer: {
                        Text("Depot im Zieljahr in heutigen €, feste Rendite. Gerechnet mit denselben Formeln wie in deiner Datei.")
                    }
                    ForEach(outcomes) { outcome in
                        Section(shortLabel(outcome)) {
                            ForEach(outcome.choices, id: \.0) { choice in
                                LabeledContent(choice.0, value: choice.1)
                                    .font(.caption)
                            }
                            LabeledContent("Depot im Zieljahr", value: Fmt.compact(outcome.metrics.depotAtTarget ?? 0))
                            LabeledContent("Niedrigster Stand ab Arbeitsende",
                                           value: Fmt.compact(outcome.metrics.minimumAfterWorkStop ?? 0))
                            LabeledContent("Reicht bis zum Zieljahr", value: outcome.metrics.reachesTarget ? "Ja" : "Nein")
                        }
                    }
                }
            } else {
                HStack {
                    ProgressView()
                    Text("Rechnet …").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("63 oder 67?")
        .task(id: store.revision) {
            outcomes = nil
            outcomes = await store.analyze { document, overrides in
                PlanAnalyses.pensionCombinations(document.workbook, items: document.inputs, overrides: overrides)
            }
        }
    }

    private func shortLabel(_ outcome: PlanAnalyses.ChoiceOutcome) -> String {
        outcome.choices.map { label, option in
            let person = store.persons.first { label.contains($0) } ?? label
            return "\(person) \(option.prefix(2))"
        }
        .joined(separator: " · ")
    }
}

// MARK: - Stresstest

struct StressTestView: View {
    @Environment(PlanStore.self) private var store
    @State private var startYear: Int?
    @State private var duration = 3
    @State private var crashReturn = -0.15
    @State private var result: PlanAnalyses.StressResult?

    private var trigger: String { "\(store.revision)-\(startYear ?? 0)-\(duration)-\(crashReturn)" }

    var body: some View {
        let workStop = store.current?.metrics.workStopYear ?? Calendar.current.component(.year, from: Date())
        let year = startYear ?? workStop
        let firstYear = store.base?.years?.rows.first?.year ?? workStop - 10
        let lastYear = store.base?.years?.rows.last?.year ?? workStop + 40
        Form {
            Section {
                if let result {
                    ChartCard(model: comparisonChart(result), subtitle: "feste Rendite, in den Crash-Jahren \(Fmt.percent(crashReturn, digits: 0)) real")
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                    LabeledContent("Depot im Zieljahr mit Crash", value: Fmt.compact(result.stressed.depotAtTarget ?? 0))
                    LabeledContent("Depot im Zieljahr ohne Crash", value: Fmt.compact(result.base.depotAtTarget ?? 0))
                    LabeledContent("Ergebnis", value: result.stressed.reachesTarget ? "Plan trägt weiterhin"
                                   : "Depot leer ab \(result.stressed.depletionYear.map(String.init) ?? "–")")
                } else {
                    ProgressView()
                }
            }
            Section("Crash einstellen") {
                Stepper(value: Binding(get: { year }, set: { startYear = $0 }), in: firstYear...lastYear) {
                    LabeledContent("Crash-Beginn", value: String(year))
                }
                Stepper(value: $duration, in: 1...10) {
                    LabeledContent("Dauer", value: "\(duration) Jahre")
                }
                VStack(alignment: .leading) {
                    LabeledContent("Reale Rendite je Crash-Jahr", value: Fmt.percent(crashReturn, digits: 1))
                    Slider(value: $crashReturn, in: -0.5...0, step: 0.01)
                }
            }
            Section("Schnellauswahl") {
                Button("Crash direkt bei Arbeitsende") { startYear = workStop }
                Button("Crash 5 Jahre vor Arbeitsende") { startYear = workStop - 5 }
                Button("Crash 10 Jahre nach Arbeitsende") { startYear = workStop + 10 }
            }
        }
        .navigationTitle("Stresstest")
        .task(id: trigger) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let start = year, length = duration, crash = crashReturn
            let outcome = await store.analyze { document, overrides in
                PlanAnalyses.stressTest(document.workbook, overrides: overrides, startYear: start, years: length,
                                        crashReturn: crash)
            }
            if !Task.isCancelled { result = outcome ?? nil }
        }
    }

    private func comparisonChart(_ result: PlanAnalyses.StressResult) -> ChartModel {
        let years = result.base.depotByYear.keys.sorted()
        return ChartModel(id: "stress", title: "Depot mit und ohne Crash (heutige €)", stackedBars: false,
                          categories: years.map(String.init),
                          series: [
                              ChartSeries(id: "crash", name: "Mit Crash", kind: .line, colorHex: "C00000", lineWidth: 2.5,
                                          values: years.map { result.stressed.depotByYear[$0] }),
                              ChartSeries(id: "base", name: "Ohne Crash", kind: .line, colorHex: "2E75B6", lineWidth: 2,
                                          dash: .dashed, values: years.map { result.base.depotByYear[$0] })
                          ])
    }
}
