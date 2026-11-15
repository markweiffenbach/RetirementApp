import Foundation

/// Ergebnis für ein Kandidaten-Arbeitsende-Jahr.
public struct WorkStopCandidate: Identifiable, Hashable, Sendable {
    public var id: Int { year }
    public let year: Int
    public let feasible: Bool
    public let endCapital: Double
    public let minCapital: Double
    public let depletionYear: Int?
}

public enum RetirementFinder {
    /// Testet die Arbeitsende-Jahre ab dem Startjahr (Standard: 25 Kandidaten).
    public static func candidates(_ m: ModelInputs, scenario: Scenario, count: Int = 25) -> [WorkStopCandidate] {
        (0..<count).map { offset in
            var s = scenario
            s.workStopYear = m.startYear + offset
            let result = Simulator.run(m, scenario: s)
            return WorkStopCandidate(year: s.workStopYear, feasible: result.isFeasible, endCapital: result.endCapital,
                                     minCapital: result.minUnclampedCapital, depletionYear: result.depletionYear)
        }
    }

    public static func earliestFeasibleYear(_ m: ModelInputs, scenario: Scenario, count: Int = 25) -> Int? {
        candidates(m, scenario: scenario, count: count).first { $0.feasible }?.year
    }
}

/// Höchster Monatsbedarf, bei dem das Depot bis zum Planungshorizont reicht („kein Restvermögen nötig“).
public enum SustainableSpending {
    /// Sucht per Intervallhalbierung den höchsten Monatsbedarf im Ruhestand (heutige €, ohne PKV),
    /// bei dem das Kapital bis zum Planungshorizont des Szenarios nie negativ wird. 0 = selbst ohne Bedarf zu wenig.
    public static func maxMonthlyNeed(_ m: ModelInputs, scenario: Scenario, upperBound: Double = 40_000) -> Double {
        var candidate = scenario
        candidate.monthlyNeed = 0
        guard Simulator.run(m, scenario: candidate).isFeasible else { return 0 }
        var low = 0.0
        var high = upperBound
        for _ in 0..<40 {
            let middle = (low + high) / 2
            candidate.monthlyNeed = middle
            if Simulator.run(m, scenario: candidate).isFeasible { low = middle } else { high = middle }
        }
        return low
    }
}

/// Vergleich der vier Kombinationen aus 63 (mit Abschlag) und 67 (ohne Abschlag).
public struct PensionChoiceOutcome: Identifiable, Hashable, Sendable {
    public var id: String { "\(personA67)-\(personB67)" }
    public let personA67: Bool
    public let personB67: Bool
    public let endCapital: Double
    public let minimumBridgeCapital: Double
    public let feasible: Bool
    public let monthlyNetPensionAtFullRetirement: Double
    /// Höchster Monatsbedarf ab Arbeitsende, bei dem das Depot bis zum Zieljahr reicht.
    public let maxMonthlyNeed: Double
}

public enum PensionChoiceComparison {
    public static func outcomes(_ m: ModelInputs, scenario: Scenario) -> [PensionChoiceOutcome] {
        [(false, false), (false, true), (true, false), (true, true)].map { a67, b67 in
            var s = scenario
            s.personA67 = a67
            s.personB67 = b67
            let result = Simulator.run(m, scenario: s)
            // Erstes Jahr, in dem alle Renten das ganze Jahr laufen (im Startjahr fließt jede Rente nur anteilig)
            let fullYear = max(result.derived.pensionStartA, result.derived.pensionStartB,
                               m.riesterA.startYear, m.ruerupA.startYear, m.dv2A.startYear) + 1
            let row = result.row(min(fullYear, m.endYear))
            return PensionChoiceOutcome(personA67: a67, personB67: b67, endCapital: result.endCapital,
                                        minimumBridgeCapital: result.minimumBridgeCapital, feasible: result.isFeasible,
                                        monthlyNetPensionAtFullRetirement: ((row?.pensionsA ?? 0) + (row?.pensionsB ?? 0)) / 12,
                                        maxMonthlyNeed: SustainableSpending.maxMonthlyNeed(m, scenario: s))
        }
    }
}

/// Reproduzierbarer Zufallszahlengenerator (SplitMix64), damit Ergebnisse stabil bleiben.
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Standardnormalverteilte Zufallszahl (Box-Muller).
    public mutating func nextGaussian() -> Double {
        let u1 = max(Double.random(in: 0..<1, using: &self), 1e-12)
        let u2 = Double.random(in: 0..<1, using: &self)
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }
}

public struct MonteCarloBand: Identifiable, Hashable, Sendable {
    public var id: Int { year }
    public let year: Int
    public let p10: Double
    public let p25: Double
    public let p50: Double
    public let p75: Double
    public let p90: Double
}

public struct MonteCarloResult: Sendable {
    public let runs: Int
    public let successRate: Double
    public let bands: [MonteCarloBand]
    public let medianEndCapital: Double
    public let p10EndCapital: Double
    /// Verteilung des Jahres, in dem das Kapital aufgebraucht ist (nur gescheiterte Läufe).
    public let depletionYears: [Int: Int]
    /// Planungshorizont, auf den sich die Erfolgswahrscheinlichkeit bezieht.
    public let horizonYear: Int
}

/// Monte-Carlo-Simulation: Jahresrenditen schwanken zufällig um die erwartete Rendite.
public enum MonteCarlo {
    public static func run(_ m: ModelInputs, scenario: Scenario, volatility: Double, runs: Int = 1000,
                           seed: UInt64 = 42) -> MonteCarloResult {
        let years = m.endYear - m.startYear + 1
        let horizon = scenario.horizonYear > 0 ? min(scenario.horizonYear, m.endYear) : m.endYear
        guard years > 0, runs > 0 else {
            return MonteCarloResult(runs: 0, successRate: 0, bands: [], medianEndCapital: 0, p10EndCapital: 0,
                                    depletionYears: [:], horizonYear: horizon)
        }
        var generator = SeededGenerator(seed: seed)
        var capitalByYear = Array(repeating: [Double](), count: years)
        for index in capitalByYear.indices { capitalByYear[index].reserveCapacity(runs) }
        var successes = 0
        var depletion: [Int: Int] = [:]
        // Lognormal-Modell: arithmetisches Mittel = erwartete Rendite, Standardabweichung = Volatilität
        let mean = 1 + scenario.nominalReturn
        let sigma2 = log(1 + (volatility * volatility) / (mean * mean))
        let mu = log(mean) - sigma2 / 2
        let sigma = sqrt(sigma2)

        // Im Startjahr zählt nur der Rest des Jahres: Dort schwankt die Rendite entsprechend weniger (σ·√Anteil).
        // Der Rechenkern potenziert die Jahresrendite mit dem Anteil, deshalb wird die Zufallszahl vorab skaliert.
        let firstYearScale = m.startFraction > 0 && m.startFraction < 1 ? 1 / m.startFraction.squareRoot() : 1

        for _ in 0..<runs {
            let returns = (0..<years).map { index in
                exp(mu + sigma * generator.nextGaussian() * (index == 0 ? firstYearScale : 1)) - 1
            }
            var s = scenario
            s.stress = nil
            let result = Simulator.run(m, scenario: s, nominalReturns: returns)
            if result.isFeasible {
                successes += 1
            } else if let year = result.depletionYear {
                depletion[year, default: 0] += 1
            }
            for (index, row) in result.rows.enumerated() where index < years {
                capitalByYear[index].append(row.endCapital)
            }
        }

        func percentile(_ sorted: [Double], _ p: Double) -> Double {
            guard !sorted.isEmpty else { return 0 }
            let position = p * Double(sorted.count - 1)
            let lower = Int(position.rounded(.down))
            let upper = min(sorted.count - 1, lower + 1)
            let fraction = position - Double(lower)
            return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
        }

        let bands = capitalByYear.enumerated().map { index, values -> MonteCarloBand in
            let sorted = values.sorted()
            return MonteCarloBand(year: m.startYear + index, p10: percentile(sorted, 0.10), p25: percentile(sorted, 0.25),
                                  p50: percentile(sorted, 0.50), p75: percentile(sorted, 0.75),
                                  p90: percentile(sorted, 0.90))
        }
        return MonteCarloResult(runs: runs, successRate: Double(successes) / Double(runs), bands: bands,
                                medianEndCapital: bands.last?.p50 ?? 0, p10EndCapital: bands.last?.p10 ?? 0,
                                depletionYears: depletion, horizonYear: horizon)
    }
}

/// Abgleich der App-Rechnung mit den in der Datei gespeicherten Ergebnissen des Blatts „Simulation“.
public struct ValidationReport: Sendable {
    public let comparedYears: Int
    public let maxAbsoluteDeviation: Double
    public let worstYear: Int?

    /// Abweichung unter 1 € gilt als Übereinstimmung (Rundungsrauschen).
    public var matches: Bool { comparedYears > 0 && maxAbsoluteDeviation < 1 }

    public static func compare(plan: PlanData, inputs: ModelInputs) -> ValidationReport {
        let result = Simulator.run(inputs, scenario: inputs.baseScenario)
        var worst: (Int, Double)?
        var count = 0
        for row in result.rows {
            guard let excel = plan.excelRealCapital[row.year] else { continue }
            count += 1
            let deviation = abs(excel - row.endCapital)
            if worst == nil || deviation > worst!.1 { worst = (row.year, deviation) }
        }
        return ValidationReport(comparedYears: count, maxAbsoluteDeviation: worst?.1 ?? 0, worstYear: worst?.0)
    }
}
