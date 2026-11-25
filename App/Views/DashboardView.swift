import RetirementCore
import SwiftUI

struct DashboardView: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        NavigationStack {
            ScrollView {
                if let current = store.current, let base = store.base {
                    VStack(alignment: .leading, spacing: 16) {
                        StatusBanner(metrics: current.metrics)
                        if store.hasChanges {
                            ChangesBanner()
                        }
                        // Zeitstrahl vor den Hinweisen am Ende des Dashboards
                        let split = current.dashboard.firstIndex { block in
                            if case .section(let title) = block { return title.uppercased().contains("HINWEIS") }
                            return false
                        } ?? current.dashboard.count
                        let comparison = store.hasChanges ? base.dashboard.tileValues : [:]
                        ReportView(blocks: Array(current.dashboard[..<split]), comparison: comparison,
                                   subtitle: chartSubtitle)
                        if !current.timeline.isEmpty {
                            TimelineCard(events: current.timeline)
                        }
                        ReportView(blocks: Array(current.dashboard[split...]), comparison: comparison,
                                   subtitle: chartSubtitle)
                    }
                    .padding()
                } else if store.isLoading {
                    ProgressView("Datei wird gelesen und berechnet …")
                        .padding(.top, 80)
                }
            }
            .navigationTitle("Übersicht")
        }
    }

    private var chartSubtitle: String {
        store.hasChanges ? "mit deinen Eingaben" : "berechnet aus deiner Datei · Stand \(Fmt.date(store.importedAt ?? Date()))"
    }
}

/// Zeitstrahl: Arbeitsende, Rentenbeginne, Einmalzahlungen, Zieljahr.
struct TimelineCard: View {
    let events: [TimelineEvent]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Zeitstrahl").font(.title3.bold())
            ForEach(events) { event in
                HStack(alignment: .center, spacing: 12) {
                    Text(verbatim: String(event.year))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .frame(width: 48, alignment: .leading)
                    Image(systemName: icon(event.kind))
                        .foregroundStyle(event.kind == .depleted ? Color.red : Color.accentColor)
                        .frame(width: 24)
                    Text(verbatim: event.title)
                        .font(.subheadline)
                        .foregroundStyle(event.kind == .depleted ? Color.red : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func icon(_ kind: TimelineEvent.Kind) -> String {
        switch kind {
        case .workStop: return "briefcase"
        case .pension: return "person.fill"
        case .workAccount: return "clock.arrow.circlepath"
        case .capital: return "building.columns"
        case .inheritance: return "gift"
        case .property: return "house"
        case .target: return "target"
        case .depleted: return "exclamationmark.triangle.fill"
        }
    }
}

/// Hinweis: Eingaben weichen von der Datei ab – mit Rechenanzeige und „Zurücksetzen“.
struct ChangesBanner: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if store.isCalculating {
                ProgressView()
            } else {
                Image(systemName: "slider.horizontal.3").foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: store.changedItems.count == 1 ? "1 Eingabe geändert"
                                                             : "\(store.changedItems.count) Eingaben geändert")
                    .font(.subheadline.weight(.semibold))
                Text(store.isCalculating ? "Rechnet neu …" : "„Datei:“ zeigt den Wert ohne deine Änderungen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Zurücksetzen") { store.resetAll() }
                .font(.caption)
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Ampel: Reicht das Depot bis zum Zieljahr?
struct StatusBanner: View {
    let metrics: PlanMetrics

    var body: some View {
        let ok = metrics.reachesTarget
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(ok ? Color.green : Color.red)
            VStack(alignment: .leading, spacing: 4) {
                Text(ok ? "Der Plan trägt" : "Achtung: Das Geld reicht nicht")
                    .font(.headline)
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background((ok ? Color.green : Color.red).opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }

    private var detail: String {
        let target = metrics.targetYear.map(String.init) ?? "–"
        if metrics.reachesTarget {
            var text = "Das Depot reicht bis zum Zieljahr \(target)"
            if let depot = metrics.depotAtTarget { text += " – dann noch \(Fmt.compact(depot)) (heutige €)" }
            return text + "."
        }
        if let year = metrics.depletionYear {
            return "Das Depot ist ab \(year) leer – vor dem Zieljahr \(target)."
        }
        return "Das Depot wird vor dem Zieljahr \(target) aufgebraucht."
    }
}

/// Stellt die Blöcke eines Berichtsblatts dar (Dashboard, Monte Carlo …). Mit `comparison`
/// zeigen Kacheln zusätzlich den Wert aus der Datei, wenn er sich unterscheidet.
struct ReportView: View {
    let blocks: [ReportBlock]
    var comparison: [CellKey: DisplayValue] = [:]
    var subtitle: String?
    var showTitle = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: ReportBlock) -> some View {
        switch block {
        case .title(let text):
            if showTitle {
                Text(verbatim: text).font(.title3.bold())
            }
        case .section(let text):
            Text(verbatim: text)
                .font(.headline)
                .padding(.top, 10)
        case .tiles(let tiles):
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(tiles) { tile in
                    ReportTileView(tile: tile, previous: tile.value.key.flatMap { comparison[$0] })
                }
            }
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("▸").foregroundStyle(.tint)
                Text(verbatim: text).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .text(let text):
            Text(verbatim: text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .table(let header, let rows):
            ReportTableView(header: header, rows: rows)
        case .chart(let chart):
            ChartCard(model: chart, subtitle: subtitle,
                      height: chart.hasBars && chart.categories.count > 12 ? 320 : 260)
        }
    }
}

/// Mapping Zelle → angezeigter Wert aller Kacheln (für Vergleiche „vorher/nachher“).
extension Array where Element == ReportBlock {
    var tileValues: [CellKey: DisplayValue] {
        var result: [CellKey: DisplayValue] = [:]
        for block in self {
            if case .tiles(let tiles) = block {
                for tile in tiles { if let key = tile.value.key { result[key] = tile.value } }
            }
        }
        return result
    }

    var charts: [ChartModel] {
        compactMap { block in
            if case .chart(let chart) = block { return chart }
            return nil
        }
    }
}

struct ReportTileView: View {
    let tile: ReportTile
    var previous: DisplayValue?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: tile.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: tile.value.text)
                .font(.title3.weight(.semibold))
                .foregroundStyle(valueColor)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let previous, previous.text != tile.value.text {
                Text(verbatim: "Datei: \(previous.text)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(deltaColor(previous))
            }
            if !tile.detail.isEmpty {
                Text(verbatim: tile.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private var valueColor: Color {
        let text = tile.value.text
        if text.contains("✓") { return .green }
        if text.contains("✗") { return .red }
        return .primary
    }

    private func deltaColor(_ previous: DisplayValue) -> Color {
        guard let now = tile.value.number, let before = previous.number else { return .orange }
        return now >= before ? .green : .red
    }
}

/// Tabelle eines Berichtsblatts: kurze Kennzahl-Tabellen als Liste, lange Tabellen zum Aufklappen.
struct ReportTableView: View {
    let header: [String]
    let rows: [[DisplayValue]]
    @State private var expanded = false

    var body: some View {
        if header.count <= 3 && rows.count <= 20 {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: row.first?.text ?? "").font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if row.count > 1 {
                                Text(verbatim: row[1].text)
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        if row.count > 2, !row[2].text.isEmpty {
                            Text(verbatim: row[2].text)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Divider()
                }
            }
            .padding(12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        } else {
            DisclosureGroup(isExpanded: $expanded) {
                ScrollView(.horizontal) {
                    Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow {
                            ForEach(Array(header.enumerated()), id: \.offset) { _, title in
                                Text(verbatim: title).font(.caption2.weight(.semibold)).frame(maxWidth: 110)
                            }
                        }
                        Divider()
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            GridRow {
                                ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                    Text(verbatim: cell.text).font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            } label: {
                Text(verbatim: "Tabelle (\(rows.count) Zeilen)").font(.subheadline)
            }
            .padding(12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
