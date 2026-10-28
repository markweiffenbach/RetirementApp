import SwiftUI

@main
struct RentenplanungApp: App {
    @State private var store = PlanStore()
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(lock)
        }
        .onChange(of: scenePhase) { _, phase in
            // Beim Verlassen der App sofort sperren
            if phase == .background { lock.lock() }
        }
    }
}

struct RootView: View {
    @Environment(PlanStore.self) private var store
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if !lock.isUnlocked {
                LockView()
            } else if store.hasPlan {
                MainTabView()
            } else {
                ImportView()
            }

            // Sichtschutz im App-Umschalter und bei eingeblendeten Systemdialogen
            if scenePhase != .active && lock.isUnlocked {
                PrivacyShield()
            }
        }
        .task(id: lock.isUnlocked) {
            if lock.isUnlocked { await store.loadStoredPlan() }
        }
        .onOpenURL { url in
            // Datei über „Öffnen mit“ / „Kopie senden“ erhalten – Import erst nach dem Entsperren
            store.pendingImport = url
        }
        .task(id: PendingImportTrigger(unlocked: lock.isUnlocked, url: store.pendingImport)) {
            guard lock.isUnlocked, let url = store.pendingImport else { return }
            await store.importWorkbook(from: url)
            store.removeInboxCopy(url)
            store.pendingImport = nil
        }
    }
}

private struct PendingImportTrigger: Equatable {
    let unlocked: Bool
    let url: URL?
}

struct PrivacyShield: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
        }
    }
}

struct LockView: View {
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 72))
                .foregroundStyle(.tint)
            Text("Rentenplanung")
                .font(.largeTitle.bold())
            Text("Eure Daten liegen verschlüsselt nur auf diesem iPhone.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let message = lock.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button {
                Task { await lock.unlock() }
            } label: {
                Label("Mit \(lock.biometryName) entsperren", systemImage: "faceid")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(32)
        .task(id: scenePhase) {
            if scenePhase == .active { await lock.autoUnlockIfNeeded() }
        }
    }
}
