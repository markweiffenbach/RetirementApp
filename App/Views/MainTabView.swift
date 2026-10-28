import SwiftUI

struct MainTabView: View {
    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Übersicht", systemImage: "chart.pie.fill") }
            SimulationView()
                .tabItem { Label("Was wäre wenn", systemImage: "slider.horizontal.3") }
            AnalysisView()
                .tabItem { Label("Analysen", systemImage: "waveform.path.ecg") }
            YearsView()
                .tabItem { Label("Jahre", systemImage: "list.bullet.rectangle") }
            DataView()
                .tabItem { Label("Daten", systemImage: "doc.text.magnifyingglass") }
        }
    }
}
