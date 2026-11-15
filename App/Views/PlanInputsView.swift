import RetirementCore
import SwiftUI

/// Alle Stellgrößen des Plans an einer Stelle. Die Startwerte kommen aus der Excel-Datei; jede Änderung
/// rechnet Übersicht, Diagramme, Jahre und Analysen sofort neu und bleibt gespeichert.
struct PlanInputsView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        NavigationStack {
            Group {
                if let scenario = store.scenario, let result = store.result, let inputs = store.inputs {
                    form(scenario: scenario, result: result, inputs: inputs)
                } else {
                    ContentUnavailableView("Keine Daten", systemImage: "tray")
                }
            }
            .navigationTitle("Eingaben")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Excel-Stand") { store.resetToWorkbook() }
                        .disabled(!store.isModified)
                }
            }
        }
    }

    // MARK: - Bindings

    private func binding<T>(_ keyPath: WritableKeyPath<Scenario, T>, _ fallback: Scenario) -> Binding<T> {
        Binding(
            get: { store.scenario?[keyPath: keyPath] ?? fallback[keyPath: keyPath] },
            set: { store.scenario?[keyPath: keyPath] = $0 }
        )
    }

    private func clamp(_ year: Int, _ inputs: ModelInputs) -> Int {
        min(max(year, inputs.startYear), inputs.endYear)
    }

    /// Planungshorizont; 0 bedeutet „bis zum Modellende“.
    private func horizonBinding(_ inputs: ModelInputs) -> Binding<Int> {
        Binding(
            get: {
                let year = store.scenario?.horizonYear ?? 0
                return year > 0 ? clamp(year, inputs) : inputs.endYear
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

    /// Schaltet das Erbe ein oder aus. Beim Einschalten gilt der in Excel hinterlegte Betrag.
    private func inheritanceToggle(_ inputs: ModelInputs) -> Binding<Bool> {
        Binding(
            get: { (store.scenario?.inheritanceAmount ?? 0) > 0 },
            set: { isOn in
                guard var updated = store.scenario else { return }
                updated.inheritanceAmount = isOn ? (inputs.inheritancePlanned > 0 ? inputs.inheritancePlanned : 100_000) : 0
                if updated.inheritanceYear < inputs.startYear || updated.inheritanceYear > inputs.endYear {
                    updated.inheritanceYear = defaultInheritanceYear(inputs)
                }
                store.scenario = updated
            }
        )
    }

    /// Schaltet den Immobilienverkauf ein oder aus und sorgt für ein gültiges Verkaufsjahr.
    private func sellPropertyBinding(_ inputs: ModelInputs) -> Binding<Bool> {
        Binding(
            get: { store.scenario?.sellProperty ?? false },
            set: { isOn in
                guard var updated = store.scenario else { return }
                updated.sellProperty = isOn
                if updated.propertySaleYear < inputs.startYear || updated.propertySaleYear > inputs.endYear {
                    updated.propertySaleYear = clamp(updated.workStopYear, inputs)
                }
                store.scenario = updated
            }
        )
    }

    private func saleYearBinding(_ inputs: ModelInputs) -> Binding<Int> {
        Binding(
            get: { clamp(store.scenario?.propertySaleYear ?? inputs.startYear, inputs) },
            set: { store.scenario?.propertySaleYear = $0 }
        )
    }

    // MARK: - Formular

    @ViewBuilder
    private func form(scenario: Scenario, result: SimulationResult, inputs: ModelInputs) -> some View {
        Form {
            Section {
                PlanSummary(result: result, isModified: store.isModified)
            }

            Section {
                ChartCard(model: ChartFactory.capital(result), subtitle: "live berechnet")
                ChartCard(model: ChartFactory.coverage(result, personA: store.personA, personB: store.personB),
                          subtitle: "live berechnet", height: 320)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)

            Section {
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
            } header: {
                Text("Arbeitsende & Rente")
            } footer: {
                if !result.derived.azkReleaseAllowed {
                    Text(verbatim: "Das Arbeitsende liegt vor dem Freistellungsalter des Zeitwertkontos (\(Int(inputs.azkReleaseMinAge.rounded())) Jahre, also \(Fmt.year(inputs.personA.birthYear + Int(inputs.azkReleaseMinAge.rounded(.up))))). Das Guthaben wird deshalb im Jahr davor auf einmal ausgezahlt und versteuert.")
                }
            }

            Section {
                EuroSlider(title: "Bedarf ab Arbeitsende / Monat", value: binding(\.monthlyNeed, scenario),
                           range: 2_000...15_000, step: 100)
                EuroSlider(title: "Sparrate bis Arbeitsende / Monat", value: binding(\.etfMonthly, scenario),
                           range: 0...max(6_000, inputs.etfMonthly * 2), step: 100)
                LabeledContent("Bedarf bis Arbeitsende / Monat",
                               value: Fmt.euro(result.derived.annualNeedWorkPhase / 12))
                EuroSlider(title: "Depot heute", value: binding(\.initialCapital, scenario),
                           range: 0...max(3_000_000, inputs.initialCapital * 2), step: 10_000)
            } header: {
                Text("Bedarf & Sparen")
            } footer: {
                Text("Bedarf ab Arbeitsende: heutige €, ohne Krankenversicherung – die rechnet die App zusätzlich. Bis zum Arbeitsende gilt als Bedarf, was vom Netto-Gehalt nach der Sparrate übrig bleibt.")
            }

            Section("Kapitalmarkt") {
                PercentSlider(title: "Rendite nominal p.a.", value: binding(\.nominalReturn, scenario), range: -0.02...0.12)
                PercentSlider(title: "Inflation p.a.", value: binding(\.inflation, scenario), range: 0...0.06)
                LabeledContent("Rendite real", value: Fmt.percent(scenario.realReturn, digits: 2))
            }

            Section {
                Toggle("Immobilie verkaufen", isOn: sellPropertyBinding(inputs))
                if scenario.sellProperty {
                    Stepper(value: saleYearBinding(inputs), in: inputs.startYear...inputs.endYear) {
                        LabeledContent("Verkauf im Jahr") {
                            Text(verbatim: "\(Fmt.year(saleYearBinding(inputs).wrappedValue)) · Alter \(saleYearBinding(inputs).wrappedValue - inputs.personA.birthYear)/\(saleYearBinding(inputs).wrappedValue - inputs.personB.birthYear)")
                        }
                    }
                    EuroSlider(title: "Verkaufspreis", value: binding(\.propertyPrice, scenario),
                               range: 0...max(2_000_000, inputs.property.value * 2), step: 10_000)
                    Picker("Preis gilt als", selection: binding(\.propertyPriceIsNominal, scenario)) {
                        Text("heutige Kaufkraft").tag(false)
                        Text("Euro im Verkaufsjahr").tag(true)
                    }
                    EuroSlider(title: "Miete danach / Monat", value: binding(\.propertyMonthlyRent, scenario),
                               range: 0...max(6_000, inputs.property.monthlyRent * 2), step: 50)
                    EuroSlider(title: "Wegfallende Eigentümerkosten / Monat",
                               value: binding(\.propertyMonthlyOwnerCosts, scenario),
                               range: 0...max(3_000, inputs.property.monthlyOwnerCosts * 2), step: 50)
                    LabeledContent("Erlös in heutiger Kaufkraft", value: Fmt.euro(result.derived.propertyProceeds))
                }
            } header: {
                Text("Immobilie")
            } footer: {
                Text("Der Erlös fließt im Verkaufsjahr ins Depot. Ab dann zählt die Miete abzüglich der wegfallenden Eigentümerkosten als zusätzliche Ausgabe (heutige €).")
            }

            Section {
                Stepper(value: horizonBinding(inputs), in: inputs.startYear...inputs.endYear) {
                    LabeledContent("Geld soll reichen bis") {
                        Text(verbatim: "\(Fmt.year(result.horizonYear)) · Alter \(result.horizonYear - inputs.personA.birthYear)/\(result.horizonYear - inputs.personB.birthYear)")
                    }
                }
                Toggle("Erbe berücksichtigen", isOn: inheritanceToggle(inputs))
                if scenario.inheritanceAmount > 0 {
                    EuroSlider(title: "Erbe (netto, heutige €)", value: binding(\.inheritanceAmount, scenario),
                               range: 10_000...1_000_000, step: 10_000)
                    Stepper(value: inheritanceYearBinding(inputs), in: inputs.startYear...inputs.endYear) {
                        LabeledContent("Erbe im Jahr", value: Fmt.year(inheritanceYearBinding(inputs).wrappedValue))
                    }
                }
                LabeledContent("Höchster Monatsbedarf bis dahin", value: Fmt.euro(store.maxMonthlyNeed))
            } header: {
                Text("Planungsziel & Erbe")
            } footer: {
                Text("Höchster Monatsbedarf: So viel könnt ihr ab dem Arbeitsende monatlich ausgeben (ohne PKV), wenn das Depot im Zieljahr aufgebraucht sein darf – bei gleichmäßiger Rendite.")
            }

            Section {
                ForEach(result.derived.components(inputs: inputs)) { component in
                    PensionComponentRow(component: component)
                }
            } header: {
                Text("Renten bei diesen Eingaben")
            } footer: {
                Text("Monatswerte brutto in heutigen €. Die Steuer rechnet die App je Jahr nach dem Einkommensteuertarif auf alle Einkünfte zusammen. Vertragswerte und Auszahlungsformen ändert ihr in der Tabelle und importiert sie neu.")
            }
        }
    }
}

/// Kurzfassung des Ergebnisses für die aktuellen Eingaben.
struct PlanSummary: View {
    let result: SimulationResult
    let isModified: Bool

    var body: some View {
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
                    Text(verbatim: "Depot im Zieljahr \(Fmt.year(result.horizonYear))").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: Fmt.compact(result.capitalAtHorizon)).font(.title2.weight(.semibold))
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("Niedrigster Stand ab Arbeitsende").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: Fmt.compact(result.minimumCapitalAfterWorkStop)).font(.headline)
                }
            }
            if result.totalShortfall > 0 {
                Text(verbatim: "Nicht gedeckte Ausgaben insgesamt: \(Fmt.compact(result.totalShortfall)) (heutige €)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
            }
            Text(verbatim: "Steuern über alle Jahre: \(Fmt.compact(result.totalIncomeTax)) Einkommensteuer auf Zeitwertkonto, Renten und Kapital · \(Fmt.compact(result.totalTaxPaid)) Abgeltungsteuer auf Depotentnahmen (heutige €)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(isModified ? "Eingaben weichen vom Excel-Stand ab – oben rechts zurücksetzen."
                            : "Eingaben entsprechen dem Stand der Excel-Datei.")
                .font(.caption)
                .foregroundStyle(isModified ? Color.orange : Color.secondary)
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
                Text(verbatim: Fmt.euro(component.monthlyGross)).font(.subheadline.monospacedDigit().weight(.semibold))
            }
            Text(verbatim: "ab \(Fmt.year(component.startYear)) · zu versteuern \(Fmt.percent(component.taxableShare, digits: 0)) · Rentenanpassung \(Fmt.percent(component.indexation)) p.a.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
