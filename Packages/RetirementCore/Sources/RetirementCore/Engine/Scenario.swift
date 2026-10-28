import Foundation

/// Ein Börsencrash für den Stresstest: In den Jahren `startYear ..< startYear + duration`
/// gilt statt der erwarteten die angegebene nominale Rendite.
public struct StressTest: Codable, Hashable, Sendable {
    public var startYear: Int
    public var duration: Int
    public var crashReturn: Double

    public init(startYear: Int, duration: Int, crashReturn: Double) {
        self.startYear = startYear
        self.duration = duration
        self.crashReturn = crashReturn
    }

    public func applies(to year: Int) -> Bool {
        duration > 0 && year >= startYear && year < startYear + duration
    }
}

/// Die Stellschrauben einer Simulation („Was wäre, wenn …“).
public struct Scenario: Codable, Hashable, Sendable {
    public var workStopYear: Int
    public var nominalReturn: Double
    public var inflation: Double
    public var monthlyNeed: Double
    public var annualNeedWorkPhase: Double
    public var etfMonthly: Double
    public var initialCapital: Double
    public var personA67: Bool
    public var personB67: Bool
    public var stress: StressTest?

    public init(workStopYear: Int, nominalReturn: Double, inflation: Double, monthlyNeed: Double,
                annualNeedWorkPhase: Double, etfMonthly: Double, initialCapital: Double, personA67: Bool,
                personB67: Bool, stress: StressTest? = nil) {
        self.workStopYear = workStopYear
        self.nominalReturn = nominalReturn
        self.inflation = inflation
        self.monthlyNeed = monthlyNeed
        self.annualNeedWorkPhase = annualNeedWorkPhase
        self.etfMonthly = etfMonthly
        self.initialCapital = initialCapital
        self.personA67 = personA67
        self.personB67 = personB67
        self.stress = stress
    }

    public var realReturn: Double { (1 + nominalReturn) / (1 + inflation) - 1 }
}

/// Ein Rentenbaustein zur Anzeige (Monatswerte in heutigen €).
public struct PensionComponent: Identifiable, Hashable, Sendable {
    public var id: String { "\(person)|\(name)" }
    public let person: String
    public let name: String
    public let startYear: Int
    public let monthlyGross: Double
    public let netFactor: Double
    public let indexation: Double

    public var monthlyNet: Double { monthlyGross * netFactor }
}

/// Szenarioabhängige Größen – entspricht den berechneten Zeilen im Blatt „Assumptions“.
public struct DerivedValues: Sendable {
    public var azkGrossTotal: Double
    public var azkAnnualNet: Double
    public var azkReleaseAllowed: Bool
    public var pensionStartA: Int
    public var pensionStartB: Int
    public var pointsA: Double
    public var pointsB: Double
    public var statutoryA: Double
    public var statutoryB: Double
    public var accessFactorA: Double
    public var accessFactorB: Double
    public var netFactorStatutoryA: Double
    public var netFactorStatutoryB: Double
    public var pkvSubsidyA: Double
    public var pkvSubsidyB: Double
    public var bavB: Double
    public var riesterAEffective: Double
    public var ruerupAEffective: Double
    public var lumpTax: Double
    public var lumpNet: Double

    public init(inputs m: ModelInputs, scenario s: Scenario) {
        let w = s.workStopYear
        azkGrossTotal = m.azkBalance + m.azkSalaryBase * m.azkContributionRate
            * Double(max(0, w - m.azkContributionStartYear))
        azkAnnualNet = azkGrossTotal / Double(m.azkYears) * m.azkNetFactor
        azkReleaseAllowed = Double(w) >= Double(m.personA.birthYear) + m.azkReleaseMinAge

        let a = m.personA
        let b = m.personB
        pensionStartA = s.personA67 ? a.pensionStart67 : a.pensionStart63
        pensionStartB = s.personB67 ? b.pensionStart67 : b.pensionStart63

        // Person B: Entgeltpunkte bis zum Arbeitsende (im Arbeitsende-Jahr fließt kein Gehalt mehr)
        let monthsEarlyB = Double((b.pensionStart67 - b.pensionStart63) * 12)
        pointsB = b.points2025 + b.pointsPerYear * Double(max(0, w - 1 - 2025))
        accessFactorB = s.personB67 ? 1 : 1 - m.deductionPerMonth * monthsEarlyB
        statutoryB = pointsB * b.pensionValue * accessFactorB

        // Person A: Beschäftigungspunkte + Punkte aus der AZK-Freistellung
        let monthsEarlyA = Double((a.pensionStart67 - a.pensionStart63) * 12)
        let employmentPoints = a.points2025 + a.pointsPerYear * Double(max(0, w - 1 - 2025))
        let azkEarningsPerYear = min(azkGrossTotal / Double(m.azkYears), m.pensionCeiling)
        let releaseMonths = (azkReleaseAllowed ? 1.0 : 0.0) * Double(min(m.azkYears * 12,
            max(0, (pensionStartA - w) * 12 + m.pensionStartMonthA - 1)))
        let azkPoints = (m.azkPointsEnabled ? 1.0 : 0.0) * releaseMonths / 12 * azkEarningsPerYear
            / max(1, m.averageEarnings)
        pointsA = employmentPoints + azkPoints
        accessFactorA = s.personA67 ? 1 : 1 - m.deductionPerMonth * monthsEarlyA
        statutoryA = pointsA * a.pensionValue * accessFactorA

        pkvSubsidyA = min(a.pkvMonthly * 12, m.pkvSubsidyRate * statutoryA * 12)
        pkvSubsidyB = min(b.pkvMonthly * 12, m.pkvSubsidyRate * statutoryB * 12)

        // Besteuerungsanteil der gesetzlichen Rente nach Rentenbeginn-Jahr (§22 EStG)
        let taxShareA = min(1, 0.825 + 0.005 * Double(pensionStartA - 2023))
        let taxShareB = min(1, 0.825 + 0.005 * Double(pensionStartB - 2023))
        netFactorStatutoryA = 1 - taxShareA * m.retireeTaxRate
        netFactorStatutoryB = 1 - taxShareB * m.retireeTaxRate

        // Betriebsrente B: Interpolation zwischen Ist-Stand und Prognose, Abschlag bei vorgezogenem Bezug
        let span = m.bavBForecastYear - m.bavB2025Year
        let interpolated = span == 0 ? m.bavB2025
            : m.bavB2025 + (m.bavBForecast - m.bavB2025) * (Double(w) - m.bavB2025Year) / span
        let bavFactor = s.personB67 ? 1 : 1 - min(m.bavMaxDeduction, m.deductionPerMonth * monthsEarlyB)
        bavB = interpolated * bavFactor

        // Riester/Rürup: nach dem Arbeitsende beitragsfrei – Rente wächst nur anteilig
        let yearsPaid = Double(max(0, w - m.startYear))
        riesterAEffective = m.riesterA.monthlyGross - m.riesterDeltaA * max(0, 1 - yearsPaid / m.riesterYearsA)
        ruerupAEffective = m.ruerupA.monthlyGross - m.ruerupDeltaA * max(0, 1 - yearsPaid / m.ruerupYearsA)

        // Einmalzahlung Direktversicherung (§40b-Altvertrag): Steuer als Differenz im Auszahlungsjahr
        let householdA = (statutoryA * taxShareA + m.bavA.monthlyGross + riesterAEffective + ruerupAEffective
            + m.dv2A.monthlyGross) * 12
        let householdB = (statutoryB * taxShareB + bavB + m.privateB.monthlyGross + m.riesterB.monthlyGross) * 12
        let household = householdA + householdB
        lumpTax = (m.tariff.splittingTax(household + m.lumpTaxableShare) - m.tariff.splittingTax(household))
            * (1 + m.solidarity)
        lumpNet = m.lumpGross - lumpTax
    }

    public func components(inputs m: ModelInputs) -> [PensionComponent] {
        let a = m.personA.name
        let b = m.personB.name
        return [
            PensionComponent(person: a, name: "Gesetzliche Rente", startYear: pensionStartA, monthlyGross: statutoryA,
                             netFactor: netFactorStatutoryA, indexation: m.statutoryIndexation),
            PensionComponent(person: a, name: "Betriebsrente (BAV)", startYear: pensionStartA,
                             monthlyGross: m.bavA.monthlyGross, netFactor: m.bavA.netFactor, indexation: m.bavA.indexation),
            PensionComponent(person: a, name: "Riester", startYear: m.riesterA.startYear, monthlyGross: riesterAEffective,
                             netFactor: m.riesterA.netFactor, indexation: m.riesterA.indexation),
            PensionComponent(person: a, name: "Rürup / Basisrente", startYear: m.ruerupA.startYear,
                             monthlyGross: ruerupAEffective, netFactor: m.ruerupA.netFactor, indexation: m.ruerupA.indexation),
            PensionComponent(person: a, name: "Direktversicherung (Rente)", startYear: m.dv2A.startYear,
                             monthlyGross: m.dv2A.monthlyGross, netFactor: m.dv2A.netFactor, indexation: m.dv2A.indexation),
            PensionComponent(person: b, name: "Gesetzliche Rente", startYear: pensionStartB, monthlyGross: statutoryB,
                             netFactor: netFactorStatutoryB, indexation: m.statutoryIndexation),
            PensionComponent(person: b, name: "Betriebsrente", startYear: pensionStartB, monthlyGross: bavB,
                             netFactor: m.bavBNetFactor, indexation: m.bavBIndexation),
            PensionComponent(person: b, name: "Private Rente", startYear: m.privateB.startYear,
                             monthlyGross: m.privateB.monthlyGross, netFactor: m.privateB.netFactor,
                             indexation: m.privateB.indexation),
            PensionComponent(person: b, name: "Riester", startYear: m.riesterB.startYear,
                             monthlyGross: m.riesterB.monthlyGross, netFactor: m.riesterB.netFactor,
                             indexation: m.riesterB.indexation)
        ].filter { $0.monthlyGross > 0 }
    }
}
