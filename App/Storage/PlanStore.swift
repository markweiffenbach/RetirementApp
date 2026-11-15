import Foundation
import Observation
import RetirementCore

/// Zentrale App-Daten: der importierte Plan, die aktuellen Eingaben und das Ergebnis daraus.
///
/// Es gibt nur einen Plan: Die Eingaben starten mit den Werten aus der Excel-Datei, lassen sich im Reiter
/// „Eingaben“ verstellen und bleiben gespeichert. Alle Ansichten rechnen mit den aktuellen Eingaben.
@MainActor
@Observable
final class PlanStore {
    private(set) var plan: PlanData?
    private(set) var inputs: ModelInputs?
    private(set) var validation: ValidationReport?
    private(set) var result: SimulationResult?
    private(set) var earliestWorkStop: Int?
    private(set) var maxMonthlyNeed: Double = 0
    private(set) var isLoading = false
    var errorMessage: String?
    var showNominal = false
    /// Per „Öffnen mit“ empfangene Datei, die nach dem Entsperren importiert wird.
    var pendingImport: URL?

    /// Die aktuellen Eingaben. Jede Änderung rechnet alles neu und wird gespeichert.
    var scenario: Scenario? {
        didSet {
            guard scenario != oldValue else { return }
            recalculate()
            persistScenario()
        }
    }

    var hasPlan: Bool { plan != nil }
    var personA: String { plan?.personA ?? "Person A" }
    var personB: String { plan?.personB ?? "Person B" }

    /// `true`, wenn die Eingaben vom Stand der Excel-Datei abweichen.
    var isModified: Bool {
        guard let scenario, let inputs else { return false }
        return scenario != inputs.baseScenario
    }

    // MARK: - Laden & Import

    func loadStoredPlan() async {
        guard plan == nil else { return }
        do {
            guard let data = try SecureStorage.read(SecureStorage.workbookFile) else { return }
            SecureStorage.removeLegacyFiles()
            // Gespeicherte Eingaben weiterverwenden, sofern sie zu dieser App-Version passen
            var stored: Scenario?
            if let saved = try? SecureStorage.read(SecureStorage.inputsFile) {
                stored = try? JSONDecoder().decode(Scenario.self, from: saved)
            }
            try await apply(data: data, stored: stored)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importWorkbook(from url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            // Eine neu importierte Datei ist der neue Stand: Die Eingaben starten wieder mit ihren Werten
            try await apply(data: data, stored: nil)
            try SecureStorage.write(data, to: SecureStorage.workbookFile)
            persistScenario()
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

    private func apply(data: Data, stored: Scenario?) async throws {
        isLoading = true
        defer { isLoading = false }
        let (plan, inputs) = try await Task.detached(priority: .userInitiated) {
            let plan = try PlanImporter.load(data: data)
            return (plan, try ModelInputs(plan: plan))
        }.value
        self.plan = plan
        self.inputs = inputs
        validation = ValidationReport.compare(plan: plan, inputs: inputs)
        var start = stored ?? inputs.baseScenario
        start.stress = nil
        scenario = start
        recalculate()
    }

    func deleteAllData() {
        try? SecureStorage.deleteAll()
        plan = nil
        inputs = nil
        validation = nil
        scenario = nil
        result = nil
        earliestWorkStop = nil
        maxMonthlyNeed = 0
    }

    // MARK: - Eingaben

    /// Setzt alle Eingaben auf den Stand der Excel-Datei zurück.
    func resetToWorkbook() {
        scenario = inputs?.baseScenario
    }

    private func recalculate() {
        guard let inputs, let scenario else {
            result = nil
            earliestWorkStop = nil
            maxMonthlyNeed = 0
            return
        }
        result = Simulator.run(inputs, scenario: scenario)
        earliestWorkStop = RetirementFinder.earliestFeasibleYear(inputs, scenario: scenario)
        maxMonthlyNeed = SustainableSpending.maxMonthlyNeed(inputs, scenario: scenario)
    }

    private func persistScenario() {
        guard plan != nil, let scenario, let data = try? JSONEncoder().encode(scenario) else { return }
        try? SecureStorage.write(data, to: SecureStorage.inputsFile)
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
