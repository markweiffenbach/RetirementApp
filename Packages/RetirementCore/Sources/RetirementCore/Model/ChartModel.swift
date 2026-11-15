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
