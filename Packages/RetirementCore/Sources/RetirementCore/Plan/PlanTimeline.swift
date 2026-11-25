import Foundation

/// Ereignis im Zeitstrahl (Arbeitsende, Rentenbeginn, Kapitalauszahlung …).
public struct TimelineEvent: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable {
        case workStop, pension, workAccount, capital, inheritance, property, target, depleted
    }

    public var id: String { "\(year)-\(kind.rawValue)-\(title)" }
    public let year: Int
    public let kind: Kind
    public let title: String
}

/// Leitet den Zeitstrahl aus dem Blatt „Simulation“ ab:
/// - laufende Einnahmen (Spalten zwischen „Gehalt“ und der ersten „Kapital …“-Spalte): erstes Jahr mit Betrag
/// - Einmalzahlungen (ab „Kapital …“ bis vor die erste „… brutto“-Summenspalte): jedes Jahr mit Betrag
/// - Arbeitsende, Zieljahr und – falls es vorher passiert – das Jahr, in dem das Depot leer ist.
public enum PlanTimeline {
    public static func events(table: YearTable, metrics: PlanMetrics, calculation: Calculation) -> [TimelineEvent] {
        var events: [TimelineEvent] = []
        let headers = table.headers.map { $0.lowercased() }
        let first = table.rows.first?.year ?? 0

        if let workStop = metrics.workStopYear {
            events.append(TimelineEvent(year: workStop, kind: .workStop, title: "Arbeitsende"))
        }

        if let salary = headers.firstIndex(where: { $0.contains("gehalt") }),
           let lumpStart = headers.indices.first(where: { $0 > salary && headers[$0].hasPrefix("kapital") }) {
            let lumpEnd = headers.indices.first { $0 > lumpStart && headers[$0].contains("brutto") } ?? headers.count

            // Laufende Einnahmen: Beginn (und – bei nur einem Jahr – Auszahlung auf einmal)
            for column in (salary + 1)..<lumpStart {
                let name = cleanName(table.headers[column])
                let paid = table.rows.filter { ($0.cells[column].number ?? 0) > 0.5 }
                guard let start = paid.first, start.year > first || paid.count < table.rows.count else { continue }
                let isWorkAccount = headers[column].contains("zeitwertkonto")
                if paid.count == 1 {
                    events.append(TimelineEvent(year: start.year, kind: isWorkAccount ? .workAccount : .capital,
                                                title: "\(name): Auszahlung auf einmal (\(compact(start.cells[column].number ?? 0)) vor Steuern)"))
                    continue
                }
                // Monatsbetrag aus dem ersten vollen Jahr (das erste kann anteilig sein)
                let full = paid.count > 1 ? paid[1] : start
                let monthly = (full.cells[column].number ?? 0) / 12
                let title = isWorkAccount
                    ? "\(name): Freistellung \(paid.count) Jahre (rund \(euro(monthly)) im Monat brutto)"
                    : "\(name) beginnt (rund \(euro(monthly)) im Monat brutto)"
                events.append(TimelineEvent(year: start.year, kind: isWorkAccount ? .workAccount : .pension, title: title))
            }

            // Einmalzahlungen
            for column in lumpStart..<lumpEnd {
                let name = cleanName(table.headers[column])
                let lower = headers[column]
                let kind: TimelineEvent.Kind = lower.contains("erbe") ? .inheritance
                    : (lower.contains("immobilie") ? .property : .capital)
                for row in table.rows where (row.cells[column].number ?? 0) > 0.5 {
                    events.append(TimelineEvent(year: row.year, kind: kind,
                                                title: "\(name): \(compact(row.cells[column].number ?? 0))"
                                                    + (kind == .capital ? " vor Steuern" : "")))
                }
            }
        }

        if let target = metrics.targetYear {
            let age = calculation.value(named: "ZielAlter")?.number.map { " (Alter \(Int($0)))" } ?? ""
            events.append(TimelineEvent(year: target, kind: .target, title: "Ziel: Bis hier soll das Geld reichen\(age)"))
        }
        if let empty = metrics.depletionYear, empty <= (metrics.targetYear ?? empty) {
            events.append(TimelineEvent(year: empty, kind: .depleted, title: "Depot leer"))
        }

        let order: [TimelineEvent.Kind] = [.workAccount, .workStop, .pension, .capital, .inheritance, .property,
                                           .depleted, .target]
        return events.sorted {
            ($0.year, order.firstIndex(of: $0.kind) ?? 0) < ($1.year, order.firstIndex(of: $1.kind) ?? 0)
        }
    }

    /// „Kapital Versorgungskonten (SAP, Fioneer)“ bleibt, „Zeitwertkonto brutto“ → „Zeitwertkonto“.
    static func cleanName(_ header: String) -> String {
        var name = header.trimmingCharacters(in: .whitespaces)
        for suffix in [" brutto", " netto"] where name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        return name
    }

    static func compact(_ value: Double) -> String {
        if abs(value) >= 1_000_000 {
            return NumberFormat.format(value / 1_000_000, code: "0.00") + " Mio. €"
        }
        if abs(value) >= 10_000 {
            return NumberFormat.format(value / 1_000, code: "#,##0") + " Tsd. €"
        }
        return NumberFormat.format(value, code: "#,##0") + " €"
    }

    static func euro(_ value: Double) -> String {
        NumberFormat.format((value / 10).rounded() * 10, code: "#,##0") + " €"
    }
}
