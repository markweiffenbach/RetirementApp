import Charts
import RetirementCore
import SwiftUI
import UIKit

/// Farben der Übersichts-Grafiken – feste Reihenfolge, je eigene Stufe für hell und dunkel.
enum Viz {
    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// Kategoriale Farben in fester Reihenfolge (blau, orange, aqua, gelb, magenta, grün, violett).
    static let series: [Color] = [
        color(0x257DE0, 0x338CED), color(0xF47230, 0xE76624), color(0x00B894, 0x00A888),
        color(0xF2A600, 0xD28E05), color(0xEE7FAC, 0xE24D8B), color(0x008A17, 0x0AAC23), color(0x6A4CE2, 0x9887EF)
    ]
    /// Sequentielles Blau für die Monte-Carlo-Bänder.
    static let bandOuter = color(0xCCE3FD, 0x0E3D7E)
    static let bandInner = color(0x9DC8F7, 0x1757AC)
    static let median = color(0x1757AC, 0x9DC8F7)
    static let fixed = series[1]
    static let critical = color(0xDC3C3D, 0xDC3C3D)
    static let warning = color(0xFBB315, 0xFBB315)
    static let positive = color(0x257DE0, 0x338CED)
    static let negative = color(0xEC4647, 0xEB6263)
    static let phase = Color.secondary.opacity(0.08)
}

/// Rahmen wie die übrigen Diagrammkarten.
struct ChartPanel<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Werte-Karte beim Antippen eines Jahres.
struct YearTooltip: View {
    let year: Int
    let ages: [Int]
    let lines: [(label: String, value: String, color: Color?)]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: ages.isEmpty ? String(year) : "\(year) · Alter \(ages.map(String.init).joined(separator: " / "))")
                .font(.caption.weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 6) {
                    if let color = line.color {
                        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                    }
                    Text(verbatim: line.label).font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(verbatim: line.value).font(.caption2.monospacedDigit().weight(.semibold))
                }
            }
        }
        .padding(8)
        .frame(width: 210)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Säulenbreite für eine Jahresachse (ca. 300 pt Zeichenfläche, 25 % Lücke).
func barWidth(count: Int) -> CGFloat {
    CGFloat(max(2, min(14, 290 / Double(max(count, 1)) * 0.75)))
}

/// Bereich der x-Achse von erstem bis letztem Jahr (mit Rand für Säulen).
func yearDomain(_ years: [Int], padding: Int = 0) -> ClosedRange<Int> {
    guard let first = years.min(), let last = years.max() else { return 2000...2001 }
    let pad = max(padding, first == last ? 1 : 0)
    return (first - pad)...(last + pad)
}

/// Jahresachse mit dem Alter beider Personen darunter.
@AxisContentBuilder
func yearAgeAxis(_ ages: [Int: [Int]]) -> some AxisContent {
    AxisMarks(values: .automatic(desiredCount: 5)) { value in
        AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
        AxisTick()
        AxisValueLabel {
            if let year = value.as(Int.self) {
                VStack(spacing: 0) {
                    Text(verbatim: String(year))
                    if let age = ages[year], !age.isEmpty {
                        Text(verbatim: age.map(String.init).joined(separator: "/"))
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Kleine Legende mit Farbfeld bzw. Linienmuster.
struct VizLegend: View {
    let items: [(label: String, color: Color, kind: Kind)]

    enum Kind { case fill, line, dashed }

    var body: some View {
        FlowLayout(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    switch item.kind {
                    case .fill:
                        RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 10, height: 10)
                    case .line:
                        Capsule().fill(item.color).frame(width: 14, height: 2.5)
                    case .dashed:
                        HStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { _ in Capsule().fill(item.color).frame(width: 4, height: 2.5) }
                        }
                    }
                    Text(verbatim: item.label).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Einfacher Zeilenumbruch für Legenden.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width && x > 0 {
                x = 0
                y += rowHeight + 4
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + 4
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 1. Monte-Carlo-Fächer

struct FanChartCard: View {
    let data: PlanChartData
    @State private var selectedYear: Int?

    /// Obere Grenze der y-Achse: 25 % über dem höchsten Wert von 75-%-Linie, Median und fester Rendite.
    private var fanTop: Double {
        let peak = data.fan.map { max($0.p75, $0.median, $0.fixed ?? 0) }.max() ?? 1
        return max(1, peak * 1.25)
    }

    private var isClipped: Bool { (data.fan.map(\.p90).max() ?? 0) > fanTop }

    private var selected: PlanChartData.FanPoint? {
        guard let selectedYear else { return nil }
        return data.fan.min { abs($0.year - selectedYear) < abs($1.year - selectedYear) }
    }

    var body: some View {
        ChartPanel(title: "Wie sicher reicht das Depot?",
                   subtitle: "1.000 Renditepfade, heutige €. Dunkles Band: mittlere 50 %, helles Band: 80 % der Pfade. Grau hinterlegt: Brücke zwischen Arbeitsende und Rente.") {
            Chart {
                if let start = data.workStopYear, let end = data.pensionStartYear, end > start {
                    RectangleMark(xStart: .value("Von", start), xEnd: .value("Bis", end))
                        .foregroundStyle(Viz.phase)
                        .annotation(position: .overlay, alignment: .top) {
                            Text("Brücke").font(.system(size: 8)).foregroundStyle(.secondary).padding(.top, 2)
                                .fixedSize()
                        }
                }
                ForEach(data.fan) { point in
                    AreaMark(x: .value("Jahr", point.year), yStart: .value("10 %", max(0, point.p10)),
                             yEnd: .value("90 %", point.p90))
                        .foregroundStyle(by: .value("Band", "80 % der Pfade"))
                        .interpolationMethod(.monotone)
                }
                ForEach(data.fan) { point in
                    AreaMark(x: .value("Jahr", point.year), yStart: .value("25 %", max(0, point.p25)),
                             yEnd: .value("75 %", point.p75))
                        .foregroundStyle(by: .value("Band", "50 % der Pfade"))
                        .interpolationMethod(.monotone)
                }
                ForEach(data.fan) { point in
                    LineMark(x: .value("Jahr", point.year), y: .value("Depot", point.median),
                             series: .value("Reihe", "Median"))
                        .foregroundStyle(Viz.median)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .interpolationMethod(.monotone)
                }
                ForEach(data.fan.filter { $0.fixed != nil }) { point in
                    LineMark(x: .value("Jahr", point.year), y: .value("Depot", point.fixed ?? 0),
                             series: .value("Reihe", "Feste Rendite"))
                        .foregroundStyle(Viz.fixed)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                }
                milestoneRules
                if let selected {
                    RuleMark(x: .value("Jahr", selected.year))
                        .foregroundStyle(Color.secondary.opacity(0.5))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            YearTooltip(year: selected.year, ages: data.ages[selected.year] ?? [], lines: [
                                (label: "Beste 10 %", value: Fmt.compact(selected.p90), color: Optional(Viz.bandOuter)),
                                (label: "Median", value: Fmt.compact(selected.median), color: Optional(Viz.median)),
                                (label: "Schlechteste 10 %", value: Fmt.compact(max(0, selected.p10)),
                                 color: Optional(Viz.bandOuter)),
                                (label: "Feste Rendite", value: selected.fixed.map(Fmt.compact) ?? "–",
                                 color: Optional(Viz.fixed))
                            ])
                        }
                }
            }
            .chartForegroundStyleScale(["80 % der Pfade": Viz.bandOuter, "50 % der Pfade": Viz.bandInner])
            .chartLegend(.hidden)
            .chartXSelection(value: $selectedYear)
            // Jahre ausdrücklich als Bereich – sonst beginnt die Achse bei 0 und die Jahre sind zusammengequetscht
            .chartXScale(domain: yearDomain(data.fan.map(\.year)))
            // Höhe nach dem mittleren Bereich – die besten 10 % würden alles andere klein drücken
            .chartYScale(domain: 0...fanTop)
            .chartPlotStyle { plot in plot.clipped() }
            .chartXAxis { yearAgeAxis(data.ages) }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(verbatim: Fmt.axis(amount)) } }
                }
            }
            .frame(height: 280)
            if isClipped {
                Text("Das helle Band ist oben abgeschnitten: In den besten Pfaden wächst das Depot weit darüber hinaus. Antippen zeigt die Werte.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            VizLegend(items: [("80 % der Pfade", Viz.bandOuter, VizLegend.Kind.fill),
                              ("50 % der Pfade", Viz.bandInner, VizLegend.Kind.fill),
                              ("Median", Viz.median, VizLegend.Kind.line),
                              ("Feste Rendite", Viz.fixed, VizLegend.Kind.dashed)])
        }
    }

    @ChartContentBuilder
    private var milestoneRules: some ChartContent {
        if let year = data.workStopYear {
            RuleMark(x: .value("Arbeitsende", year))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .annotation(position: .top, alignment: .leading) { MilestoneLabel(text: "Arbeitsende") }
        }
        if let year = data.pensionStartYear {
            RuleMark(x: .value("Rente", year))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .annotation(position: .top, alignment: .leading) { MilestoneLabel(text: "Rente") }
        }
        if let year = data.targetYear {
            RuleMark(x: .value("Ziel", year))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .annotation(position: .top, alignment: .trailing) { MilestoneLabel(text: "Ziel") }
        }
    }
}

struct MilestoneLabel: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
    }
}

// MARK: - 2. Monatliche Einkommenslücke

struct IncomeGapChartCard: View {
    let data: PlanChartData
    @State private var selectedYear: Int?

    private struct Segment: Identifiable {
        let id: String
        let year: Int
        let source: String
        let value: Double
    }

    private var sourceNames: [String] {
        data.incomeSources + ["Einmalzahlungen", "aus dem Depot", "nicht gedeckt"]
    }

    /// Obere Grenze: 60 % über dem höchsten Monatsbedarf.
    private var incomeTop: Double { max(1, (data.income.map(\.need).max() ?? 1) * 1.6) }

    private var isClipped: Bool {
        data.income.contains { $0.incomes.reduce(0, +) + $0.fromLumpSums + $0.fromDepot + $0.uncovered > incomeTop }
    }

    private var colors: [String: Color] {
        var result: [String: Color] = [:]
        for (index, name) in data.incomeSources.enumerated() { result[name] = Viz.series[index % 5] }
        result["Einmalzahlungen"] = Viz.series[4]
        result["aus dem Depot"] = Viz.series[6]
        result["nicht gedeckt"] = Viz.critical
        return result
    }

    private var segments: [Segment] {
        data.income.flatMap { point -> [Segment] in
            var values = point.incomes
            values += [point.fromLumpSums, point.fromDepot, point.uncovered]
            return zip(sourceNames, values).compactMap { name, value in
                value > 0.5 ? Segment(id: "\(point.year)-\(name)", year: point.year, source: name, value: value) : nil
            }
        }
    }

    private var usedSources: [String] {
        let present = Set(segments.map(\.source))
        return sourceNames.filter { present.contains($0) }
    }

    var body: some View {
        let colorMap = self.colors
        let used = usedSources
        ChartPanel(title: "Woher kommt das Geld im Monat?",
                   subtitle: "Bedarf inkl. Krankenversicherung je Monat (Linie) und womit er bezahlt wird, heutige €. Einnahmen über dem Bedarf fließen ins Depot.") {
            Chart {
                if let start = data.workStopYear, let end = data.pensionStartYear, end > start {
                    RectangleMark(xStart: .value("Von", start), xEnd: .value("Bis", end))
                        .foregroundStyle(Viz.phase)
                }
                ForEach(segments) { segment in
                    // Feste Breite: auf einer Zahlenachse ergibt eine relative Breite keine sichtbaren Säulen
                    BarMark(x: .value("Jahr", segment.year), y: .value("€ pro Monat", segment.value),
                            width: .fixed(barWidth(count: data.income.count)))
                        .foregroundStyle(by: .value("Quelle", segment.source))
                }
                ForEach(data.income) { point in
                    LineMark(x: .value("Jahr", point.year), y: .value("Bedarf", point.need),
                             series: .value("Reihe", "Bedarf"))
                        .foregroundStyle(Color.primary)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.stepCenter)
                }
                if let selectedYear, let point = data.income.first(where: { $0.year == selectedYear }) {
                    RuleMark(x: .value("Jahr", point.year))
                        .foregroundStyle(Color.secondary.opacity(0.4))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            YearTooltip(year: point.year, ages: data.ages[point.year] ?? [],
                                        lines: tooltipLines(point, colors: colorMap))
                        }
                }
            }
            .chartForegroundStyleScale(domain: used, range: used.map { colorMap[$0] ?? .gray })
            .chartLegend(.hidden)
            .chartXSelection(value: $selectedYear)
            // Jahre ausdrücklich als Bereich – sonst beginnt die Achse bei 0 und die Jahre sind zusammengequetscht
            .chartXScale(domain: yearDomain(data.income.map(\.year), padding: 1))
            // Höhe nach dem Bedarf – einzelne Auszahlungen (z. B. Zeitwertkonto auf einmal) würden alles klein drücken
            .chartYScale(domain: 0...incomeTop)
            .chartPlotStyle { plot in plot.clipped() }
            .chartXAxis { yearAgeAxis(data.ages) }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(verbatim: Fmt.axis(amount)) } }
                }
            }
            .frame(height: 280)
            if isClipped {
                Text("Einzelne Jahre mit hohen Auszahlungen sind oben abgeschnitten. Antippen zeigt die Werte.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            VizLegend(items: legendItems(used, colors: colorMap))
        }
    }

    private func tooltipLines(_ point: PlanChartData.IncomePoint,
                              colors: [String: Color]) -> [(label: String, value: String, color: Color?)] {
        var lines: [(label: String, value: String, color: Color?)] = [("Bedarf", Fmt.euro(point.need), Color.primary)]
        let values = point.incomes + [point.fromLumpSums, point.fromDepot, point.uncovered]
        for (name, value) in zip(sourceNames, values) where value > 0.5 {
            lines.append((name, Fmt.euro(value), colors[name]))
        }
        return lines
    }

    private func legendItems(_ used: [String], colors: [String: Color]) -> [(label: String, color: Color, kind: VizLegend.Kind)] {
        var items: [(label: String, color: Color, kind: VizLegend.Kind)] = [("Bedarf", Color.primary, VizLegend.Kind.line)]
        for name in used { items.append((name, colors[name] ?? .gray, VizLegend.Kind.fill)) }
        return items
    }
}

// MARK: - 3. Entnahmequote

struct WithdrawalRateChartCard: View {
    let data: PlanChartData
    @State private var selectedYear: Int?
    private let threshold = 0.04

    var body: some View {
        let maximum = data.withdrawalRate.map(\.rate).max() ?? 0
        ChartPanel(title: "Entnahmequote: Wie stark wird das Depot beansprucht?",
                   subtitle: "Entnahme eines Jahres in Prozent des Depots zu Jahresbeginn. Dauerhaft über etwa 4 % wird es eng.") {
            Chart {
                RuleMark(y: .value("Marke", threshold * 100))
                    .foregroundStyle(Viz.warning)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Label("4 %", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                ForEach(data.withdrawalRate) { point in
                    LineMark(x: .value("Jahr", point.year), y: .value("Quote", min(point.rate, 0.5) * 100))
                        .foregroundStyle(Viz.series[0])
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    PointMark(x: .value("Jahr", point.year), y: .value("Quote", min(point.rate, 0.5) * 100))
                        .foregroundStyle(point.rate > threshold ? Viz.negative : Viz.series[0])
                        .symbolSize(point.rate > threshold ? 28 : 14)
                }
                if let selectedYear, let point = data.withdrawalRate.first(where: { $0.year == selectedYear }) {
                    RuleMark(x: .value("Jahr", point.year))
                        .foregroundStyle(Color.secondary.opacity(0.4))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            YearTooltip(year: point.year, ages: data.ages[point.year] ?? [], lines: [
                                (label: "Entnahmequote", value: Fmt.percent(point.rate, digits: 1),
                                 color: Optional(Viz.series[0])),
                                (label: "Depot Jahresende", value: Fmt.compact(data.depotByYear[point.year] ?? 0),
                                 color: nil)
                            ])
                        }
                }
            }
            .chartYScale(domain: 0...max(6, min(50, maximum * 100 * 1.1)))
            .chartXSelection(value: $selectedYear)
            // Jahre ausdrücklich als Bereich – sonst beginnt die Achse bei 0 und die Jahre sind zusammengequetscht
            .chartXScale(domain: yearDomain(data.withdrawalRate.map(\.year), padding: 1))
            .chartXAxis { yearAgeAxis(data.ages) }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                    AxisValueLabel { if let percent = value.as(Double.self) { Text(verbatim: "\(Int(percent)) %") } }
                }
            }
            .frame(height: 200)
            if maximum > 0.5 {
                Text("Werte über 50 % (kurz bevor das Depot leer ist) sind bei 50 % abgeschnitten.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Veränderung gegenüber der Datei

struct DepotDeltaChartCard: View {
    let current: [Int: Double]
    let file: [Int: Double]
    let ages: [Int: [Int]]
    @State private var selectedYear: Int?

    private struct Delta: Identifiable {
        var id: Int { year }
        let year: Int
        let value: Double
    }

    private var deltas: [Delta] {
        current.keys.sorted().compactMap { year in
            guard let now = current[year], let before = file[year] else { return nil }
            return Delta(year: year, value: now - before)
        }
    }

    var body: some View {
        ChartPanel(title: "Depot: mit deinen Eingaben gegenüber der Datei",
                   subtitle: "Unterschied je Jahr in heutigen €. Blau = mehr, rot = weniger als laut Datei.") {
            Chart {
                ForEach(deltas) { delta in
                    BarMark(x: .value("Jahr", delta.year), y: .value("Unterschied", delta.value),
                            width: .fixed(barWidth(count: deltas.count)))
                        .foregroundStyle(delta.value >= 0 ? Viz.positive : Viz.negative)
                }
                RuleMark(y: .value("Null", 0)).foregroundStyle(Color.secondary.opacity(0.5))
                if let selectedYear, let delta = deltas.first(where: { $0.year == selectedYear }) {
                    RuleMark(x: .value("Jahr", delta.year))
                        .foregroundStyle(Color.secondary.opacity(0.4))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            YearTooltip(year: delta.year, ages: ages[delta.year] ?? [], lines: [
                                (label: "Unterschied", value: (delta.value >= 0 ? "+" : "") + Fmt.compact(delta.value),
                                 color: Optional(delta.value >= 0 ? Viz.positive : Viz.negative)),
                                (label: "Mit Eingaben", value: Fmt.compact(current[delta.year] ?? 0), color: nil),
                                (label: "Laut Datei", value: Fmt.compact(file[delta.year] ?? 0), color: nil)
                            ])
                        }
                }
            }
            .chartXSelection(value: $selectedYear)
            // Jahre ausdrücklich als Bereich – sonst beginnt die Achse bei 0 und die Jahre sind zusammengequetscht
            .chartXScale(domain: yearDomain(deltas.map(\.year), padding: 1))
            .chartXAxis { yearAgeAxis(ages) }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(verbatim: Fmt.axis(amount)) } }
                }
            }
            .frame(height: 180)
        }
    }
}

// MARK: - Mini-Verlauf

/// Kleiner Depotverlauf ohne Achsen (für die Ampel).
struct DepotSparkline: View {
    let depot: [Int: Double]
    let targetYear: Int?

    var body: some View {
        let years = depot.keys.sorted()
        Chart {
            ForEach(years, id: \.self) { year in
                AreaMark(x: .value("Jahr", year), y: .value("Depot", max(0, depot[year] ?? 0)))
                    .foregroundStyle(Viz.series[0].opacity(0.15))
                LineMark(x: .value("Jahr", year), y: .value("Depot", max(0, depot[year] ?? 0)))
                    .foregroundStyle(Viz.series[0])
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if let targetYear {
                RuleMark(x: .value("Ziel", targetYear))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }
        .chartXAxis(.hidden)
        .chartXScale(domain: yearDomain(depot.keys.sorted()))
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .accessibilityLabel("Depotverlauf")
    }
}
