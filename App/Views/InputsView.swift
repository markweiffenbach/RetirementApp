import RetirementCore
import SwiftUI

struct InputsView: View {
    @Environment(PlanStore.self) private var store
    @State private var showSave = false
    @State private var scenarioName = ""
    @State private var search = ""

    var body: some View {
        NavigationStack {
            Group {
                if let document = store.document, let base = store.base {
                    content(document: document, base: base)
                } else {
                    ContentUnavailableView("Keine Daten", systemImage: "tray")
                }
            }
            .navigationTitle("Eingaben")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Zurücksetzen") { store.resetAll() }
                        .disabled(!store.hasChanges)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        scenarioName = ""
                        showSave = true
                    } label: {
                        Label("Speichern", systemImage: "square.and.arrow.down")
                    }
                    .disabled(!store.hasChanges)
                }
            }
            .alert("Szenario speichern", isPresented: $showSave) {
                TextField("Name", text: $scenarioName)
                Button("Speichern") { store.saveCurrentScenario(named: scenarioName) }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Gespeicherte Stände findet ihr unter „Analysen“ und könnt sie dort wieder laden.")
            }
        }
    }

    private struct InputSection: Identifiable {
        let name: String
        let items: [InputItem]
        var id: String { name }
    }

    /// Erster Abschnitt des Blatts „Eingaben“ (z. B. „Zentrale Stellgrößen“): mit Reglern.
    private var centralSection: String? { store.document?.inputs.first?.section }

    private var sections: [InputSection] {
        guard let inputs = store.document?.inputs else { return [] }
        let filtered = inputs.filter {
            search.isEmpty || $0.label.localizedCaseInsensitiveContains(search)
                || $0.section.localizedCaseInsensitiveContains(search) || $0.hint.localizedCaseInsensitiveContains(search)
        }
        var order: [String] = []
        var groups: [String: [InputItem]] = [:]
        for item in filtered {
            if groups[item.section] == nil { order.append(item.section) }
            groups[item.section, default: []].append(item)
        }
        return order.map { InputSection(name: $0, items: groups[$0] ?? []) }
    }

    @ViewBuilder
    private func content(document: PlanDocument, base: PlanSnapshot) -> some View {
        let current = store.current ?? base
        List {
            if search.isEmpty {
                Section {
                    ScenarioSummary(base: base.metrics, current: current.metrics)
                }

                if store.hasChanges {
                    Section("Geändert") {
                        ForEach(store.changedItems) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.label).font(.subheadline)
                                    Text(verbatim: "Datei: \(InputFormat.text(item.original, item)) → \(InputFormat.text(store.value(of: item), item))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    store.reset(item)
                                } label: {
                                    Image(systemName: "arrow.uturn.backward.circle")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Zurücksetzen")
                            }
                        }
                    }
                }
            }

            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index == 0 || !search.isEmpty {
                    Section(section.name) {
                        ForEach(section.items) { item in
                            if section.name == centralSection && item.isEditable {
                                CentralInputRow(item: item)
                            } else {
                                InputRow(item: item)
                            }
                        }
                    }
                } else {
                    Section {
                        DisclosureGroup {
                            ForEach(section.items) { item in InputRow(item: item) }
                        } label: {
                            HStack {
                                Text(section.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                let changed = section.items.filter { store.isChanged($0) }.count
                                if changed > 0 {
                                    Text(verbatim: "\(changed) geändert")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Eingabe suchen")
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Vergleich der wichtigsten Kennzahlen: Datei ↔ mit Änderungen.
struct ScenarioSummary: View {
    @Environment(PlanStore.self) private var store
    let base: PlanMetrics
    let current: PlanMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: current.reachesTarget ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(current.reachesTarget ? Color.green : Color.red)
                Text(verbatim: headline).font(.headline)
                Spacer()
                if store.isCalculating { ProgressView() }
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    Text(verbatim: "Depot im Zieljahr \(current.targetYear.map(String.init) ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: Fmt.compact(current.depotAtTarget ?? 0)).font(.title2.weight(.semibold))
                }
                Spacer()
                if store.hasChanges {
                    let delta = (current.depotAtTarget ?? 0) - (base.depotAtTarget ?? 0)
                    VStack(alignment: .trailing) {
                        Text("vs. Datei").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: (delta >= 0 ? "+" : "") + Fmt.compact(delta))
                            .font(.headline)
                            .foregroundStyle(delta >= 0 ? Color.green : Color.red)
                    }
                }
            }
            Text(verbatim: "Niedrigster Stand ab Arbeitsende: \(Fmt.compact(current.minimumAfterWorkStop ?? 0)) · Depot \(current.endYear.map(String.init) ?? ""): \(Fmt.compact(current.depotAtEnd ?? 0))")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !store.hasChanges {
                Text("Ändere unten eine Eingabe – alles wird sofort mit denselben Formeln wie in deiner Datei neu berechnet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var headline: String {
        if current.reachesTarget { return "Reicht bis zum Zieljahr" }
        if let year = current.depletionYear { return "Depot leer ab \(year)" }
        return "Reicht nicht bis zum Zieljahr"
    }
}

/// Dashboard mit den geänderten Eingaben; Kacheln zeigen zusätzlich den Wert laut Datei.
struct ScenarioDashboardView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        ScrollView {
            if let current = store.current, let base = store.base {
                VStack(alignment: .leading, spacing: 16) {
                    if store.isCalculating {
                        ProgressView("Rechnet …").frame(maxWidth: .infinity)
                    }
                    ReportView(blocks: current.dashboard, comparison: base.dashboard.tileValues,
                               subtitle: "mit deinen Änderungen")
                }
                .padding()
            }
        }
        .navigationTitle("Mit Änderungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Eingabezeile

enum InputFormat {
    static func text(_ value: Value, _ item: InputItem) -> String {
        switch item.control {
        case .percent:
            return value.number.map { Fmt.percent($0, digits: 2) } ?? value.displayText
        case .year:
            return value.number.map { String(Int($0)) } ?? value.displayText
        case .date:
            return value.number.map { NumberFormat.format($0, code: "dd.mm.yyyy") } ?? value.displayText
        case .amount(let unit, _, _), .number(let unit, _, _):
            guard let number = value.number else { return value.displayText }
            let digits = number.rounded() == number ? 0 : (abs(number) < 10 ? 4 : 2)
            let formatted = Fmt.number(number, digits: digits)
            return unit.isEmpty || unit == "-" ? formatted : "\(formatted) \(unit)"
        default:
            return value.displayText
        }
    }
}

/// Zentrale Stellgröße mit Schieberegler bzw. Stepper (Optik wie zuvor in der Übersicht).
struct CentralInputRow: View {
    @Environment(PlanStore.self) private var store
    let item: InputItem
    @State private var showHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            QuickInputRow(item: item)
            if !item.hint.isEmpty {
                Button {
                    withAnimation { showHint.toggle() }
                } label: {
                    Label(showHint ? "Hinweis ausblenden" : "Hinweis", systemImage: "info.circle")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                if showHint {
                    Text(item.hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(store.isChanged(item) ? Color.orange.opacity(0.12) : nil)
        .swipeActions {
            if store.isChanged(item) {
                Button("Zurück") { store.reset(item) }.tint(.orange)
            }
        }
    }
}

struct InputRow: View {
    @Environment(PlanStore.self) private var store
    let item: InputItem
    @State private var showHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            editor
            if showHint && !item.hint.isEmpty {
                Text(item.hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .listRowBackground(store.isChanged(item) ? Color.orange.opacity(0.12) : nil)
        .swipeActions {
            if store.isChanged(item) {
                Button("Zurück") { store.reset(item) }.tint(.orange)
            }
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            Text(item.label).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if !item.hint.isEmpty {
                Button {
                    withAnimation { showHint.toggle() }
                } label: {
                    Image(systemName: "info.circle").font(.caption)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Hinweis")
            }
        }
    }

    private var numberBinding: Binding<Double> {
        Binding(
            get: { store.value(of: item).number ?? 0 },
            set: { store.setValue(.number($0), for: item) }
        )
    }

    @ViewBuilder
    private var editor: some View {
        switch item.control {
        case .choice(let options):
            VStack(alignment: .leading, spacing: 4) {
                label
                Picker("Auswahl", selection: Binding(
                    get: { store.value(of: item).displayText },
                    set: { choice in
                        if choice == "WAHR" || choice == "FALSCH" {
                            store.setValue(.bool(choice == "WAHR"), for: item)
                        } else {
                            store.setValue(.string(choice), for: item)
                        }
                    }
                )) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        case .percent(let minimum, let maximum):
            VStack(alignment: .leading, spacing: 4) {
                label
                HStack {
                    TextField("Wert", value: Binding(
                        get: { (numberBinding.wrappedValue * 100 * 1_000).rounded() / 1_000 },
                        set: { numberBinding.wrappedValue = $0 / 100 }
                    ), format: .number.precision(.fractionLength(0...3)).locale(Fmt.locale))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 110)
                    Text("%")
                    Spacer()
                    Stepper("", value: numberBinding,
                            in: (minimum ?? -1)...(maximum ?? 10), step: 0.0025)
                        .labelsHidden()
                }
            }
        case .year(let minimum, let maximum):
            Stepper(value: Binding(
                get: { Int(store.value(of: item).number ?? 0) },
                set: { store.setValue(.number(Double($0)), for: item) }
            ), in: Int(minimum ?? 1900)...Int(maximum ?? 2200)) {
                HStack {
                    label
                    Spacer()
                    Text(verbatim: InputFormat.text(store.value(of: item), item))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                }
            }
        case .date:
            DatePicker(selection: Binding(
                get: { SerialDate.date(fromSerial: store.value(of: item).number ?? 0) },
                set: { date in
                    let parts = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: date)
                    store.setValue(.number(SerialDate.serial(year: parts.year ?? 2000, month: parts.month ?? 1,
                                                             day: parts.day ?? 1)), for: item)
                }
            ), displayedComponents: .date) {
                label
            }
            .environment(\.locale, Fmt.locale)
            .environment(\.timeZone, TimeZone(identifier: "UTC")!)
        case .amount(let unit, _, _), .number(let unit, _, _):
            VStack(alignment: .leading, spacing: 4) {
                label
                HStack {
                    TextField("Wert", value: numberBinding,
                              format: .number.precision(.fractionLength(0...4)).locale(Fmt.locale))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                    if !unit.isEmpty && unit != "-" {
                        Text(unit).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case .text:
            VStack(alignment: .leading, spacing: 4) {
                label
                TextField("Text", text: Binding(
                    get: { store.value(of: item).displayText },
                    set: { store.setValue(.string($0), for: item) }
                ))
            }
        case .fixed:
            HStack {
                Text(item.label).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text(verbatim: InputFormat.text(item.original, item))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
            }
            .accessibilityLabel("\(item.label): \(InputFormat.text(item.original, item)), fest")
        case .computed:
            VStack(alignment: .leading, spacing: 4) {
                label
                Text(verbatim: "wird berechnet: \(store.current?.inputValues[item.key]?.displayText ?? item.original.displayText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
