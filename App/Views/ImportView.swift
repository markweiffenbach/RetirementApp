import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let xlsx = UTType("org.openxmlformats.spreadsheetml.sheet") ?? .spreadsheet
}

struct ImportView: View {
    @Environment(PlanStore.self) private var store
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: "tablecells.badge.ellipsis")
                        .font(.system(size: 56))
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)

                    Text("Rentenplanung importieren")
                        .font(.title.bold())
                        .frame(maxWidth: .infinity)

                    Text("Wählt eure Rentenplanung als Excel-Datei (.xlsx) aus der Dateien-App – etwa aus Google Drive oder iCloud Drive. Die App liest alle Formeln und rechnet sie selbst auf dem iPhone nach – genau wie Google Sheets bzw. Excel.")
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Daten bleiben nur auf diesem Gerät", systemImage: "iphone")
                        Label("Verschlüsselt durch iOS (Datenschutzklasse „Complete“)", systemImage: "lock.fill")
                        Label("Kein Upload, kein Server, keine Analyse-Tools", systemImage: "wifi.slash")
                        Label("Vom iCloud-Backup ausgeschlossen", systemImage: "icloud.slash")
                    }
                    .font(.subheadline)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))

                    if let error = store.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }

                    Button {
                        showImporter = true
                    } label: {
                        Label("Excel-Datei auswählen", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(store.isLoading)

                    if store.isLoading {
                        ProgressView("Datei wird gelesen und berechnet …")
                            .frame(maxWidth: .infinity)
                    }

                    Text("Tipp: Aus Google Sheets: ⋮ → Teilen und exportieren → Kopie senden → Microsoft Excel (.xlsx) → „Rente“ wählen. Bei einer neuen Version einfach erneut importieren.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .workbookImporter(isPresented: $showImporter)
    }
}

extension View {
    func workbookImporter(isPresented: Binding<Bool>) -> some View {
        modifier(WorkbookImporter(isPresented: isPresented))
    }
}

struct WorkbookImporter: ViewModifier {
    @Environment(PlanStore.self) private var store
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $isPresented, allowedContentTypes: [.xlsx]) { result in
            switch result {
            case .success(let url):
                Task { await store.importWorkbook(from: url) }
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
    }
}
