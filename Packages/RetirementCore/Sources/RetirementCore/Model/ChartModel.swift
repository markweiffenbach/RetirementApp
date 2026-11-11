import Foundation

/// Darstellungsunabhängige Beschreibung eines Diagramms – entweder aus der Excel-Datei gelesen
/// oder von der App aus einer Simulation erzeugt. Unterstützt Linien, (gestapelte) Balken,
/// Kombinationen daraus und eine zweite y-Achse rechts.
public struct ChartModel: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var xAxisTitle: String
    public var yAxisTitle: String
    public var secondaryAxisTitle: String
    public var stackedBars: Bool
    /// Beschriftungen der x-Achse in Reihenfolge (z. B. Jahre oder Szenarionamen).
    public var categories: [String]
    public var series: [ChartSeries]
    /// Tabellenblatt, auf dem das Diagramm in Excel liegt (nur bei Excel-Diagrammen).
    public var sheet: String?
    /// Beschriftete Meilensteine (z. B. „Arbeitsende“), die als Punkt mit Text ins Diagramm gezeichnet werden.
    public var markers: [ChartMarker]
    /// Ein Satz, der erklärt, wie das Diagramm zu lesen ist (steht unter dem Diagramm).
    public var note: String
    /// Liegende Balken (Kategorien untereinander), z. B. die Rangliste der Sensitivitätsanalyse.
    public var horizontalBars: Bool

    public init(id: String, title: String, xAxisTitle: String = "", yAxisTitle: String = "",
                secondaryAxisTitle: String = "", stackedBars: Bool = true, categories: [String],
                series: [ChartSeries], sheet: String? = nil, markers: [ChartMarker] = [], note: String = "",
                horizontalBars: Bool = false) {
        self.id = id
        self.title = title
        self.xAxisTitle = xAxisTitle
        self.yAxisTitle = yAxisTitle
        self.secondaryAxisTitle = secondaryAxisTitle
        self.stackedBars = stackedBars
        self.categories = categories
        self.series = series
        self.sheet = sheet
        self.markers = markers
        self.note = note
        self.horizontalBars = horizontalBars
    }

    public var hasSecondaryAxis: Bool { series.contains { $0.secondaryAxis } }
    public var hasBars: Bool { series.contains { $0.kind == .bar } }
    /// `true`, wenn alle Werte Anteile zwischen 0 und 1 sind (z. B. „Anteil der Pfade“). Solche Diagramme
    /// werden in Prozent beschriftet statt in Euro.
    public var showsShares: Bool {
        let values = series.flatMap { $0.values.compactMap { $0 } }
        guard let minimum = values.min(), let maximum = values.max() else { return false }
        return minimum >= 0 && maximum <= 1 && values.contains { $0 != $0.rounded() }
    }
    /// Reihen, die in die Legende gehören (ohne Reihen, denen das Diagramm keinen Namen gibt).
    public var legendSeries: [ChartSeries] { series.filter(\.hasName) }

    /// Kategorien, die an der Achse beschriftet werden – höchstens etwa `desired` Stück. Jahre werden auf
    /// runde Werte gelegt (2030, 2040, …), alles andere gleichmäßig ausgedünnt.
    public func axisLabels(desired: Int) -> [String] {
        let count = categories.count
        guard desired > 0, count > desired else { return categories }
        let years = categories.compactMap { Int($0) }
        if years.count == count, years.allSatisfy({ (1900...2200).contains($0) }) {
            for step in [5, 10, 20, 25, 50] {
                let picked = categories.filter { (Int($0) ?? 1) % step == 0 }
                if !picked.isEmpty, picked.count <= desired + 1 { return picked }
            }
        }
        let step = Int((Double(count) / Double(desired)).rounded(.up))
        return categories.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }

    /// Vergleichsschlüssel für Diagrammtitel: Groß-/Kleinschreibung und Leerraum spielen keine Rolle.
    public static func titleKey(_ title: String) -> String {
        title.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

/// Meilenstein in einem Diagramm: ein beschrifteter Punkt an einer Kategorie (z. B. dem Jahr des Arbeitsendes).
public struct ChartMarker: Identifiable, Hashable, Sendable {
    public var id: String { "\(category)|\(label)" }
    /// Kategorie der x-Achse, an der der Meilenstein liegt (z. B. „2036“).
    public var category: String
    public var label: String
    /// Höhe des Punktes auf der y-Achse; `nil` = nur senkrechte Markierung.
    public var value: Double?

    public init(category: String, label: String, value: Double? = nil) {
        self.category = category
        self.label = label
        self.value = value
    }
}

public struct ChartSeries: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case line
        case bar
        case area
    }

    public enum Dash: String, Hashable, Sendable {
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
    /// Ein Wert je Kategorie (`nil` = keine Daten, z. B. leere Zelle).
    public var values: [Double?]
    /// `false`, wenn das Diagramm der Reihe keinen Namen gibt („Reihe 1“ ist dann nur ein Platzhalter und
    /// gehört nicht in die Legende).
    public var hasName: Bool

    public init(id: String, name: String, kind: Kind = .line, colorHex: String, lineWidth: Double = 2,
                dash: Dash = .solid, secondaryAxis: Bool = false, values: [Double?], hasName: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.dash = dash
        self.secondaryAxis = secondaryAxis
        self.values = values
        self.hasName = hasName
    }

    public func value(at index: Int) -> Double? {
        values.indices.contains(index) ? values[index] : nil
    }
}

/// Zellbereich wie `'Simulation (real)'!$A$2:$A$58`.
public struct CellRange: Hashable, Sendable {
    public let sheet: String
    public let start: CellAddress
    public let end: CellAddress

    public init?(formula: String) {
        let trimmed = formula.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bang = trimmed.lastIndex(of: "!") else { return nil }
        var sheetPart = String(trimmed[..<bang])
        if sheetPart.hasPrefix("'"), sheetPart.hasSuffix("'"), sheetPart.count >= 2 {
            sheetPart = String(sheetPart.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        let cells = trimmed[trimmed.index(after: bang)...].replacingOccurrences(of: "$", with: "")
            .split(separator: ":").map(String.init)
        guard !sheetPart.isEmpty, (1...2).contains(cells.count), let start = CellAddress(cells[0]),
              let end = CellAddress(cells[cells.count - 1]) else { return nil }
        self.sheet = sheetPart
        self.start = CellAddress(column: min(start.column, end.column), row: min(start.row, end.row))
        self.end = CellAddress(column: max(start.column, end.column), row: max(start.row, end.row))
    }

    init(sheet: String, start: CellAddress, end: CellAddress) {
        self.sheet = sheet
        self.start = start
        self.end = end
    }

    /// Derselbe Bereich, um `columns` Spalten nach rechts verschoben.
    func shifted(columns: Int) -> CellRange {
        CellRange(sheet: sheet, start: CellAddress(column: start.column + columns, row: start.row),
                  end: CellAddress(column: end.column + columns, row: end.row))
    }

    /// Zelladressen zeilenweise von links oben nach rechts unten.
    public var addresses: [CellAddress] {
        (start.row...end.row).flatMap { row in
            (start.column...end.column).map { CellAddress(column: $0, row: row) }
        }
    }
}

/// Liest die in einer .xlsx-Datei enthaltenen Diagramme (DrawingML) mit ihren zuletzt gespeicherten Werten.
enum ExcelChartReader {
    static let palette = ["1F77B4", "D62728", "2CA02C", "FF7F0E", "9467BD", "8C564B", "E377C2", "7F7F7F"]

    static func charts(in workbook: XLSXWorkbook) -> [ChartModel] {
        var result: [ChartModel] = []
        for sheetName in workbook.sheetNames {
            for chartPath in workbook.chartPaths(onSheet: sheetName) {
                guard let data = try? workbook.part(chartPath), let root = try? XMLTreeBuilder.parse(data),
                      let chart = parse(root, id: chartPath, sheet: sheetName, workbook: workbook) else { continue }
                result.append(chart)
            }
        }
        return result
    }

    static func parse(_ root: XMLElementNode, id: String, sheet: String?, workbook: XLSXWorkbook) -> ChartModel? {
        guard let chart = root.child("chart") ?? root.descendants("chart").first,
              let plotArea = chart.child("plotArea") else { return nil }

        // Achsen: Wert-Achsen rechts (axPos "r") gelten als zweite y-Achse.
        var secondaryAxisIDs: Set<String> = []
        var primaryValueAxis: XMLElementNode?
        var secondaryValueAxis: XMLElementNode?
        // Wert-Achse unten/oben: bei liegenden Balken die einzige Wert-Achse (bei Punktdiagrammen die x-Achse)
        var horizontalValueAxis: XMLElementNode?
        for axis in plotArea.children("valAx") {
            let position = axis.child("axPos")?.attribute("val")
            if position == "b" || position == "t" {
                horizontalValueAxis = horizontalValueAxis ?? axis
                continue
            }
            if position == "r" {
                if let axisID = axis.child("axId")?.attribute("val") { secondaryAxisIDs.insert(axisID) }
                secondaryValueAxis = secondaryValueAxis ?? axis
            } else {
                primaryValueAxis = primaryValueAxis ?? axis
            }
        }
        let categoryAxis = plotArea.children.first { ["catAx", "dateAx"].contains($0.name) && $0.child("title") != nil }
            ?? plotArea.children.first { ["catAx", "dateAx"].contains($0.name) }

        var series: [ChartSeries] = []
        var categories: [String] = []
        var stacked = false
        var horizontal = false
        var pointSeries: [(values: [Double?], labels: [String], name: String)] = []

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
            if kind == .bar, group.child("barDir")?.attribute("val") == "bar" { horizontal = true }
            let groupAxes = Set(group.children("axId").compactMap { $0.attribute("val") })
            let onSecondary = !groupAxes.isDisjoint(with: secondaryAxisIDs)

            for node in group.children("ser") {
                guard let parsed = parseSeries(node, index: series.count, kind: kind, secondary: onSecondary,
                                               workbook: workbook) else { continue }
                if parsed.categories.count > categories.count { categories = parsed.categories }
                if let labels = parsed.pointLabels {
                    // Reihe ohne Linie, nur mit Punkten: beschriftete Meilensteine statt einer Datenreihe
                    pointSeries.append((parsed.series.values, labels, parsed.series.name))
                } else {
                    series.append(parsed.series)
                }
            }
        }
        guard !series.isEmpty else { return nil }
        if categories.isEmpty {
            categories = (1...(series.map(\.values.count).max() ?? 1)).map(String.init)
        }
        trimEmptyCategories(&categories, &series)
        // Balkenreihen ohne einen einzigen Wert (z. B. „Nicht gedeckt“, solange das Depot reicht) weglassen,
        // damit die Legende nur zeigt, was im Diagramm zu sehen ist
        let filled = series.filter { item in item.kind != .bar || item.values.contains { ($0 ?? 0) != 0 } }
        if !filled.isEmpty { series = filled }
        disambiguateNames(&series)

        var markers: [ChartMarker] = []
        for points in pointSeries {
            for (index, value) in points.values.enumerated() where index < categories.count {
                guard let value else { continue }
                let text = index < points.labels.count ? points.labels[index] : ""
                markers.append(ChartMarker(category: categories[index], label: text.isEmpty ? points.name : text,
                                           value: value))
            }
        }

        return ChartModel(id: id, title: text(of: chart.child("title")),
                          xAxisTitle: text(of: categoryAxis?.child("title")),
                          yAxisTitle: text(of: (primaryValueAxis ?? horizontalValueAxis)?.child("title")),
                          secondaryAxisTitle: text(of: secondaryValueAxis?.child("title")),
                          stackedBars: stacked, categories: categories, series: series, sheet: sheet,
                          markers: markers, horizontalBars: horizontal)
    }

    /// - Returns: `pointLabels` ist gesetzt, wenn die Reihe keine Linie, sondern nur Punkte zeichnet
    ///   (Meilensteine). Die Beschriftungen stehen im Tabellenblatt in der Spalte rechts neben den Werten.
    private static func parseSeries(_ node: XMLElementNode, index: Int, kind: ChartSeries.Kind, secondary: Bool,
                                    workbook: XLSXWorkbook)
        -> (series: ChartSeries, categories: [String], pointLabels: [String]?)? {
        let valueNode = node.child("val") ?? node.child("yVal")
        let categoryNode = node.child("cat") ?? node.child("xVal")
        guard let valueFormula = valueNode?.descendants("f").first?.text,
              let valueRange = CellRange(formula: valueFormula) else { return nil }

        let values = cells(valueRange, workbook: workbook).map(numeric)
        var categories: [String] = []
        if let formula = categoryNode?.descendants("f").first?.text, let range = CellRange(formula: formula) {
            categories = cells(range, workbook: workbook).map(label)
        }

        var name = "Reihe \(index + 1)"
        var hasName = false
        if let tx = node.child("tx") {
            if let formula = tx.descendants("f").first?.text, let reference = CellReference(formula: formula),
               let cell = try? workbook.value(at: reference), !cell.text.isEmpty {
                name = cell.text
                hasName = true
            } else if let literal = tx.descendants("v").first?.text, !literal.isEmpty {
                name = literal
                hasName = true
            }
        }

        let shape = node.child("spPr")
        let line = shape?.child("ln")
        let lineColor = line?.child("solidFill")?.descendants("srgbClr").first?.attribute("val")
        let fillColor = shape?.child("solidFill")?.descendants("srgbClr").first?.attribute("val")
        let color = (kind == .bar ? fillColor ?? lineColor : lineColor ?? fillColor) ?? palette[index % palette.count]
        let widthEMU = line?.attribute("w").flatMap(Double.init) ?? 19_050
        let dash: ChartSeries.Dash
        switch line?.descendants("prstDash").first?.attribute("val") ?? "solid" {
        case "dash", "sysDash", "lgDash": dash = .dashed
        case "dot", "sysDot": dash = .dotted
        case "dashDot", "lgDashDot", "lgDashDotDot", "sysDashDot", "sysDashDotDot": dash = .dashDot
        default: dash = .solid
        }

        let series = ChartSeries(id: "\(index)|\(valueFormula)", name: name, kind: kind, colorHex: color.uppercased(),
                                 lineWidth: max(1, widthEMU / 12_700), dash: dash, secondaryAxis: secondary,
                                 values: values, hasName: hasName)

        var pointLabels: [String]?
        let symbol = node.child("marker")?.child("symbol")?.attribute("val") ?? "none"
        if kind == .line, line?.child("noFill") != nil, symbol != "none" {
            pointLabels = cells(valueRange.shifted(columns: 1), workbook: workbook).map { value in
                if case .string(let text)? = value { return text.trimmingCharacters(in: .whitespaces) }
                return ""
            }
        }
        return (series, categories, pointLabels)
    }

    /// Entfernt Kategorien am Ende, für die keine Reihe einen Wert hat (z. B. Jahre nach dem Modellende).
    private static func trimEmptyCategories(_ categories: inout [String], _ series: inout [ChartSeries]) {
        let count = max(categories.count, series.map(\.values.count).max() ?? 0)
        var last = -1
        for index in 0..<count where series.contains(where: { $0.value(at: index) != nil }) {
            last = index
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
    private static func disambiguateNames(_ series: inout [ChartSeries]) {
        let duplicates = Dictionary(grouping: series.map(\.name), by: { $0 }).filter { $0.value.count > 1 }.keys
        var seen: [String: Int] = [:]
        for index in series.indices where duplicates.contains(series[index].name) {
            let name = series[index].name
            seen[name, default: 0] += 1
            let formula = series[index].id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? ""
            if let sheet = CellRange(formula: formula)?.sheet, seen[name]! > 1 {
                series[index].name = "\(name) · \(sheet)"
            } else if seen[name]! > 1 {
                series[index].name = "\(name) (\(seen[name]!))"
            }
        }
    }

    private static func cells(_ range: CellRange, workbook: XLSXWorkbook) -> [CellValue?] {
        guard let sheet = try? workbook.sheet(named: range.sheet) else { return [] }
        return range.addresses.map { sheet[$0.string] }
    }

    private static func numeric(_ value: CellValue?) -> Double? {
        switch value {
        case .number(let number): return number
        case .bool(let flag): return flag ? 1 : 0
        case .string(let text):
            return Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        default: return nil
        }
    }

    private static func label(_ value: CellValue?) -> String {
        switch value {
        case .number(let number):
            return number.rounded() == number && abs(number) < 1e9 ? String(Int(number)) : String(number)
        case .string(let text): return text
        case .bool(let flag): return flag ? "Ja" : "Nein"
        case .error(let code): return code
        case nil: return ""
        }
    }

    private static func text(of title: XMLElementNode?) -> String {
        guard let title else { return "" }
        return title.descendants("t").map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
