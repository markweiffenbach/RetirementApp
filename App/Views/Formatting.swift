import Charts
import SwiftUI

enum Fmt {
    static let locale = Locale(identifier: "de_DE")

    static func euro(_ value: Double) -> String {
        value.formatted(.currency(code: "EUR").locale(locale).precision(.fractionLength(0)))
    }

    /// Kurzform für große Beträge, z. B. „1,77 Mio. €“ oder „850 Tsd. €“.
    static func compact(_ value: Double) -> String {
        let magnitude = abs(value)
        if magnitude >= 1_000_000 {
            return (value / 1_000_000).formatted(.number.precision(.fractionLength(2)).locale(locale)) + " Mio. €"
        }
        if magnitude >= 10_000 {
            return (value / 1_000).formatted(.number.precision(.fractionLength(0)).locale(locale)) + " Tsd. €"
        }
        return euro(value)
    }

    static func percent(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.percent.precision(.fractionLength(digits)).locale(locale))
    }

    static func number(_ value: Double, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    static func year(_ year: Int) -> String { String(year) }

    static func date(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.twoDigits).year().locale(locale))
    }

    static func choice(_ is67: Bool) -> String { is67 ? "67 (ohne Abschlag)" : "63 (mit Abschlag)" }
}

extension View {
    /// Jahresachse ohne Tausenderpunkt („2036“ statt „2.036“).
    func yearAxis() -> some View {
        chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if let year = value.as(Int.self) { Text(verbatim: String(year)) }
                }
            }
        }
    }

    /// Euro-Achse in Kurzform.
    func euroAxis() -> some View {
        chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text(verbatim: Fmt.compact(amount)) }
                }
            }
        }
    }
}

/// Kachel für eine Kennzahl.
struct MetricTile: View {
    let title: String
    let value: String
    var detail: String?
    var systemImage: String?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).foregroundStyle(tint)
                }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Text(verbatim: value)
                .font(.title3.weight(.semibold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let detail {
                Text(verbatim: detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Umschalter „heutige €“ / „nominal“.
struct ValueModePicker: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Picker("Darstellung", selection: $store.showNominal) {
            Text("Heutige €").tag(false)
            Text("Nominal").tag(true)
        }
        .pickerStyle(.segmented)
    }
}
