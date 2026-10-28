import Foundation
import LocalAuthentication
import Observation

/// App-Sperre: Zugang nur nach Face ID / Touch ID oder Gerätecode.
@MainActor
@Observable
final class AppLock {
    private(set) var isUnlocked = false
    private(set) var message: String?
    private var isAuthenticating = false
    private var didAutoPrompt = false

    func lock() {
        isUnlocked = false
        didAutoPrompt = false
    }

    /// Fragt einmal pro Sperrvorgang automatisch nach Face ID (danach nur noch per Button),
    /// damit ein Abbrechen nicht sofort die nächste Abfrage auslöst.
    func autoUnlockIfNeeded() async {
        guard !didAutoPrompt else { return }
        didAutoPrompt = true
        await unlock()
    }

    func unlock() async {
        guard !isUnlocked, !isAuthenticating else { return }
        #if targetEnvironment(simulator)
        isUnlocked = true
        return
        #else
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        context.localizedCancelTitle = "Abbrechen"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            message = "Bitte zuerst in den iPhone-Einstellungen einen Gerätecode und Face ID einrichten. "
                + "Ohne Gerätecode werden die Daten nicht angezeigt."
            return
        }
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                           localizedReason: "Zugriff auf eure Rentenplanung")
            isUnlocked = success
            message = success ? nil : "Entsperren fehlgeschlagen."
        } catch {
            message = "Entsperren abgebrochen."
        }
        #endif
    }

    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Gerätecode"
        }
    }
}
