import Foundation
import Observation
import RetirementCore

private struct LoadedPlan: Sendable {
    let document: PlanDocument
    let snapshot: PlanSnapshot
}

private struct PlanExtras: Sendable {
    let consistency: ConsistencyReport
    let log: [LogEntry]
    let guide: [TextParagraph]
    let changeLog: [TextParagraph]
}

/// Zentrale App-Daten: importierte Arbeitsmappe, Berechnungen (Datei-Stand und mit geänderten Eingaben) und gespeicherte Stände.
@MainActor
@Observable
final class PlanStore {
    private(set) var document: PlanDocument?
    /// Ergebnisse mit den Werten aus der Datei.
    private(set) var base: PlanSnapshot?
    /// Ergebnisse mit geänderten Eingaben (`nil`, solange nichts geändert ist).
    private(set) var scenario: PlanSnapshot?
    private(set) var consistency: ConsistencyReport?
    private(set) var logEntries: [LogEntry] = []
    private(set) var guide: [TextParagraph] = []
    private(set) var changeLog: [TextParagraph] = []
    private(set) var isLoading = false
    private(set) var isCalculating = false
    /// Geänderte Eingabezellen und ihre neuen Werte.
    private(set) var overrides: [CellKey: Value] = [:]
    /// Zählt jede Änderung der Eingaben (für Analysen, die neu rechnen müssen).
    private(set) var revision = 0
    var errorMessage: String?
    /// Per „Öffnen mit“ empfangene Datei, die nach dem Entsperren importiert wird.
    var pendingImport: URL?

    var savedScenarios: [SavedScenario] = [] {
        didSet { persistScenarios() }
    }

    private let worker = CalculationWorker()
    private var recalculation: Task<Void, Never>?

    var hasPlan: Bool { document != nil }
    var hasChanges: Bool { !overrides.isEmpty }
    /// Ergebnisse, die gerade gelten: mit Änderungen, sonst aus der Datei.
    var current: PlanSnapshot? { scenario ?? base }
    var importedAt: Date? { document?.workbook.importedAt }
    var persons: [String] { base?.years?.persons ?? [] }

    // MARK: - Laden & Import

    func loadStoredPlan() async {
        guard document == nil, !isLoading else { return }
        do {
            SecureStorage.removeLegacyFiles()
            guard let data = try SecureStorage.read(SecureStorage.workbookFile) else { return }
            try await apply(data: data)
            if let stored = try SecureStorage.read(SecureStorage.scenariosFile) {
                savedScenarios = (try? JSONDecoder().decode([SavedScenario].self, from: stored)) ?? []
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importWorkbook(from url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            try await apply(data: data)
            try SecureStorage.write(data, to: SecureStorage.workbookFile)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// iOS legt per „Öffnen mit“ empfangene Dateien als Kopie im Ordner „Inbox“ ab – nach dem Import löschen,
    /// damit keine ungeschützte Kopie liegen bleibt.
    func removeInboxCopy(_ url: URL) {
        guard url.path.contains("/Inbox/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func apply(data: Data) async throws {
        isLoading = true
        defer { isLoading = false }
        let loaded = try await worker.run { () throws -> LoadedPlan in
            let document = try PlanDocument.load(data: data)
            return LoadedPlan(document: document, snapshot: document.snapshot())
        }
        let document = loaded.document
        // Geänderte Eingaben auf die (neue) Datei übertragen – gleiche Zellen. Beim App-Start aus dem Speicher.
        var previousChanges = self.document.map { $0.changes(for: overrides) } ?? []
        if self.document == nil, let stored = try? SecureStorage.read(SecureStorage.changesFile),
           let changes = try? JSONDecoder().decode([ScenarioChange].self, from: stored) {
            previousChanges = changes
        }
        self.document = document
        base = loaded.snapshot
        scenario = nil
        overrides = document.overrides(for: previousChanges).filter { key, value in
            document.inputs.first { $0.key == key }.map { $0.original != value } ?? false
        }
        revision += 1
        persistChanges()
        if !overrides.isEmpty { scheduleRecalculation(immediately: true) }

        // Abgleich mit der Datei und Textblätter im Hintergrund
        let extras = await worker.run { () -> PlanExtras in
            let calculation = Calculation(workbook: document.workbook)
            return PlanExtras(consistency: ConsistencyCheck.run(document.workbook, calculation: calculation),
                              log: PlanTables.updatesLog(calculation: calculation),
                              guide: PlanTables.paragraphs(sheet: PlanDocument.guideSheet, calculation: calculation),
                              changeLog: PlanTables.paragraphs(sheet: PlanDocument.changeLogSheet, calculation: calculation))
        }
        consistency = extras.consistency
        logEntries = extras.log
        guide = extras.guide
        changeLog = extras.changeLog
    }

    func deleteAllData() {
        try? SecureStorage.deleteAll()
        recalculation?.cancel()
        document = nil
        base = nil
        scenario = nil
        consistency = nil
        logEntries = []
        guide = []
        changeLog = []
        overrides = [:]
        savedScenarios = []
        revision += 1
    }

    // MARK: - Eingaben ändern

    /// Aktueller Wert einer Eingabe (geändert oder aus der Datei).
    func value(of item: InputItem) -> Value {
        overrides[item.key] ?? item.original
    }

    func isChanged(_ item: InputItem) -> Bool { overrides[item.key] != nil }

    func setValue(_ value: Value, for item: InputItem) {
        if value == item.original {
            guard overrides[item.key] != nil else { return }
            overrides[item.key] = nil
        } else {
            guard overrides[item.key] != value else { return }
            overrides[item.key] = value
        }
        revision += 1
        scheduleRecalculation()
    }

    func reset(_ item: InputItem) {
        guard overrides[item.key] != nil else { return }
        overrides[item.key] = nil
        revision += 1
        scheduleRecalculation(immediately: true)
    }

    func resetAll() {
        guard !overrides.isEmpty else { return }
        overrides = [:]
        revision += 1
        scheduleRecalculation(immediately: true)
    }

    var changedItems: [InputItem] {
        document?.inputs.filter { overrides[$0.key] != nil } ?? []
    }

    /// Rechnet nach einer kurzen Pause neu (mehrere schnelle Änderungen ergeben nur eine Rechnung).
    private func scheduleRecalculation(immediately: Bool = false) {
        persistChanges()
        recalculation?.cancel()
        guard let document else { return }
        guard !overrides.isEmpty else {
            scenario = nil
            isCalculating = false
            return
        }
        let overrides = overrides
        isCalculating = true
        recalculation = Task { [worker] in
            if !immediately {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            let snapshot = await worker.run { document.snapshot(overrides: overrides) }
            if Task.isCancelled { return }
            self.scenario = snapshot
            self.isCalculating = false
        }
    }

    // MARK: - Analysen

    /// Führt eine Analyse mit den aktuellen Eingaben auf dem Rechen-Thread aus.
    func analyze<T: Sendable>(_ work: @escaping @Sendable (PlanDocument, [CellKey: Value]) -> T) async -> T? {
        guard let document else { return nil }
        let overrides = overrides
        return await worker.run { work(document, overrides) }
    }

    // MARK: - Szenarien

    func saveCurrentScenario(named name: String) {
        guard let document, !overrides.isEmpty else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        savedScenarios.append(SavedScenario(name: trimmed.isEmpty ? "Szenario \(savedScenarios.count + 1)" : trimmed,
                                            changes: document.changes(for: overrides)))
    }

    func load(_ saved: SavedScenario) {
        guard let document else { return }
        overrides = document.overrides(for: saved.changes)
        revision += 1
        scheduleRecalculation(immediately: true)
    }

    /// Merkt sich die geänderten Eingaben verschlüsselt auf dem Gerät.
    private func persistChanges() {
        guard let document else { return }
        if let data = try? JSONEncoder().encode(document.changes(for: overrides)) {
            try? SecureStorage.write(data, to: SecureStorage.changesFile)
        }
    }

    private func persistScenarios() {
        guard document != nil, let data = try? JSONEncoder().encode(savedScenarios) else { return }
        try? SecureStorage.write(data, to: SecureStorage.scenariosFile)
    }
}
