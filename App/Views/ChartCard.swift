import Charts
import RetirementCore
import SwiftUI

extension Color {
    /// Farbe aus Hex-Wert wie „1F77B4“.
    init(hex: String) {
        let (red, green, blue) = ChartPalette.channels(hex)
        self.init(red: red, green: green, blue: blue)
    }
}

/// Farben der Diagramme. Excel und die App liefern die helle Stufe; im Dunkelmodus wird die dazu passende
/// dunkle Stufe gewählt, damit Linien und Balken auf dunklem Grund lesbar bleiben.
enum ChartPalette {
    /// Helle Stufe → dunkle Stufe derselben Farbe.
    private static let darkSteps: [(light: String, dark: String)] = [
        ("2A78D6", "3987E5"), ("EB6834", "D95926"), ("1BAF7A", "199E70"), ("EDA100", "C98500"),
        ("E87BA4", "D55181"), ("008300", "008300"), ("6250D6", "9085E9"), ("E34948", "E66767"),
        ("D03B3B", "E66767")
    ]

    static func channels(_ hex: String) -> (Double, Double, Double) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6)
        let value = UInt64(cleaned, radix: 16) ?? 0x7F7F7F
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    static func color(_ hex: String, scheme: ColorScheme) -> Color {
        let (red, green, blue) = channels(hex)
        // Fast schwarze Linien (z. B. „Jahresausgaben“) folgen der Textfarbe – sonst im Dunkelmodus unsichtbar
        if max(red, green, blue) < 0.2 { return .primary }
        guard scheme == .dark else { return Color(red: red, green: green, blue: blue) }
        for step in darkSteps {
            let (r, g, b) = channels(step.light)
            // Excel rundet Farbwerte beim Export, daher mit kleiner Toleranz vergleichen
            if abs(r - red) < 0.02, abs(g - green) < 0.02, abs(b - blue) < 0.02 { return Color(hex: step.dark) }
        }
        // Unbekannte, sehr dunkle Farben aufhellen
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        guard luminance < 0.3 else { return Color(red: red, green: green, blue: blue) }
        return Color(red: red + (1 - red) * 0.45, green: green + (1 - green) * 0.45, blue: blue + (1 - blue) * 0.45)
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
            if model.horizontalBars {
                HorizontalBarChart(model: model)
                    .frame(height: max(height, CGFloat(model.categories.count) * 40 + 40))
            } else {
                ChartCanvas(model: model)
                    .frame(height: height)
            }
            if model.legendSeries.count > 1 {
                ChartLegend(series: model.legendSeries)
            }
            if !model.note.isEmpty {
                Text(model.note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
                if model.horizontalBars {
                    HorizontalBarChart(model: model, expanded: true)
                        .frame(maxHeight: .infinity)
                } else {
                    ChartCanvas(model: model, expanded: true)
                        .frame(maxHeight: .infinity)
                }
                if model.legendSeries.count > 1 {
                    ChartLegend(series: model.legendSeries)
                }
                if !model.note.isEmpty {
                    Text(model.note).font(.caption).foregroundStyle(.secondary)
                }
                Text(model.horizontalBars
                     ? "Tipp: iPhone quer halten für mehr Platz."
                     : "Tipp: iPhone quer halten für mehr Platz. Antippen und ziehen zeigt die Werte.")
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
    @Environment(\.colorScheme) private var colorScheme

    private func color(_ series: ChartSeries) -> Color { ChartPalette.color(series.colorHex, scheme: colorScheme) }

    /// Meilensteine mit der Seite, auf der ihre Beschriftung steht: liegen zwei dicht beieinander,
    /// wandert die zweite unter den Punkt, damit sich die Texte nicht überdecken.
    private var placedMarkers: [(marker: ChartMarker, below: Bool)] {
        var result: [(marker: ChartMarker, below: Bool)] = []
        var previous: (index: Int, below: Bool)?
        let minimumGap = max(4, model.categories.count / (expanded ? 9 : 5))
        for marker in model.markers {
            guard let index = model.categories.firstIndex(of: marker.category) else { continue }
            var below = false
            if let previous, index - previous.index < minimumGap { below = !previous.below }
            result.append((marker, below))
            previous = (index, below)
        }
        return result
    }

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

    private var xLabels: [String] { model.axisLabels(desired: expanded ? 10 : 6) }

    /// Bei wenigen nebeneinanderstehenden Balken steht der Wert direkt über dem Balken.
    private var showsBarValues: Bool {
        !model.stackedBars && !bars.isEmpty && bars.count * model.categories.count <= 10
    }

    private var secondaryTicks: [Double] {
        guard model.hasSecondaryAxis else { return [] }
        let maximum = model.series.filter(\.secondaryAxis).flatMap { $0.values.compactMap { $0 } }.max() ?? 0
        return Fmt.niceTicks(upTo: maximum).map { $0 * secondaryScale }
    }

    /// Meilensteine als Punkt mit Beschriftung (oder als senkrechte Linie, wenn kein Wert bekannt ist).
    @ChartContentBuilder
    private var markerMarks: some ChartContent {
        ForEach(placedMarkers, id: \.marker.id) { entry in
            if let value = entry.marker.value {
                // Heller Ring trennt den Punkt von der Linie darunter
                PointMark(x: .value("Kategorie", entry.marker.category), y: .value("Wert", value))
                    .foregroundStyle(Color(.secondarySystemBackground))
                    .symbolSize(expanded ? 150 : 110)
                PointMark(x: .value("Kategorie", entry.marker.category), y: .value("Wert", value))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .symbolSize(expanded ? 70 : 50)
                    .annotation(position: entry.below ? .bottom : .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        MarkerLabel(text: entry.marker.label)
                    }
            } else {
                RuleMark(x: .value("Kategorie", entry.marker.category))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 2,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        MarkerLabel(text: entry.marker.label)
                    }
            }
        }
    }

    var body: some View {
        let scale = secondaryScale
        Chart {
            ForEach(bars) { series in
                ForEach(Array(model.categories.enumerated()), id: \.offset) { index, category in
                    if let value = series.value(at: index) {
                        if model.stackedBars {
                            BarMark(x: .value("Kategorie", category), y: .value("Wert", value))
                                .foregroundStyle(color(series))
                        } else {
                            BarMark(x: .value("Kategorie", category), y: .value("Wert", value))
                                .foregroundStyle(color(series))
                                .position(by: .value("Reihe", series.id))
                                .annotation(position: .top, spacing: 2,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                    if showsBarValues { BarValueLabel(text: Fmt.barLabel(value)) }
                                }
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
                            .foregroundStyle(color(series))
                            .lineStyle(StrokeStyle(lineWidth: series.lineWidth, lineCap: .round,
                                                   dash: series.dash.pattern(lineWidth: series.lineWidth)))
                            .interpolationMethod(.linear)
                    }
                }
            }
            markerMarks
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
                    if let amount = value.as(Double.self) {
                        Text(verbatim: model.showsShares ? Fmt.percent(amount, digits: 0) : Fmt.axis(amount))
                    }
                }
            }
            AxisMarks(position: .trailing, values: secondaryTicks) { value in
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(verbatim: Fmt.axis(amount / scale)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartXAxisLabel(position: .bottom, alignment: .center) {
            if !model.xAxisTitle.isEmpty { Text(model.xAxisTitle) }
        }
        .chartYAxisLabel(position: .leading) {
            if !model.yAxisTitle.isEmpty { Text(model.yAxisTitle) }
        }
        .chartYScale(domain: .automatic(includesZero: true))
        .chartLegend(.hidden)
    }
}

/// Liegende Balken (z. B. die Rangliste der Sensitivitätsanalyse): Die Kategorien stehen links untereinander
/// und bleiben lesbar, jeder Balken trägt seinen Wert.
struct HorizontalBarChart: View {
    let model: ChartModel
    var expanded = false
    @Environment(\.colorScheme) private var colorScheme

    /// Ein Balkenstück mit festem Anfang und Ende. Gestapelte Werte werden hier selbst aneinandergereiht:
    /// positive nach rechts, negative nach links von der Nulllinie.
    private struct Segment: Identifiable {
        let id: String
        let category: String
        let seriesID: String
        let colorHex: String
        let start: Double
        let end: Double
        let value: Double
    }

    private var segments: [Segment] {
        let bars = model.series.filter { $0.kind == .bar }
        var result: [Segment] = []
        for (index, category) in model.categories.enumerated() {
            var positive = 0.0
            var negative = 0.0
            for series in bars {
                guard let value = series.value(at: index), value != 0 else { continue }
                var start = min(0, value)
                var end = max(0, value)
                if model.stackedBars {
                    if value > 0 {
                        start = positive
                        end = positive + value
                        positive = end
                    } else {
                        end = negative
                        start = negative + value
                        negative = start
                    }
                }
                result.append(Segment(id: "\(index)|\(series.id)", category: category, seriesID: series.id,
                                      colorHex: series.colorHex, start: start, end: end, value: value))
            }
        }
        return result
    }

    private var hasNegativeValues: Bool { segments.contains { $0.value < 0 } }

    private func label(_ value: Double) -> String {
        hasNegativeValues ? Fmt.signedBarLabel(value) : Fmt.barLabel(value)
    }

    var body: some View {
        Chart {
            ForEach(segments) { segment in
                if model.stackedBars {
                    BarMark(xStart: .value("Von", segment.start), xEnd: .value("Bis", segment.end),
                            y: .value("Kategorie", segment.category))
                        .foregroundStyle(ChartPalette.color(segment.colorHex, scheme: colorScheme))
                        .annotation(position: segment.value < 0 ? .leading : .trailing, spacing: 3,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            BarValueLabel(text: label(segment.value))
                        }
                } else {
                    BarMark(xStart: .value("Von", segment.start), xEnd: .value("Bis", segment.end),
                            y: .value("Kategorie", segment.category))
                        .foregroundStyle(ChartPalette.color(segment.colorHex, scheme: colorScheme))
                        .position(by: .value("Reihe", segment.seriesID))
                        .annotation(position: segment.value < 0 ? .leading : .trailing, spacing: 3,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            BarValueLabel(text: label(segment.value))
                        }
                }
            }
            if hasNegativeValues {
                RuleMark(x: .value("Null", 0.0))
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine().foregroundStyle(Color.gray.opacity(0.3))
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text(verbatim: Fmt.axis(amount)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisValueLabel {
                    if let category = value.as(String.self) {
                        Text(category)
                            .font(.caption2)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                            .frame(width: expanded ? 180 : 112, alignment: .trailing)
                    }
                }
            }
        }
        .chartXAxisLabel(position: .bottom, alignment: .center) {
            if !model.yAxisTitle.isEmpty { Text(model.yAxisTitle) }
        }
        .chartLegend(.hidden)
    }
}

/// Zahl direkt an einem Balken.
private struct BarValueLabel: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Beschriftung eines Meilensteins im Diagramm.
private struct MarkerLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Werte aller Reihen für die angetippte Kategorie (z. B. ein Jahr).
struct ChartTooltip: View {
    let model: ChartModel
    let category: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let index = model.categories.firstIndex(of: category) ?? 0
        VStack(alignment: .leading, spacing: 3) {
            Text(category).font(.caption.weight(.bold))
            ForEach(model.markers.filter { $0.category == category }) { marker in
                Label(marker.label, systemImage: "flag.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ForEach(model.series) { series in
                if let value = series.value(at: index), value != 0 || series.kind != .bar {
                    HStack(spacing: 6) {
                        Circle().fill(ChartPalette.color(series.colorHex, scheme: colorScheme)).frame(width: 7, height: 7)
                        Text(series.hasName ? series.name : "Wert").lineLimit(1)
                        Spacer(minLength: 8)
                        Text(verbatim: model.showsShares ? Fmt.percent(value, digits: 0) : Fmt.euro(value))
                            .monospacedDigit().fontWeight(.semibold)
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = ChartPalette.color(series.colorHex, scheme: colorScheme)
        if series.kind == .bar {
            RoundedRectangle(cornerRadius: 2).fill(color)
        } else {
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                let width = min(3, series.lineWidth)
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: width, lineCap: .round,
                                                  dash: series.dash.pattern(lineWidth: width)))
            }
        }
    }
}
