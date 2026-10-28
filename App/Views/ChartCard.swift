import Charts
import RetirementCore
import SwiftUI

extension Color {
    /// Farbe aus Hex-Wert wie „1F77B4“.
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6)
        let value = UInt64(cleaned, radix: 16) ?? 0x7F7F7F
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

extension ChartSeries.Dash {
    func pattern(lineWidth: Double) -> [CGFloat] {
        switch self {
        case .solid: return []
        case .dashed: return [CGFloat(4 * lineWidth + 2), CGFloat(2 * lineWidth + 1)]
        case .dotted: return [CGFloat(lineWidth), CGFloat(1.5 * lineWidth + 1)]
        case .dashDot: return [CGFloat(4 * lineWidth), CGFloat(1.5 * lineWidth), CGFloat(lineWidth), CGFloat(1.5 * lineWidth)]
        }
    }
}

/// Karte mit Titel, Diagramm, Legende und Vollbild-Schalter – im Stil des Excel-Dashboards.
struct ChartCard: View {
    let model: ChartModel
    var subtitle: String?
    var height: CGFloat = 280
    @State private var showFullScreen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title)
                        .font(.subheadline.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    showFullScreen = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.semibold))
                        .padding(6)
                        .background(.background.tertiary, in: Circle())
                }
                .accessibilityLabel("Vollbild")
            }
            ChartCanvas(model: model)
                .frame(height: height)
            ChartLegend(series: model.series)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .fullScreenCover(isPresented: $showFullScreen) {
            ChartFullScreen(model: model, subtitle: subtitle)
        }
    }
}

struct ChartFullScreen: View {
    let model: ChartModel
    var subtitle: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                ChartCanvas(model: model, expanded: true)
                    .frame(maxHeight: .infinity)
                ChartLegend(series: model.series)
                Text("Tipp: iPhone quer halten für mehr Platz. Antippen und ziehen zeigt die Werte.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}

/// Das eigentliche Diagramm. Eine zweite y-Achse (rechts) wird auf die linke Skala umgerechnet.
struct ChartCanvas: View {
    let model: ChartModel
    var expanded = false
    @State private var selection: String?

    private var bars: [ChartSeries] { model.series.filter { $0.kind == .bar } }
    private var lines: [ChartSeries] { model.series.filter { $0.kind != .bar } }

    /// Faktor, mit dem Werte der rechten Achse in die linke Skala umgerechnet werden.
    private var secondaryScale: Double {
        guard model.hasSecondaryAxis else { return 1 }
        let primaryMax = primaryMaximum
        let secondaryMax = model.series.filter(\.secondaryAxis).flatMap { $0.values.compactMap { $0 } }.max() ?? 0
        guard primaryMax > 0, secondaryMax > 0 else { return 1 }
        return primaryMax / secondaryMax
    }

    private var primaryMaximum: Double {
        var maximum = 0.0
        for index in model.categories.indices {
            let barValues = bars.compactMap { $0.value(at: index) }
            let barTotal = model.stackedBars ? barValues.filter { $0 > 0 }.reduce(0, +) : (barValues.max() ?? 0)
            let lineMax = model.series.filter { $0.kind != .bar && !$0.secondaryAxis }.compactMap { $0.value(at: index) }.max() ?? 0
            maximum = max(maximum, barTotal, lineMax)
        }
        return maximum
    }

    private var xLabels: [String] {
        let count = model.categories.count
        let desired = expanded ? 10 : 6
        guard count > desired else { return model.categories }
        let step = Int((Double(count) / Double(desired)).rounded(.up))
        return model.categories.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }

    private var secondaryTicks: [Double] {
        guard model.hasSecondaryAxis else { return [] }
        let maximum = model.series.filter(\.secondaryAxis).flatMap { $0.values.compactMap { $0 } }.max() ?? 0
        return Fmt.niceTicks(upTo: maximum).map { $0 * secondaryScale }
    }

    var body: some View {
        let scale = secondaryScale
        Chart {
            ForEach(bars) { series in
                ForEach(Array(model.categories.enumerated()), id: \.offset) { index, category in
                    if let value = series.value(at: index) {
                        if model.stackedBars {
                            BarMark(x: .value("Kategorie", category), y: .value("Wert", value))
                                .foregroundStyle(Color(hex: series.colorHex))
                        } else {
                            BarMark(x: .value("Kategorie", category), y: .value("Wert", value))
                                .foregroundStyle(Color(hex: series.colorHex))
                                .position(by: .value("Reihe", series.id))
                        }
                    }
                }
            }
            ForEach(lines) { series in
                ForEach(Array(model.categories.enumerated()), id: \.offset) { index, category in
                    if let value = series.value(at: index) {
                        LineMark(x: .value("Kategorie", category),
                                 y: .value("Wert", series.secondaryAxis ? value * scale : value),
                                 series: .value("Reihe", series.id))
                            .foregroundStyle(Color(hex: series.colorHex))
                            .lineStyle(StrokeStyle(lineWidth: series.lineWidth, lineCap: .round,
                                                   dash: series.dash.pattern(lineWidth: series.lineWidth)))
                            .interpolationMethod(.linear)
                    }
                }
            }
            if let selection {
                RuleMark(x: .value("Kategorie", selection))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTooltip(model: model, category: selection)
                    }
            }
        }
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: xLabels) { _ in
                AxisTick()
                AxisValueLabel()
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Color.gray.opacity(0.3))
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text(verbatim: Fmt.axis(amount)) }
                }
            }
            AxisMarks(position: .trailing, values: secondaryTicks) { value in
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(verbatim: Fmt.axis(amount / scale)).foregroundStyle(Color(hex: "7C44AA"))
                    }
                }
            }
        }
        .chartXAxisLabel(model.xAxisTitle, alignment: .center)
        .chartYAxisLabel(position: .leading) {
            Text(model.yAxisTitle)
        }
    }
}

/// Werte aller Reihen für die angetippte Kategorie (z. B. ein Jahr).
struct ChartTooltip: View {
    let model: ChartModel
    let category: String

    var body: some View {
        let index = model.categories.firstIndex(of: category) ?? 0
        VStack(alignment: .leading, spacing: 3) {
            Text(category).font(.caption.weight(.bold))
            ForEach(model.series) { series in
                if let value = series.value(at: index), value != 0 || series.kind != .bar {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: series.colorHex)).frame(width: 7, height: 7)
                        Text(series.name).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(verbatim: Fmt.euro(value)).monospacedDigit().fontWeight(.semibold)
                    }
                    .font(.caption2)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: 260)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
    }
}

/// Legende mit Farbfeld (Balken) bzw. Linienmuster (Linien) – wie in Excel.
struct ChartLegend: View {
    let series: [ChartSeries]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(series) { item in
                HStack(spacing: 6) {
                    LegendSwatch(series: item).frame(width: 22, height: 10)
                    Text(item.secondaryAxis ? "\(item.name) (rechte Achse)" : item.name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
    }
}

private struct LegendSwatch: View {
    let series: ChartSeries

    var body: some View {
        if series.kind == .bar {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: series.colorHex))
        } else {
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                let width = min(3, series.lineWidth)
                context.stroke(path, with: .color(Color(hex: series.colorHex)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round,
                                                  dash: series.dash.pattern(lineWidth: width)))
            }
        }
    }
}
