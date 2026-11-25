import RetirementCore
import SwiftUI

struct DataView: View {
    @Environment(PlanStore.self) private var store
    @State private var showImporter = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List {
                if let document = store.document {
                    Section("Datei") {
                        LabeledContent("Importiert am", value: Fmt.date(document.workbook.importedAt))
                        LabeledContent("Tabellenblätter", value: "\(document.workbook.sheets.count)")
                        LabeledContent("Eingaben", value: "\(document.inputs.filter(\.isEditable).count)")
                        if let consistency = store.consistency {
                            NavigationLink {
                                ConsistencyView(report: consistency)
                            } label: {
                                ConsistencyRow(report: consistency)
                            }
                        } else {
                            HStack {
                                ProgressView()
                                Text("Abgleich mit der Datei läuft …").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label("Neue Version importieren", systemImage: "arrow.down.doc")
                        }
                        if store.isLoading {
                            ProgressView("Datei wird gelesen …")
                        }
                        if let error = store.errorMessage {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                    }

                    Section {
                        NavigationLink("Updates-Log (\(store.logEntries.count) Einträge)") {
                            UpdatesLogView(entries: store.logEntries)
                        }
                        if !store.guide.isEmpty {
                            NavigationLink("Anleitung") {
                                TextSheetView(title: "Anleitung", paragraphs: store.guide)
                            }
                        }
                        if !store.changeLog.isEmpty {
                            NavigationLink("Change-Log") {
                                TextSheetView(title: "Change-Log", paragraphs: store.changeLog)
                            }
                        }
                    } footer: {
                        Text("Die App rechnet mit den Formeln deiner Datei. Dauerhafte Änderungen bitte in Google Sheets bzw. Excel vornehmen und die Datei neu importieren – Änderungen unter „Was wäre wenn“ bleiben dabei erhalten.")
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
                Text("Die importierte Kopie und gespeicherte Szenarien werden entfernt. Die Originaldatei bleibt unberührt.")
            }
        }
        .workbookImporter(isPresented: $showImporter)
    }
}

private struct ConsistencyRow: View {
    let report: ConsistencyReport

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: report.matches ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(report.matches ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.matches ? "App rechnet genau wie die Datei" : "Abweichungen zur Datei")
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: report.matches
                     ? "Alle \(report.checkedCells.formatted(.number.locale(Fmt.locale))) Formeln nachgerechnet – identisch."
                     : "\(report.mismatches.count) von \(report.checkedCells.formatted(.number.locale(Fmt.locale))) Formeln weichen ab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ConsistencyView: View {
    let report: ConsistencyReport

    var body: some View {
        List {
            Section {
                Text(verbatim: report.summary)
                Text("Die App liest alle Formeln aus der Datei und rechnet sie selbst nach. Hier wird jedes Ergebnis mit dem Wert verglichen, den Google Sheets bzw. Excel in der Datei gespeichert hat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !report.mismatches.isEmpty {
                Section {
                    ForEach(report.mismatches.prefix(200), id: \.self) { mismatch in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: "\(mismatch.sheetName)!\(mismatch.address)").font(.subheadline.weight(.semibold))
                            Text(verbatim: "App: \(mismatch.appText) · Datei: \(mismatch.fileText)").font(.caption)
                            Text(verbatim: mismatch.formula).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                    }
                } header: {
                    Text("Abweichungen")
                } footer: {
                    Text("Meist hilft es, die Datei in Google Sheets bzw. Excel einmal neu berechnen zu lassen und erneut zu exportieren. Bleiben Abweichungen, nutzt die Datei vermutlich eine Funktion, die die App noch nicht kennt.")
                }
            }
        }
        .navigationTitle("Abgleich")
    }
}

struct UpdatesLogView: View {
    let entries: [LogEntry]
    @State private var onlyActive = true

    var body: some View {
        List {
            Toggle("Nur aktuell gültige Einträge", isOn: $onlyActive)
            ForEach(entries.filter { !onlyActive || $0.isActive }) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.parameter).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(verbatim: entry.value).monospacedDigit()
                    }
                    Text(verbatim: "\(entry.date)\(entry.isActive ? " · aktiv" : "")")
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

struct TextSheetView: View {
    let title: String
    let paragraphs: [TextParagraph]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(paragraphs) { paragraph in
                    if paragraph.isTitle {
                        Text(verbatim: paragraph.body).font(.title3.bold())
                    } else if let heading = paragraph.heading {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: heading).font(.headline)
                            Text(verbatim: paragraph.body).font(.subheadline)
                        }
                    } else {
                        Text(verbatim: paragraph.body).font(.subheadline)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .textSelection(.enabled)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
