import RetirementCore
import SwiftUI

struct SimulationView: View {
    @Environment(PlanStore.self) private var store
    @State private var showSave = false
    @State private var scenarioName = ""

    var body: some View {
        NavigationStack {
            Group {
                if let scenario = store.scenario, let result = store.result, let base = store.baseResult,
                   let inputs = store.inputs {
                    form(scenario: scenario, result: result, base: base, inputs: inputs)
                } else {
                    ContentUnavailableView("Keine Daten", systemImage: "tray")
                }
            }
            .navigationTitle("Was wäre wenn")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Zurücksetzen") { store.resetScenario() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        scenarioName = ""
                        showSave = true
                    } label: {
                        Label("Speichern", systemImage: "square.and.arrow.down")
                    }
                }
            }
            .alert("Szenario speichern", isPresented: $showSave) {
                TextField("Name", text: $scenarioName)
                Button("Speichern") { store.saveCurrentScenario(named: scenarioName) }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Gespeicherte Szenarien findet ihr unter „Analysen“.")
            }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<Scenario, T>, _ fallback: Scenario) -> Binding<T> {
        Binding(
            get: { store.scenario?[keyPath: keyPath] ?? fallback[keyPath: keyPath] },
            set: { store.scenario?[keyPath: keyPath] = $0 }
        )
    }

    /// Planungshorizont; ältere gespeicherte Szenarien ohne Horizont rechnen bis zum Modellende.
    private func horizonBinding(_ inputs: ModelInputs) -> Binding<Int> {
        Binding(
            get: {
                let year = store.scenario?.horizonYear ?? 0
                return year > 0 ? min(max(year, inputs.startYear), inputs.endYear) : inputs.endYear
            },
            set: { store.scenario?.horizonYear = $0 }
        )
    }

    private func defaultInheritanceYear(_ inputs: ModelInputs) -> Int {
        inputs.inheritanceYear >= inputs.startYear ? min(inputs.inheritanceYear, inputs.endYear)
            : min(inputs.startYear + 20, inputs.endYear)
    }

    private func inheritanceYearBinding(_ inputs: ModelInputs) -> Binding<Int> {
        Binding(
            get: {
                let year = store.scenario?.inheritanceYear ?? 0
                return year >= inputs.startYear ? min(year, inputs.endYear) : defaultInheritanceYear(inputs)
            },
            set: { store.scenario?.inheritanceYear = $0 }
        )
    }

    /// Setzt beim ersten Eintragen eines Erbes auch ein gültiges Jahr.
    private func inheritanceAmountBinding(_ inputs: ModelInputs) -> Binding<Double> {
        Binding(
            get: { store.scenario?.inheritanceAmount ?? 0 },
            set: { newValue in
                guard var updated = store.scenario else { return }
                updated.inheritanceAmount = newValue
                if updated.inheritanceYear < inputs.startYear || updated.inheritanceYear > inputs.endYear {
                    updated.inheritanceYear = defaultInheritanceYear(inputs)
                }
                store.scenario = updated
            }
        )
    }

    @ViewBuilder
    private func form(scenario: Scenario, result: SimulationResult, base: SimulationResult, inputs: ModelInputs) -> some View {
        Form {
            Section {
                ScenarioSummary(result: result, base: base)
            }

            Section {
                ChartCard(model: ChartFactory.comparison(title: "Depot: dein Szenario und die Excel-Basis (heutige Kaufkraft)", [
                    (name: "Dein Szenario", color: ChartFactory.Palette.depot, dash: .solid, result: result),
                    (name: "Excel-Basis", color: "8A8A85", dash: .dashed, result: base)
                ], markers: ChartFactory.milestones(result)), subtitle: "live berechnet")
                ChartCard(model: ChartFactory.coverage(result, personA: store.personA, personB: store.personB,
                                                       title: "Womit werden die Jahresausgaben bezahlt? – dein Szenario (€ pro Jahr)"),
                          subtitle: "live berechnet", height: 320)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)

            Section("Arbeitsende & Rente") {
                Stepper(value: binding(\.workStopYear, scenario), in: inputs.startYear...(inputs.startYear + 24)) {
                    LabeledContent("Arbeitsende (beide)") {
                        Text(verbatim: "\(Fmt.year(scenario.workStopYear)) · Alter \(scenario.workStopYear - inputs.personA.birthYear)/\(scenario.workStopYear - inputs.personB.birthYear)")
                    }
                }
                Picker("Rente \(store.personA)", selection: binding(\.personA67, scenario)) {
                    Text("63 mit Abschlag").tag(false)
                    Text("67 ohne Abschlag").tag(true)
                }
                Picker("Rente \(store.personB)", selection: binding(\.personB67, scenario)) {
                    Text("63 mit Abschlag").tag(false)
                    Text("67 ohne Abschlag").tag(true)
                }
                if inputs.property.value > 0 {
                    Toggle(isOn: binding(\.sellProperty, scenario)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Immobilie bei Arbeitsende verkaufen")
                            Text(verbatim: "Erlös \(Fmt.compact(inputs.property.value)), danach Miete \(Fmt.euro(inputs.property.annualRent / 12))/Monat")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                Stepper(value: horizonBinding(inputs), in: inputs.startYear...inputs.endYear) {
                    LabeledContent("Geld soll reichen bis") {
                        Text(verbatim: "\(Fmt.year(result.horizonYear)) · Alter \(result.horizonYear - inputs.personA.birthYear)/\(result.horizonYear - inputs.personB.birthYear)")
                    }
                }
                EuroSlider(title: "Erbe (netto, heutige €)", value: inheritanceAmountBinding(inputs),
                           range: 0...1_000_000, step: 10_000)
                if scenario.inheritanceAmount > 0 {
                    Stepper(value: inheritanceYearBinding(inputs), in: inputs.startYear...inputs.endYear) {
                        LabeledContent("Erbe im Jahr", value: Fmt.year(inheritanceYearBinding(inputs).wrappedValue))
                    }
                }
                LabeledContent("Höchster Monatsbedarf bis dahin",
                               value: Fmt.euro(SustainableSpending.maxMonthlyNeed(inputs, scenario: scenario)))
            } header: {
                Text("Planungsziel & Erbe")
            } footer: {
                Text("Höchster Monatsbedarf: so viel könnt ihr im Ruhestand monatlich ausgeben (ohne PKV), wenn das Depot im Zieljahr aufgebraucht sein darf – bei gleichmäßiger Rendite.")
            }

            Section("Kapitalmarkt") {
                PercentSlider(title: "Rendite nominal p.a.", value: binding(\.nominalReturn, scenario), range: -0.02...0.12)
                PercentSlider(title: "Inflation p.a.", value: binding(\.inflation, scenario), range: 0...0.06)
                LabeledContent("Rendite real", value: Fmt.percent(scenario.realReturn, digits: 2))
            }

            Section("Bedarf & Sparen") {
                EuroSlider(title: "Bedarf im Ruhestand / Monat", value: binding(\.monthlyNeed, scenario), range: 2_000...15_000, step: 100)
                EuroSlider(title: "Bedarf Erwerbsphase / Jahr", value: binding(\.annualNeedWorkPhase, scenario), range: 30_000...180_000, step: 1_000)
                EuroSlider(title: "ETF-Sparrate / Monat", value: binding(\.etfMonthly, scenario), range: 0...6_000, step: 100)
                EuroSlider(title: "Depot heute", value: binding(\.initialCapital, scenario),
                           range: 0...max(3_000_000, inputs.initialCapital * 2), step: 10_000)
            }

            Section("Renten bei diesem Szenario") {
                ForEach(result.derived.components(inputs: inputs)) { component in
                    PensionComponentRow(component: component)
                }
            }
        }
    }
}

struct ScenarioSummary: View {
    @Environment(PlanStore.self) private var store
    let result: SimulationResult
    let base: SimulationResult

    var body: some View {
        let delta = result.endCapital - base.endCapital
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: result.isFeasible ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(result.isFeasible ? Color.green : Color.red)
                Text(verbatim: result.isFeasible ? "Plan trägt bis \(Fmt.year(result.horizonYear))" :
                        "Depot aufgebraucht \(result.depletionYear.map(Fmt.year) ?? "")")
                    .font(.headline)
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    Text("Depot am Ende (heutige €)").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: Fmt.compact(result.endCapital)).font(.title2.weight(.semibold))
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("vs. Excel-Basis").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: (delta >= 0 ? "+" : "") + Fmt.compact(delta))
                        .font(.headline)
                        .foregroundStyle(delta >= 0 ? Color.green : Color.red)
                }
            }
            if result.totalShortfall > 0 {
                Text(verbatim: "Nicht gedeckter Bedarf insgesamt: \(Fmt.compact(result.totalShortfall)) (heutige €)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
            }
            Text(verbatim: "Tiefster Stand Brückenphase: \(Fmt.compact(result.minimumBridgeCapital)) · Steuern auf Entnahmen gesamt: \(Fmt.compact(result.totalTaxPaid))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct PercentSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: Fmt.percent(value, digits: 2))
            Slider(value: $value, in: range, step: 0.0025)
        }
    }
}

struct EuroSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: Fmt.euro(value))
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) },
                                  set: { value = $0 }),
                   in: range, step: step)
        }
    }
}

struct PensionComponentRow: View {
    let component: PensionComponent

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: "\(component.person): \(component.name)").font(.subheadline)
                Spacer()
                Text(verbatim: Fmt.euro(component.monthlyNet)).font(.subheadline.monospacedDigit().weight(.semibold))
            }
            Text(verbatim: "ab \(Fmt.year(component.startYear)) · brutto \(Fmt.euro(component.monthlyGross)) · Netto-Faktor \(Fmt.percent(component.netFactor)) · Dynamik \(Fmt.percent(component.indexation)) p.a.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
