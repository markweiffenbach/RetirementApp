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
    /// Immobilie zum Arbeitsende verkaufen (Erlös als Einmalzahlung, danach Miete im Bedarf).
    public var sellProperty: Bool
    /// Erbe (netto, heutige €) im Jahr `inheritanceYear`; 0 = kein Erbe.
    public var inheritanceAmount: Double
    public var inheritanceYear: Int
    /// Jahr, bis zu dem das Geld reichen soll; 0 = bis zum Modell-Endjahr.
    public var horizonYear: Int
    public var stress: StressTest?

    public init(workStopYear: Int, nominalReturn: Double, inflation: Double, monthlyNeed: Double,
                annualNeedWorkPhase: Double, etfMonthly: Double, initialCapital: Double, personA67: Bool,
                personB67: Bool, sellProperty: Bool = false, inheritanceAmount: Double = 0,
                inheritanceYear: Int = 0, horizonYear: Int = 0, stress: StressTest? = nil) {
        self.workStopYear = workStopYear
        self.nominalReturn = nominalReturn
        self.inflation = inflation
        self.monthlyNeed = monthlyNeed
        self.annualNeedWorkPhase = annualNeedWorkPhase
        self.etfMonthly = etfMonthly
        self.initialCapital = initialCapital
        self.personA67 = personA67
        self.personB67 = personB67
        self.sellProperty = sellProperty
        self.inheritanceAmount = inheritanceAmount
        self.inheritanceYear = inheritanceYear
        self.horizonYear = horizonYear
        self.stress = stress
    }

    private enum CodingKeys: String, CodingKey {
        case workStopYear, nominalReturn, inflation, monthlyNeed, annualNeedWorkPhase, etfMonthly, initialCapital
        case personA67, personB67, sellProperty, inheritanceAmount, inheritanceYear, horizonYear, stress
    }

    /// Liest auch Szenarien, die mit einer älteren App-Version gespeichert wurden.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workStopYear = try c.decode(Int.self, forKey: .workStopYear)
        nominalReturn = try c.decode(Double.self, forKey: .nominalReturn)
        inflation = try c.decode(Double.self, forKey: .inflation)
        monthlyNeed = try c.decode(Double.self, forKey: .monthlyNeed)
        annualNeedWorkPhase = try c.decode(Double.self, forKey: .annualNeedWorkPhase)
        etfMonthly = try c.decode(Double.self, forKey: .etfMonthly)
        initialCapital = try c.decode(Double.self, forKey: .initialCapital)
        personA67 = try c.decode(Bool.self, forKey: .personA67)
        personB67 = try c.decode(Bool.self, forKey: .personB67)
        sellProperty = try c.decodeIfPresent(Bool.self, forKey: .sellProperty) ?? false
        inheritanceAmount = try c.decodeIfPresent(Double.self, forKey: .inheritanceAmount) ?? 0
        inheritanceYear = try c.decodeIfPresent(Int.self, forKey: .inheritanceYear) ?? 0
        horizonYear = try c.decodeIfPresent(Int.self, forKey: .horizonYear) ?? 0
        stress = try c.decodeIfPresent(StressTest.self, forKey: .stress)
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
    /// Betriebsrente Fioneer (Monat, brutto, heutige €).
    public var fioneerMonthly: Double
    /// Riester-Teilkapitalauszahlung (netto) im Riester-Startjahr.
    public var riesterLumpNet: Double
    /// Netto-Kapitalauszahlungen bzw. -raten der Versorgungskonten je Jahr (heutige €).
    public var bavPayouts: [Int: Double]
    public var propertySaleValue: Double
    public var propertyAnnualRent: Double
    /// Betriebsrente A aus dem alten Versorgungskonto (Monat, brutto, heutige €).
    public var bavAMonthly: Double
    /// Direktversicherung A als Rente (Monat, brutto, heutige €).
    public var dv2AMonthly: Double
    /// Private Rente B und Riester-Rente B (Monat, brutto, heutige €).
    public var privateBMonthly: Double
    public var riesterBMonthly: Double
    /// Einmalzahlung B (netto, heutige €).
    public var lumpBNet: Double
    /// Feste Zahlungen je Jahr (heutige €, negativ = Ausgabe).
    public var extraFlows: [Int: Double]

    public init(inputs m: ModelInputs, scenario s: Scenario) {
        let w = s.workStopYear
        /// Feste Vertragswerte stehen in Excel schon in heutiger Kaufkraft, abgezinst mit der Excel-Inflation.
        /// Weicht die Inflation des Szenarios ab, wird die Abzinsung auf die neue Inflation umgestellt.
        func rescale(_ year: Int) -> Double {
            guard m.purchasingPowerAdjusted else { return 1 }
            return pow((1 + m.inflation) / (1 + s.inflation), Double(max(0, year - m.startYear)))
        }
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
        // Nominaler Vertragswert zum Rentenbeginn → heutige Kaufkraft (wie „SaschaBAV“ in Excel)
        let bavDiscount = m.purchasingPowerAdjusted
            ? pow(1 + s.inflation, Double(max(0, pensionStartB - m.startYear))) : 1
        bavB = interpolated * bavFactor / bavDiscount

        // Bereits in Excel abgezinste Vertragswerte (bei abweichender Inflation umgerechnet)
        let basePensionStartA = a.choose67 ? a.pensionStart67 : a.pensionStart63
        bavAMonthly = m.bavA.monthlyGross * rescale(basePensionStartA)
        dv2AMonthly = m.dv2A.monthlyGross * rescale(m.dv2A.startYear)
        privateBMonthly = m.privateB.monthlyGross * rescale(m.privateB.startYear)
        riesterBMonthly = m.riesterB.monthlyGross * rescale(m.riesterB.startYear)
        lumpBNet = m.lumpBNet * rescale(m.lumpBYear)
        var flows: [Int: Double] = [:]
        for (year, value) in m.extraFlows { flows[year] = value * rescale(year) }
        extraFlows = flows

        // Riester/Rürup: nach dem Arbeitsende beitragsfrei – Rente wächst nur anteilig
        let yearsPaid = Double(max(0, w - m.startYear))
        let riesterFull = (m.riesterA.monthlyGross - m.riesterDeltaA * max(0, 1 - yearsPaid / m.riesterYearsA))
            * rescale(m.riesterA.startYear)
        riesterAEffective = riesterFull * m.riesterPensionShareA
        riesterLumpNet = m.riesterAnnuityFactorA > 0
            ? riesterFull / m.riesterAnnuityFactorA * 10_000 * m.riesterCapitalShareA * m.riesterLumpNetFactorA : 0
        ruerupAEffective = (m.ruerupA.monthlyGross - m.ruerupDeltaA * max(0, 1 - yearsPaid / m.ruerupYearsA))
            * rescale(m.ruerupA.startYear)

        // Fioneer-Versorgungskonto: wächst je Beitragsjahr bis zum Arbeitsende
        let fioneerYears = m.fioneer.contributionYears(workStop: w)
        fioneerMonthly = m.fioneer.active
            ? (m.fioneer.baseMonthly + m.fioneer.growthMonthly * fioneerYears) * rescale(basePensionStartA) : 0

        // Kapitalauszahlungen/Raten der Versorgungskonten (in Excel: bAV-Hilfstabelle, Spalten H–L)
        let plan = m.bavPayouts
        func installment(_ year: Int, start: Int, count: Int, amount: Double) -> Double {
            guard count > 0, year >= start, year < start + count else { return 0 }
            let netFactor = count == 1 ? plan.lumpNetFactor : m.bavA.netFactor
            // Mit Kaufkraft-Korrektur wird ab dem Startjahr des Modells abgezinst, sonst erst ab der ersten Rate
            let base = m.purchasingPowerAdjusted ? m.startYear : start
            return amount / Double(count) * netFactor / pow(1 + s.inflation, Double(year - base))
        }
        var payouts: [Int: Double] = [:]
        for year in m.startYear..<(m.startYear + 60) {
            let sap = (plan.uavInstallments == 0 ? 0
                : installment(year, start: plan.sapStartYear, count: plan.uavInstallments,
                              amount: plan.sapUAVCapital * plan.sapFactor))
                + installment(year, start: plan.sapStartYear, count: plan.mavInstallments,
                              amount: plan.sapMAVCapital * plan.sapFactor)
            let uav = plan.uavInstallments == 0 ? 0
                : installment(year, start: plan.fioneerStartYear, count: plan.uavInstallments, amount: plan.fioneerFactor)
            let mav = installment(year, start: plan.fioneerStartYear, count: plan.mavInstallments, amount: plan.fioneerFactor)
            let fioneer = m.fioneer.active
                ? uav * (plan.fioneerUAVBase + plan.fioneerUAVSlope * fioneerYears)
                    + mav * (plan.fioneerMAVBase + plan.fioneerMAVSlope * fioneerYears)
                : 0
            let total = sap + fioneer
            if total != 0 { payouts[year] = total }
        }
        bavPayouts = payouts

        propertySaleValue = s.sellProperty ? m.property.value : 0
        propertyAnnualRent = s.sellProperty ? m.property.annualRent : 0

        // Einmalzahlung Direktversicherung (§40b-Altvertrag): Steuer als Differenz im Auszahlungsjahr
        let householdA = (statutoryA * taxShareA + bavAMonthly + riesterAEffective + ruerupAEffective
            + dv2AMonthly + fioneerMonthly) * 12
        let householdB = (statutoryB * taxShareB + bavB + privateBMonthly + riesterBMonthly) * 12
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
                             monthlyGross: bavAMonthly, netFactor: m.bavA.netFactor, indexation: m.bavA.indexation),
            PensionComponent(person: a, name: "Betriebsrente (Fioneer)", startYear: pensionStartA,
                             monthlyGross: fioneerMonthly, netFactor: m.bavA.netFactor, indexation: m.bavA.indexation),
            PensionComponent(person: a, name: "Riester", startYear: m.riesterA.startYear, monthlyGross: riesterAEffective,
                             netFactor: m.riesterA.netFactor, indexation: m.riesterA.indexation),
            PensionComponent(person: a, name: "Rürup / Basisrente", startYear: m.ruerupA.startYear,
                             monthlyGross: ruerupAEffective, netFactor: m.ruerupA.netFactor, indexation: m.ruerupA.indexation),
            PensionComponent(person: a, name: "Direktversicherung (Rente)", startYear: m.dv2A.startYear,
                             monthlyGross: dv2AMonthly, netFactor: m.dv2A.netFactor, indexation: m.dv2A.indexation),
            PensionComponent(person: b, name: "Gesetzliche Rente", startYear: pensionStartB, monthlyGross: statutoryB,
                             netFactor: netFactorStatutoryB, indexation: m.statutoryIndexation),
            PensionComponent(person: b, name: "Betriebsrente", startYear: pensionStartB, monthlyGross: bavB,
                             netFactor: m.bavBNetFactor, indexation: m.bavBIndexation),
            PensionComponent(person: b, name: "Private Rente", startYear: m.privateB.startYear,
                             monthlyGross: privateBMonthly, netFactor: m.privateB.netFactor,
                             indexation: m.privateB.indexation),
            PensionComponent(person: b, name: "Riester", startYear: m.riesterB.startYear,
                             monthlyGross: riesterBMonthly, netFactor: m.riesterB.netFactor,
                             indexation: m.riesterB.indexation)
        ].filter { $0.monthlyGross > 0 }
    }
}
