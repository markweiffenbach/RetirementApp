import Foundation

/// Darstellungsunabhängige Beschreibung eines Diagramms mit Werten. Unterstützt Linien, (gestapelte)
/// Balken, Flächen, Kombinationen daraus und eine zweite y-Achse rechts.
public struct ChartModel: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var xAxisTitle: String
    public var yAxisTitle: String
    public var secondaryAxisTitle: String
    public var stackedBars: Bool
    /// Beschriftungen der x-Achse in Reihenfolge (z. B. Jahre).
    public var categories: [String]
    public var series: [ChartSeries]
    /// Tabellenblatt, auf dem das Diagramm in Excel liegt.
    public var sheet: String?

    public init(id: String, title: String, xAxisTitle: String = "", yAxisTitle: String = "",
                secondaryAxisTitle: String = "", stackedBars: Bool = true, categories: [String],
                series: [ChartSeries], sheet: String? = nil) {
        self.id = id
        self.title = title
        self.xAxisTitle = xAxisTitle
        self.yAxisTitle = yAxisTitle
        self.secondaryAxisTitle = secondaryAxisTitle
        self.stackedBars = stackedBars
        self.categories = categories
        self.series = series
        self.sheet = sheet
    }

    public var hasSecondaryAxis: Bool { series.contains { $0.secondaryAxis } }
    public var hasBars: Bool { series.contains { $0.kind == .bar } }
}

public struct ChartSeries: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case line
        case bar
        case area
    }

    public enum Dash: String, Hashable, Codable, Sendable {
        case solid
        case dashed
        case dotted
        case dashDot
    }

    public let id: String
    public var name: String
    public var kind: Kind
    /// Farbe als Hex-Wert ohne „#“, z. B. „1F77B4“.
    public var colorHex: String
    /// Linienstärke in Punkt.
    public var lineWidth: Double
    public var dash: Dash
    public var secondaryAxis: Bool
    /// Ein Wert je Kategorie (`nil` = keine Daten, z. B. leere Zelle oder #NV).
    public var values: [Double?]

    public init(id: String, name: String, kind: Kind = .line, colorHex: String, lineWidth: Double = 2,
                dash: Dash = .solid, secondaryAxis: Bool = false, values: [Double?]) {
        self.id = id
        self.name = name
        self.kind = kind
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.dash = dash
        self.secondaryAxis = secondaryAxis
        self.values = values
    }

    public func value(at index: Int) -> Double? {
        values.indices.contains(index) ? values[index] : nil
    }
}

/// Aufbau eines Excel-Diagramms mit den Zellbereichen seiner Daten (ohne Werte).
public struct ChartSpec: Hashable, Codable, Sendable {
    public struct Series: Hashable, Codable, Sendable {
        public let index: Int
        public let literalName: String?
        public let nameCell: CellArea?
        public let values: CellArea
        public let categories: CellArea?
        public let kind: ChartSeries.Kind
        public let colorHex: String
        public let lineWidth: Double
        public let dash: ChartSeries.Dash
        public let secondaryAxis: Bool
    }

    public let id: String
    public let sheet: String
    /// Zeile (1-basiert), an der das Diagramm auf dem Blatt beginnt.
    public let anchorRow: Int
    public let anchorColumn: Int
    public let title: String
    public let xAxisTitle: String
    public let yAxisTitle: String
    public let secondaryAxisTitle: String
    public let stackedBars: Bool
    public let series: [Series]

    /// Erzeugt das Diagramm mit den Werten einer Berechnung.
    public func chart(using calculation: Calculation) -> ChartModel {
        var categories: [String] = []
        var models: [ChartSeries] = []
        for item in series {
            let values = cells(item.values, calculation).map(ChartSpec.numeric)
            if let range = item.categories {
                let labels = cells(range, calculation).map(ChartSpec.label)
                if labels.count > categories.count { categories = labels }
            }
            var name = item.literalName ?? "Reihe \(item.index + 1)"
            if let cell = item.nameCell {
                let text = calculation.value(sheet: cell.sheet, row: cell.top, column: cell.left).concatenationText
                if !text.isEmpty { name = text }
            }
            models.append(ChartSeries(id: "\(item.index)|\(item.values.sheet):\(item.values.top):\(item.values.left)",
                                      name: name, kind: item.kind, colorHex: item.colorHex, lineWidth: item.lineWidth,
                                      dash: item.dash, secondaryAxis: item.secondaryAxis, values: values))
        }
        if categories.isEmpty {
            categories = (1...max(1, models.map(\.values.count).max() ?? 1)).map(String.init)
        }
        ChartSpec.trimEmptyCategories(&categories, &models)
        ChartSpec.disambiguateNames(&models)
        return ChartModel(id: id, title: title, xAxisTitle: xAxisTitle, yAxisTitle: yAxisTitle,
                          secondaryAxisTitle: secondaryAxisTitle, stackedBars: stackedBars,
                          categories: categories, series: models, sheet: sheet)
    }

    private func cells(_ area: CellArea, _ calculation: Calculation) -> [Value] {
        var result: [Value] = []
        for row in area.top...area.bottom {
            for column in area.left...area.right {
                result.append(calculation.value(sheet: area.sheet, row: row, column: column))
            }
        }
        return result
    }

    static func numeric(_ value: Value) -> Double? {
        switch value {
        case .number(let number): return number
        case .bool(let flag): return flag ? 1 : 0
        case .string(let text): return Value.parseNumber(text)
        default: return nil
        }
    }

    static func label(_ value: Value) -> String {
        switch value {
        case .number(let number):
            return number.rounded() == number && abs(number) < 1e9 ? String(Int(number)) : NumberFormatter.general(number)
        case .string(let text): return text
        case .bool(let flag): return flag ? "Ja" : "Nein"
        case .error(let error): return error.rawValue
        case .empty: return ""
        case .array(let matrix): return label(matrix.items.first ?? .empty)
        }
    }

    /// Entfernt Kategorien am Ende, für die keine Reihe einen Wert hat (z. B. Jahre nach dem Modellende).
    static func trimEmptyCategories(_ categories: inout [String], _ series: inout [ChartSeries]) {
        let count = max(categories.count, series.map(\.values.count).max() ?? 0)
        var last = -1
        for index in 0..<count {
            let hasLabel = categories.indices.contains(index) && !categories[index].isEmpty
            if series.contains(where: { $0.value(at: index) != nil }) && (hasLabel || categories.isEmpty) {
                last = index
            }
        }
        let keep = last + 1
        categories = Array(categories.prefix(keep))
        while categories.count < keep { categories.append(String(categories.count + 1)) }
        for index in series.indices {
            var values = Array(series[index].values.prefix(keep))
            while values.count < keep { values.append(nil) }
            series[index].values = values
        }
    }

    /// Gleiche Reihennamen eindeutig machen, damit Legende und Ablesewerte unterscheidbar bleiben.
    static func disambiguateNames(_ series: inout [ChartSeries]) {
        let duplicates = Dictionary(grouping: series.map(\.name), by: { $0 }).filter { $0.value.count > 1 }.keys
        var seen: [String: Int] = [:]
        for index in series.indices where duplicates.contains(series[index].name) {
            let name = series[index].name
            seen[name, default: 0] += 1
            if seen[name]! > 1 { series[index].name = "\(name) (\(seen[name]!))" }
        }
    }
}

/// Liest die in einer .xlsx-Datei enthaltenen Diagramme (DrawingML).
enum ExcelChartReader {
    static let palette = ["1F77B4", "D62728", "2CA02C", "FF7F0E", "9467BD", "8C564B", "E377C2", "7F7F7F"]

    static func charts(in package: XLSXPackage, sheetIndex: @escaping (String) -> Int?) -> [ChartSpec] {
        var result: [ChartSpec] = []
        for sheetName in package.sheetNames {
            for placed in package.charts(onSheet: sheetName) {
                guard let data = try? package.part(placed.path), let root = try? XMLTreeBuilder.parse(data),
                      let chart = parse(root, id: placed.path, sheet: sheetName,
                                        anchor: (placed.row == Int.max ? Int.max : placed.row + 1,
                                                 placed.column == Int.max ? Int.max : placed.column + 1),
                                        sheetIndex: sheetIndex) else { continue }
                result.append(chart)
            }
        }
        return result
    }

    static func parse(_ root: XMLElementNode, id: String, sheet: String, anchor: (row: Int, column: Int),
                      sheetIndex: @escaping (String) -> Int?) -> ChartSpec? {
        guard let chart = root.child("chart") ?? root.descendants("chart").first,
              let plotArea = chart.child("plotArea") else { return nil }

        // Achsen: Wert-Achsen rechts (axPos "r") gelten als zweite y-Achse.
        var secondaryAxisIDs: Set<String> = []
        var primaryValueAxis: XMLElementNode?
        var secondaryValueAxis: XMLElementNode?
        for axis in plotArea.children("valAx") {
            let position = axis.child("axPos")?.attribute("val")
            if position == "b" || position == "t" { continue }
            if position == "r" {
                if let axisID = axis.child("axId")?.attribute("val") { secondaryAxisIDs.insert(axisID) }
                secondaryValueAxis = secondaryValueAxis ?? axis
            } else {
                primaryValueAxis = primaryValueAxis ?? axis
            }
        }
        let categoryAxis = plotArea.children.first { ["catAx", "dateAx"].contains($0.name) && $0.child("title") != nil }
            ?? plotArea.children.first { ["catAx", "dateAx"].contains($0.name) }

        var series: [ChartSpec.Series] = []
        var stacked = false
        for group in plotArea.children {
            let kind: ChartSeries.Kind
            switch group.name {
            case "lineChart", "line3DChart", "scatterChart", "stockChart", "radarChart": kind = .line
            case "barChart", "bar3DChart": kind = .bar
            case "areaChart", "area3DChart": kind = .area
            default: continue
            }
            if kind == .bar, let grouping = group.child("grouping")?.attribute("val") {
                stacked = stacked || grouping.lowercased().contains("stacked")
            }
            let groupAxes = Set(group.children("axId").compactMap { $0.attribute("val") })
            let onSecondary = !groupAxes.isDisjoint(with: secondaryAxisIDs)
            for node in group.children("ser") {
                if let parsed = parseSeries(node, index: series.count, kind: kind, secondary: onSecondary,
                                            sheetIndex: sheetIndex) {
                    series.append(parsed)
                }
            }
        }
        guard !series.isEmpty else { return nil }
        return ChartSpec(id: id, sheet: sheet, anchorRow: anchor.row, anchorColumn: anchor.column,
                         title: text(of: chart.child("title")), xAxisTitle: text(of: categoryAxis?.child("title")),
                         yAxisTitle: text(of: primaryValueAxis?.child("title")),
                         secondaryAxisTitle: text(of: secondaryValueAxis?.child("title")),
                         stackedBars: stacked, series: series)
    }

    private static func area(_ formula: String?, sheetIndex: @escaping (String) -> Int?) -> CellArea? {
        guard let formula else { return nil }
        let parser = FormulaParser(sheetIndex: sheetIndex, definedName: { _ in nil })
        guard let compiled = try? parser.parse(formula, row: 1, column: 1) else { return nil }
        switch compiled.expression {
        case .cell(let target) where target.sheet >= 0:
            return CellArea(sheet: target.sheet, top: target.row, left: target.column, bottom: target.row,
                            right: target.column)
        case .area(let start, let end) where start.sheet >= 0:
            return CellArea(sheet: start.sheet, top: start.row, left: start.column, bottom: end.row, right: end.column)
        default:
            return nil
        }
    }

    private static func parseSeries(_ node: XMLElementNode, index: Int, kind: ChartSeries.Kind, secondary: Bool,
                                    sheetIndex: @escaping (String) -> Int?) -> ChartSpec.Series? {
        let valueNode = node.child("val") ?? node.child("yVal")
        let categoryNode = node.child("cat") ?? node.child("xVal")
        guard let values = area(valueNode?.descendants("f").first?.text, sheetIndex: sheetIndex) else { return nil }
        let categories = area(categoryNode?.descendants("f").first?.text, sheetIndex: sheetIndex)

        var literal: String?
        var nameCell: CellArea?
        if let tx = node.child("tx") {
            nameCell = area(tx.descendants("f").first?.text, sheetIndex: sheetIndex)
            if let value = tx.descendants("v").first?.text, !value.isEmpty { literal = value }
        }

        let shape = node.child("spPr")
        let line = shape?.child("ln")
        let lineColor = line?.child("solidFill")?.descendants("srgbClr").first?.attribute("val")
        let fillColor = shape?.child("solidFill")?.descendants("srgbClr").first?.attribute("val")
        let color = (kind == .line ? lineColor ?? fillColor : fillColor ?? lineColor) ?? palette[index % palette.count]
        let widthEMU = line?.attribute("w").flatMap(Double.init) ?? 19_050
        let dash: ChartSeries.Dash
        switch line?.descendants("prstDash").first?.attribute("val") ?? "solid" {
        case "dash", "sysDash", "lgDash": dash = .dashed
        case "dot", "sysDot": dash = .dotted
        case "dashDot", "lgDashDot", "lgDashDotDot", "sysDashDot", "sysDashDotDot": dash = .dashDot
        default: dash = .solid
        }
        return ChartSpec.Series(index: index, literalName: literal, nameCell: nameCell, values: values,
                                categories: categories, kind: kind, colorHex: color.uppercased(),
                                lineWidth: max(1, widthEMU / 12_700), dash: dash, secondaryAxis: secondary)
    }

    private static func text(of title: XMLElementNode?) -> String {
        guard let title else { return "" }
        return title.descendants("t").map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
