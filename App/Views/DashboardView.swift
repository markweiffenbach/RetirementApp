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
                        QuickInputsCard()
                        PlanChartsSection(current: current, base: base, hasChanges: store.hasChanges)
                        // Blatt „Dashboard“: Kacheln und Texte; seine Diagramme stehen aufklappbar darunter
                        let split = current.dashboard.firstIndex { block in
                            if case .section(let title) = block { return title.uppercased().contains("HINWEIS") }
                            return false
                        } ?? current.dashboard.count
                        let comparison = store.hasChanges ? base.dashboard.tileValues : [:]
                        let blocks = store.hasChanges ? current.dashboard.addingFileLines(from: base.dashboard)
                                                      : current.dashboard
                        let replaceCharts = !current.charts.fan.isEmpty || !current.charts.income.isEmpty
                        ReportView(blocks: Array(blocks[..<split]).withoutCharts(replaceCharts), comparison: comparison,
                                   subtitle: chartSubtitle)
                        if replaceCharts && !blocks.charts.isEmpty {
                            SheetChartsDisclosure(charts: blocks.charts, subtitle: chartSubtitle)
                        }
                        if !current.timeline.isEmpty {
                            TimelineCard(events: current.timeline)
                        }
                        ReportView(blocks: Array(blocks[split...]).withoutCharts(replaceCharts), comparison: comparison,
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

/// Die Grafiken der Übersicht: Monte-Carlo-Fächer, Einkommenslücke, Entnahmequote, Unterschied zur Datei.
struct PlanChartsSection: View {
    let current: PlanSnapshot
    let base: PlanSnapshot
    let hasChanges: Bool

    var body: some View {
        if !current.charts.fan.isEmpty {
            FanChartCard(data: current.charts)
        }
        if !current.charts.income.isEmpty {
            IncomeGapChartCard(data: current.charts)
        }
        if hasChanges && !current.metrics.depotByYear.isEmpty {
            DepotDeltaChartCard(current: current.metrics.depotByYear, file: base.metrics.depotByYear,
                                ages: current.charts.ages)
        }
        if !current.charts.withdrawalRate.isEmpty {
            WithdrawalRateChartCard(data: current.charts)
        }
    }
}

/// Die Original-Diagramme des Dashboard-Blatts, aufklappbar.
struct SheetChartsDisclosure: View {
    let charts: [ChartModel]
    let subtitle: String
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 12) {
                ForEach(charts) { chart in
                    ChartCard(model: chart, subtitle: subtitle,
                              height: chart.hasBars && chart.categories.count > 12 ? 320 : 260)
                }
            }
            .padding(.top, 8)
        } label: {
            Label("Diagramme aus dem Sheet", systemImage: "tablecells").font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Die zentralen Stellgrößen (erster Abschnitt im Blatt „Eingaben“) zum schnellen Durchspielen.
struct QuickInputsCard: View {
    @Environment(PlanStore.self) private var store
    @State private var expanded = true

    private var items: [InputItem] {
        guard let inputs = store.document?.inputs, let section = inputs.first?.section else { return [] }
        return inputs.filter { $0.section == section && $0.isEditable }
    }

    var body: some View {
        if !items.isEmpty {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(items) { item in
                        QuickInputRow(item: item)
                    }
                    Text("Alle weiteren Annahmen im Reiter „Eingaben“.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 10)
            } label: {
                HStack {
                    Text(items.first?.section ?? "Stellgrößen").font(.headline)
                    if store.isCalculating { ProgressView().padding(.leading, 4) }
                }
            }
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// Eine Stellgröße mit Schieberegler (Zahlen), Stepper (Jahre) oder Auswahl.
struct QuickInputRow: View {
    @Environment(PlanStore.self) private var store
    let item: InputItem
    /// Wert während des Ziehens – gerechnet wird erst beim Loslassen.
    @State private var dragValue: Double?

    private var current: Double { store.value(of: item).number ?? 0 }
    private var original: Double { item.original.number ?? 0 }

    private var range: ClosedRange<Double> {
        switch item.control {
        case .percent(let minimum, let maximum):
            return (minimum ?? min(0, original * 2))...(maximum ?? max(0.12, original * 2))
        case .amount(_, let minimum, let maximum), .number(_, let minimum, let maximum):
            let upper = maximum ?? max(original * 2, 1)
            return (minimum ?? 0)...upper
        default:
            return 0...1
        }
    }

    private var step: Double {
        switch item.control {
        case .percent: return 0.0025
        default:
            let span = range.upperBound - range.lowerBound
            if span <= 50 { return 1 }
            let raw = span / 100
            let power = pow(10, floor(log10(raw)))
            return [1.0, 2, 5, 10].map { $0 * power }.first { $0 >= raw } ?? raw
        }
    }

    var body: some View {
        switch item.control {
        case .choice(let options):
            HStack {
                Text(item.label).font(.subheadline)
                Spacer()
                Picker(item.label, selection: Binding(
                    get: { store.value(of: item).displayText },
                    set: { store.setValue(.string($0), for: item) }
                )) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        case .year(let minimum, let maximum):
            Stepper(value: Binding(
                get: { Int(current) },
                set: { store.setValue(.number(Double($0)), for: item) }
            ), in: Int(minimum ?? original - 15)...Int(maximum ?? original + 15)) {
                HStack {
                    Text(item.label).font(.subheadline)
                    Spacer()
                    Text(verbatim: String(Int(current)))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(store.isChanged(item) ? Color.orange : Color.primary)
                }
            }
        case .number(let unit, _, _) where original == original.rounded() && abs(original) < 1_000:
            // Ganzzahlige Größen wie „Alter 95“: Stepper statt Regler
            Stepper(value: Binding(
                get: { Int(current) },
                set: { store.setValue(.number(Double($0)), for: item) }
            ), in: Int(original) - 30...Int(original) + 30) {
                HStack {
                    Text(item.label).font(.subheadline)
                    Spacer()
                    Text(verbatim: unit.isEmpty || unit == "-" ? String(Int(current)) : "\(Int(current)) \(unit)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(store.isChanged(item) ? Color.orange : Color.primary)
                }
            }
        case .percent, .amount, .number:
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.label).font(.subheadline)
                    Spacer()
                    Text(verbatim: InputFormat.text(.number(dragValue ?? current), item))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(store.isChanged(item) || dragValue != nil ? Color.orange : Color.primary)
                }
                Slider(value: Binding(
                    get: { min(max(dragValue ?? current, range.lowerBound), range.upperBound) },
                    set: { dragValue = ($0 / step).rounded() * step }
                ), in: range) { editing in
                    if !editing, let value = dragValue {
                        store.setValue(.number(value), for: item)
                        dragValue = nil
                    }
                }
            }
        default:
            EmptyView()
        }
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
            Spacer(minLength: 0)
            if metrics.depotByYear.count > 2 {
                DepotSparkline(depot: metrics.depotByYear, targetYear: metrics.targetYear)
                    .frame(width: 90, height: 44)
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

extension Array where Element == ReportBlock {
    /// Ohne Diagramm-Blöcke (wenn die App eigene Grafiken zeigt).
    func withoutCharts(_ remove: Bool) -> [ReportBlock] {
        guard remove else { return self }
        return filter { block in
            if case .chart = block { return false }
            return true
        }
    }

    /// Ergänzt Liniendiagramme um den Verlauf laut Datei (grau gestrichelt), damit Änderungen sichtbar werden.
    func addingFileLines(from base: [ReportBlock]) -> [ReportBlock] {
        let baseCharts = Dictionary(base.charts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return map { block in
            guard case .chart(var chart) = block, !chart.hasBars, let original = baseCharts[chart.id] else { return block }
            let lines = original.series.filter { series in
                series.kind == .line && series.values.compactMap { $0 }.count * 2 >= Swift.max(1, series.values.count)
            }
            guard !lines.isEmpty else { return block }
            chart.series += lines.map { series in
                ChartSeries(id: series.id + "|datei", name: "\(series.name) laut Datei", kind: .line, colorHex: "9E9E9E",
                            lineWidth: 1.5, dash: .dashed, secondaryAxis: series.secondaryAxis, values: series.values)
            }
            return .chart(chart)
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
