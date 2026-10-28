import Foundation
import Observation
import RetirementCore

/// Ein vom Nutzer gespeichertes Szenario.
struct SavedScenario: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var scenario: Scenario
    var createdAt = Date()
}

/// Zentrale App-Daten: importierter Plan, aktuelles Szenario und Ergebnisse.
@MainActor
@Observable
final class PlanStore {
    private(set) var plan: PlanData?
    private(set) var inputs: ModelInputs?
    private(set) var validation: ValidationReport?
    private(set) var baseResult: SimulationResult?
    private(set) var result: SimulationResult?
    private(set) var earliestWorkStop: Int?
    private(set) var isLoading = false
    var errorMessage: String?
    var showNominal = false
    /// Per „Öffnen mit“ empfangene Datei, die nach dem Entsperren importiert wird.
    var pendingImport: URL?

    var savedScenarios: [SavedScenario] = [] {
        didSet { persistScenarios() }
    }

    /// Das gerade bearbeitete „Was wäre wenn“-Szenario.
    var scenario: Scenario? {
        didSet { recalculate() }
    }

    var hasPlan: Bool { plan != nil }
    var personA: String { plan?.personA ?? "Person A" }
    var personB: String { plan?.personB ?? "Person B" }

    // MARK: - Laden & Import

    func loadStoredPlan() async {
        guard plan == nil else { return }
        do {
            guard let data = try SecureStorage.read(SecureStorage.workbookFile) else { return }
            try await apply(data: data)
            if let scenarioData = try SecureStorage.read(SecureStorage.scenariosFile) {
                savedScenarios = (try? JSONDecoder().decode([SavedScenario].self, from: scenarioData)) ?? []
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
        let (plan, inputs) = try await Task.detached(priority: .userInitiated) {
            let plan = try PlanImporter.load(data: data)
            return (plan, try ModelInputs(plan: plan))
        }.value
        self.plan = plan
        self.inputs = inputs
        validation = ValidationReport.compare(plan: plan, inputs: inputs)
        baseResult = Simulator.run(inputs, scenario: inputs.baseScenario)
        earliestWorkStop = RetirementFinder.earliestFeasibleYear(inputs, scenario: inputs.baseScenario)
        scenario = inputs.baseScenario
    }

    func deleteAllData() {
        try? SecureStorage.deleteAll()
        plan = nil
        inputs = nil
        validation = nil
        baseResult = nil
        result = nil
        earliestWorkStop = nil
        scenario = nil
        savedScenarios = []
    }

    // MARK: - Szenarien

    func resetScenario() {
        scenario = inputs?.baseScenario
    }

    func saveCurrentScenario(named name: String) {
        guard let scenario else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        savedScenarios.append(SavedScenario(name: trimmed.isEmpty ? "Szenario \(savedScenarios.count + 1)" : trimmed,
                                            scenario: scenario))
    }

    func run(_ scenario: Scenario) -> SimulationResult? {
        guard let inputs else { return nil }
        return Simulator.run(inputs, scenario: scenario)
    }

    private func recalculate() {
        guard let inputs, let scenario else {
            result = nil
            return
        }
        result = Simulator.run(inputs, scenario: scenario)
    }

    private func persistScenarios() {
        guard plan != nil, let data = try? JSONEncoder().encode(savedScenarios) else { return }
        try? SecureStorage.write(data, to: SecureStorage.scenariosFile)
    }

    // MARK: - Anzeige real / nominal

    func capital(_ row: YearRow) -> Double {
        showNominal ? row.endCapital * row.nominalCapitalFactor : row.endCapital
    }

    func flow(_ value: Double, in row: YearRow) -> Double {
        showNominal ? value * row.nominalFlowFactor : value
    }

    var valueSuffix: String { showNominal ? "nominal" : "heutige €" }
}
