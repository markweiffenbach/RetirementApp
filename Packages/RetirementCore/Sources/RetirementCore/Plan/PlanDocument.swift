import Foundation

/// Eine geänderte Eingabe – gespeichert über Blattname und Adresse, damit sie auch nach einem
/// erneuten Import (neue Version der Datei) wieder passt.
public struct ScenarioChange: Codable, Hashable, Sendable {
    public let sheet: String
    public let address: String
    public let label: String
    public let value: Value

    public init(sheet: String, address: String, label: String, value: Value) {
        self.sheet = sheet
        self.address = address
        self.label = label
        self.value = value
    }
}

/// Ein gespeichertes „Was wäre wenn“-Szenario.
public struct SavedScenario: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var changes: [ScenarioChange]
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, changes: [ScenarioChange], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.changes = changes
        self.createdAt = createdAt
    }
}

/// Alles, was die App zu einem Satz von Eingaben anzeigt – fertig berechnet.
public struct PlanSnapshot: Sendable {
    public let dashboard: [ReportBlock]
    public let monteCarlo: [ReportBlock]
    public let years: YearTable?
    public let metrics: PlanMetrics
    /// Zeitstrahl: Arbeitsende, Rentenbeginne, Einmalzahlungen, Zieljahr.
    public let timeline: [TimelineEvent]
    /// Zahlen für die Grafiken der Übersicht.
    public let charts: PlanChartData
    /// Aktuelle Werte aller Eingabezellen.
    public let inputValues: [CellKey: Value]
    /// Rechenzeit in Sekunden.
    public let duration: Double
}

/// Die importierte Rentenplanung: übersetzte Arbeitsmappe plus erkannte Eingaben.
public struct PlanDocument: Sendable {
    public static let dashboardSheet = "Dashboard"
    public static let monteCarloSheet = "Monte Carlo"
    public static let guideSheet = "Anleitung"
    public static let changeLogSheet = "Change-Log"

    public let workbook: WorkbookModel
    public let inputs: [InputItem]

    public init(workbook: WorkbookModel) {
        self.workbook = workbook
        self.inputs = PlanInputs.items(in: workbook)
    }

    public static func load(data: Data) throws -> PlanDocument {
        PlanDocument(workbook: try WorkbookLoader.load(data: data))
    }

    public var hasDashboard: Bool { workbook.sheetIndex(PlanDocument.dashboardSheet) != nil }
    public var hasMonteCarlo: Bool { workbook.sheetIndex(PlanDocument.monteCarloSheet) != nil }

    /// Übersetzt gespeicherte Änderungen in Zell-Überschreibungen (unbekannte Zellen werden übergangen).
    public func overrides(for changes: [ScenarioChange]) -> [CellKey: Value] {
        var result: [CellKey: Value] = [:]
        for change in changes {
            guard let sheet = workbook.sheetIndex(change.sheet), let address = CellAddress(change.address) else { continue }
            result[CellKey(sheet: sheet, row: address.row, column: address.column)] = change.value
        }
        return result
    }

    public func changes(for overrides: [CellKey: Value]) -> [ScenarioChange] {
        overrides.keys.sorted().compactMap { key in
            guard workbook.sheets.indices.contains(key.sheet), let value = overrides[key] else { return nil }
            let label = inputs.first { $0.key == key }?.label ?? key.a1
            return ScenarioChange(sheet: workbook.sheets[key.sheet].name, address: key.a1, label: label, value: value)
        }
    }

    /// Berechnet alle Anzeigen für einen Satz von Eingaben. Läuft lange Rechenketten rekursiv –
    /// deshalb auf einem Thread mit großem Stack ausführen (siehe `CalculationWorker`).
    public func snapshot(overrides: [CellKey: Value] = [:], includeMonteCarlo: Bool = true) -> PlanSnapshot {
        let start = Date()
        let calculation = Calculation(workbook: workbook, overrides: overrides)
        let table = YearTable.build(calculation: calculation)
        let metrics = PlanMetrics.compute(calculation, table: table)
        let dashboard = SheetReport.blocks(sheet: PlanDocument.dashboardSheet, calculation: calculation)
        let monteCarlo = includeMonteCarlo
            ? SheetReport.blocks(sheet: PlanDocument.monteCarloSheet, calculation: calculation) : []
        var values: [CellKey: Value] = [:]
        for item in inputs { values[item.key] = calculation.value(item.key) }
        let timeline = table.map { PlanTimeline.events(table: $0, metrics: metrics, calculation: calculation) } ?? []
        let charts = PlanChartData.build(table: table, monteCarlo: monteCarlo, metrics: metrics, timeline: timeline)
        return PlanSnapshot(dashboard: dashboard, monteCarlo: monteCarlo, years: table, metrics: metrics,
                            timeline: timeline, charts: charts, inputValues: values,
                            duration: Date().timeIntervalSince(start))
    }
}

/// Führt Berechnungen nacheinander auf einem eigenen Thread mit großem Stack aus.
/// Formeln wie die Monte-Carlo-Rechnung bilden lange Ketten (Jahr für Jahr, Pfad für Pfad), die
/// rekursiv ausgewertet werden; der Standard-Stack von Hintergrund-Threads (512 KB) reicht dafür nicht.
public final class CalculationWorker: @unchecked Sendable {
    private let condition = NSCondition()
    private var jobs: [() -> Void] = []

    public init(stackSize: Int = 64 << 20) {
        let thread = Thread { [unowned self] in self.loop() }
        thread.stackSize = stackSize
        thread.name = "Rentenplanung-Berechnung"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func loop() {
        while true {
            condition.lock()
            while jobs.isEmpty { condition.wait() }
            let job = jobs.removeFirst()
            condition.unlock()
            job()
        }
    }

    private func enqueue(_ job: @escaping () -> Void) {
        condition.lock()
        jobs.append(job)
        condition.signal()
        condition.unlock()
    }

    /// Führt `work` auf dem Rechen-Thread aus und liefert das Ergebnis.
    public func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            enqueue { continuation.resume(returning: work()) }
        }
    }

    public func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            enqueue {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
