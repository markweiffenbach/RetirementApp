import RetirementCore
import SwiftUI

struct DataView: View {
    @Environment(PlanStore.self) private var store
    @State private var showImporter = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List {
                if let plan = store.plan {
                    Section("Datei") {
                        LabeledContent("Importiert am", value: Fmt.date(plan.importedAt))
                        LabeledContent("Personen", value: "\(plan.personA) & \(plan.personB)")
                        if let validation = store.validation {
                            ValidationRow(report: validation)
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label("Neue Version importieren", systemImage: "arrow.down.doc")
                        }
                        if let error = store.errorMessage {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                    }

                    if let result = store.result, let inputs = store.inputs {
                        Section("Renten-Bausteine (aktuelle Eingaben, brutto, heutige €/Monat)") {
                            ForEach(result.derived.components(inputs: inputs)) { component in
                                PensionComponentRow(component: component)
                            }
                            LabeledContent("Entgeltpunkte \(plan.personA)", value: Fmt.number(result.derived.pointsA, digits: 2))
                            LabeledContent("Entgeltpunkte \(plan.personB)", value: Fmt.number(result.derived.pointsB, digits: 2))
                            LabeledContent("Zeitwertkonto bei Arbeitsende (brutto)", value: Fmt.euro(result.derived.azkGrossTotal))
                            LabeledContent("Direktversicherung (Kapital, brutto)", value: Fmt.euro(inputs.lumpGross))
                        }
                    }

                    Section {
                        NavigationLink("Updates-Log (\(plan.updatesLog.count) Einträge)") {
                            UpdatesLogView(entries: plan.updatesLog)
                        }
                        NavigationLink("Eingaben (\(plan.inputs.count) Annahmen)") {
                            InputsView(items: plan.inputs)
                        }
                    } footer: {
                        Text("Nur zur Ansicht – so steht es in der Tabelle. Die wichtigsten Stellgrößen ändert ihr direkt im Reiter „Eingaben“; Vertragswerte und alles Übrige in der Tabelle, danach die Datei neu importieren.")
                    }
                }

                Section("Datenschutz") {
                    Label("Daten nur auf diesem Gerät, durch iOS verschlüsselt", systemImage: "lock.iphone")
                    Label("Kein Netzwerkzugriff, keine Cloud, kein Tracking", systemImage: "wifi.slash")
                    Label("Sperre mit Face ID / Gerätecode bei jedem Öffnen", systemImage: "faceid")
                    Label("Nicht im iCloud-Backup enthalten", systemImage: "icloud.slash")
                }
                .font(.subheadline)

                Section {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Alle Daten von diesem iPhone löschen", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("Daten")
            .confirmationDialog("Alle Daten löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) { store.deleteAllData() }
            } message: {
                Text("Die importierte Excel-Kopie und eure Eingaben in der App werden entfernt. Die Originaldatei bleibt unberührt.")
            }
        }
        .workbookImporter(isPresented: $showImporter)
    }
}

private struct ValidationRow: View {
    let report: ValidationReport

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: report.matches ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(report.matches ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.matches ? "Rechnung stimmt mit der Tabelle überein" : "Abweichung zur Tabelle")
                    .font(.subheadline.weight(.semibold))
                if report.comparedYears == 0 {
                    Text("Blatt „Simulation“ nicht gefunden – kein Abgleich möglich.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "Stand der Tabelle nachgerechnet: \(report.comparedYears) Jahre verglichen, größte Abweichung \(Fmt.euro(report.maxAbsoluteDeviation))\(report.worstYear.map { " (\(Fmt.year($0)))" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                    if !report.matches {
                        Text("Bitte die Tabelle neu als Excel-Datei exportieren und noch einmal importieren. Bleibt die Abweichung, hat sich der Rechenweg in der Tabelle geändert.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct UpdatesLogView: View {
    let entries: [UpdateLogEntry]
    @State private var onlyActive = true

    var body: some View {
        List {
            Toggle("Nur aktuell gültige Einträge", isOn: $onlyActive)
            ForEach(entries.filter { !onlyActive || $0.isActive }) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.parameter).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(verbatim: Fmt.number(entry.value, digits: entry.value.rounded() == entry.value ? 0 : 2))
                            .monospacedDigit()
                    }
                    Text(verbatim: "\(Fmt.date(entry.date))\(entry.isActive ? " · aktiv" : " · alt")")
                        .font(.caption)
                        .foregroundStyle(entry.isActive ? Color.green : Color.secondary)
                    if !entry.source.isEmpty {
                        Text(entry.source).font(.caption).foregroundStyle(.secondary)
                    }
                    if !entry.note.isEmpty {
                        Text(entry.note).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Updates-Log")
    }
}

struct InputsView: View {
    let items: [InputItem]
    @State private var search = ""

    private var grouped: [(String, [InputItem])] {
        let filtered = items.filter {
            search.isEmpty || $0.label.localizedCaseInsensitiveContains(search)
                || $0.category.localizedCaseInsensitiveContains(search)
        }
        var order: [String] = []
        var groups: [String: [InputItem]] = [:]
        for item in filtered {
            if groups[item.category] == nil { order.append(item.category) }
            groups[item.category, default: []].append(item)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        List {
            ForEach(grouped, id: \.0) { category, items in
                Section(category) {
                    ForEach(items) { item in
                        DisclosureGroup {
                            Text(item.hint.isEmpty ? "Kein Hinweis hinterlegt." : item.hint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } label: {
                            HStack {
                                Text(item.label).font(.subheadline)
                                Spacer()
                                Text(verbatim: format(item)).font(.subheadline.monospacedDigit())
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Annahme suchen")
        .navigationTitle("Eingaben")
    }

    private func format(_ item: InputItem) -> String {
        guard case .number(let value) = item.value else { return item.value.text }
        let unit = item.unit.trimmingCharacters(in: .whitespaces)
        if unit.hasPrefix("%") { return Fmt.percent(value, digits: 2) + (unit.count > 1 ? String(unit.dropFirst()) : "") }
        if unit == "Jahr" { return String(Int(value)) }
        if unit == "Datum" { return Fmt.date(XLSXWorkbook.date(fromSerial: value)) }
        if unit.hasPrefix("€") { return Fmt.euro(value) + (unit.count > 1 ? String(unit.dropFirst()) : "") }
        let digits = value.rounded() == value ? 0 : 4
        return Fmt.number(value, digits: digits) + (unit.isEmpty || unit == "-" ? "" : " \(unit)")
    }
}
