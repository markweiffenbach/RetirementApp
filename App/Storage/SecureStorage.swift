import Foundation

/// Speichert die importierte Excel-Datei und gespeicherte Szenarien ausschließlich lokal im App-Container.
///
/// - Dateien werden mit `NSFileProtectionComplete` geschrieben: iOS verschlüsselt sie mit einem Schlüssel,
///   der nur bei entsperrtem Gerät verfügbar ist.
/// - Der Ordner ist vom iCloud-/iTunes-Backup ausgeschlossen, damit keine Kopie das Gerät verlässt.
/// - Die App enthält keinerlei Netzwerk-Code.
enum SecureStorage {
    static let workbookFile = "plan.xlsx"
    static let scenariosFile = "scenarios.json"

    static var directory: URL {
        get throws {
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
            var folder = base.appendingPathComponent("Private", isDirectory: true)
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: [.protectionKey: FileProtectionType.complete])
            }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            return folder
        }
    }

    static func write(_ data: Data, to name: String) throws {
        let url = try directory.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        var fileURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try fileURL.setResourceValues(values)
    }

    static func read(_ name: String) throws -> Data? {
        let url = try directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    /// Löscht alle gespeicherten Daten unwiderruflich.
    static func deleteAll() throws {
        let folder = try directory
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        // Temporäre Kopien vom Datei-Import ebenfalls entfernen
        let temp = FileManager.default.temporaryDirectory
        if let items = try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) {
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
    }
}
