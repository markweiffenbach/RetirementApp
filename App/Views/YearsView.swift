import RetirementCore
import SwiftUI

struct YearsView: View {
    @Environment(PlanStore.self) private var store
    @State private var useScenario = true

    var body: some View {
        NavigationStack {
            List {
                if store.hasChanges {
                    Section {
                        Picker("Grundlage", selection: $useScenario) {
                            Text("Mit Änderungen").tag(true)
                            Text("Laut Datei").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                if let table = (useScenario && store.hasChanges ? store.current : store.base)?.years {
                    let workStop = (useScenario ? store.current : store.base)?.metrics.workStopYear
                    ForEach(table.rows) { row in
                        NavigationLink {
                            YearDetailView(table: table, row: row)
                        } label: {
                            YearRowView(table: table, row: row, workStop: workStop)
                        }
                    }
                } else {
                    Text("Das Blatt „Simulation“ wurde nicht gefunden.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Jahr für Jahr")
        }
    }
}

private struct YearRowView: View {
    let table: YearTable
    let row: YearTable.Row
    let workStop: Int?

    var body: some View {
        let ages = table.headers.enumerated()
            .filter { $0.element.lowercased().hasPrefix("alter ") }
            .compactMap { row.cells[$0.offset].number.map { String(Int($0)) } }
        let depot = table.realDepotColumn.flatMap { row.cells[$0].number }
        let withdrawal = table.withdrawalColumn.flatMap { row.cells[$0].number } ?? 0
        let contribution = table.contributionColumn.flatMap { row.cells[$0].number } ?? 0
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: String(row.year)).font(.headline.monospacedDigit())
                Text(verbatim: (ages.isEmpty ? "" : "Alter " + ages.joined(separator: " / "))
                        + (row.year == workStop ? " · Arbeitsende" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: Fmt.compact(depot ?? 0))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle((depot ?? 0) <= 0 ? Color.red : Color.primary)
                if withdrawal > 0 {
                    Text(verbatim: "Entnahme \(Fmt.compact(withdrawal))").font(.caption).foregroundStyle(.orange)
                } else if contribution > 0 {
                    Text(verbatim: "Sparen \(Fmt.compact(contribution))").font(.caption).foregroundStyle(.green)
                }
            }
        }
    }
}

struct YearDetailView: View {
    let table: YearTable
    let row: YearTable.Row
    @State private var search = ""

    var body: some View {
        List {
            Section {
                ForEach(Array(table.headers.enumerated()), id: \.offset) { index, header in
                    if index < row.cells.count, !header.isEmpty, header.lowercased() != "jahr",
                       search.isEmpty || header.localizedCaseInsensitiveContains(search) {
                        LabeledContent {
                            Text(verbatim: row.cells[index].text.isEmpty ? "–" : row.cells[index].text)
                                .monospacedDigit()
                        } label: {
                            Text(header).font(.subheadline)
                        }
                    }
                }
            } footer: {
                Text("Alle Spalten des Blatts „\(table.sheetName)“ für dieses Jahr. Beträge wie in der Datei (in der Regel heutige €).")
            }
        }
        .searchable(text: $search, prompt: "Spalte suchen")
        .navigationTitle(String(row.year))
    }
}
