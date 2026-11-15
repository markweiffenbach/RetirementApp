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

/// Die Eingaben, die in der App verstellt werden können. Startwerte kommen aus der Excel-Datei
/// (`ModelInputs.baseScenario`); alles Übrige (Vertragswerte, Steuertarif …) steht fest in `ModelInputs`.
public struct Scenario: Codable, Hashable, Sendable {
    /// Erstes Jahr ohne Gehalt (beide).
    public var workStopYear: Int
    public var nominalReturn: Double
    public var inflation: Double
    /// Monatlicher Bedarf ab Arbeitsende (heutige €, ohne PKV). Bis zum Arbeitsende gilt: Netto-Gehälter minus Sparrate.
    public var monthlyNeed: Double
    /// Monatliche Sparrate ins Depot bis zum Arbeitsende.
    public var etfMonthly: Double
    public var initialCapital: Double
    public var personA67: Bool
    public var personB67: Bool
    /// Immobilie verkaufen: Der Erlös fließt im Verkaufsjahr ins Depot, ab dann zählt die Miete abzüglich der
    /// wegfallenden Eigentümerkosten als Ausgabe.
    public var sellProperty: Bool
    public var propertySaleYear: Int
    public var propertyPrice: Double
    /// `true`: Preis als Euro-Betrag zum Verkaufszeitpunkt; `false`: in heutiger Kaufkraft.
    public var propertyPriceIsNominal: Bool
    public var propertyMonthlyRent: Double
    public var propertyMonthlyOwnerCosts: Double
    /// Erbe (netto, heutige €) im Jahr `inheritanceYear`; 0 = kein Erbe.
    public var inheritanceAmount: Double
    public var inheritanceYear: Int
    /// Jahr, bis zu dem das Geld reichen soll; 0 = bis zum Modell-Endjahr.
    public var horizonYear: Int
    public var stress: StressTest?

    public init(workStopYear: Int, nominalReturn: Double, inflation: Double, monthlyNeed: Double,
                etfMonthly: Double, initialCapital: Double, personA67: Bool, personB67: Bool,
                sellProperty: Bool = false, propertySaleYear: Int = 0, propertyPrice: Double = 0,
                propertyPriceIsNominal: Bool = false, propertyMonthlyRent: Double = 0,
                propertyMonthlyOwnerCosts: Double = 0, inheritanceAmount: Double = 0,
                inheritanceYear: Int = 0, horizonYear: Int = 0, stress: StressTest? = nil) {
        self.workStopYear = workStopYear
        self.nominalReturn = nominalReturn
        self.inflation = inflation
        self.monthlyNeed = monthlyNeed
        self.etfMonthly = etfMonthly
        self.initialCapital = initialCapital
        self.personA67 = personA67
        self.personB67 = personB67
        self.sellProperty = sellProperty
        self.propertySaleYear = propertySaleYear
        self.propertyPrice = propertyPrice
        self.propertyPriceIsNominal = propertyPriceIsNominal
        self.propertyMonthlyRent = propertyMonthlyRent
        self.propertyMonthlyOwnerCosts = propertyMonthlyOwnerCosts
        self.inheritanceAmount = inheritanceAmount
        self.inheritanceYear = inheritanceYear
        self.horizonYear = horizonYear
        self.stress = stress
    }

    public var realReturn: Double { (1 + nominalReturn) / (1 + inflation) - 1 }
}

/// Ein Rentenbaustein zur Anzeige (Monatswerte brutto in heutigen €).
public struct PensionComponent: Identifiable, Hashable, Sendable {
    public var id: String { "\(person)|\(name)" }
    public let person: String
    public let name: String
    public let startYear: Int
    public let monthlyGross: Double
    /// Anteil der Rente, der zu versteuern ist.
    public let taxableShare: Double
    public let indexation: Double
}

/// Größen, die von den Eingaben abhängen – entspricht den berechneten Zeilen im Blatt „Berechnung“.
public struct DerivedValues: Sendable {
    public var azkGrossTotal: Double
    /// Jahresbetrag des Zeitwertkontos während der Freistellung (brutto).
    public var azkAnnualGross: Double
    public var azkReleaseAllowed: Bool
    public var pensionStartA: Int
    public var pensionStartB: Int
    public var pointsA: Double
    public var pointsB: Double
    public var statutoryA: Double
    public var statutoryB: Double
    public var accessFactorA: Double
    public var accessFactorB: Double
    /// Besteuerungsanteil der gesetzlichen Rente nach dem Jahr des Rentenbeginns (§22 EStG).
    public var taxShareStatutoryA: Double
    public var taxShareStatutoryB: Double
    /// Betriebsrente B (Monat, brutto, heutige €).
    public var bavB: Double
    /// Betriebsrente A aus dem Versorgungskonto (Monat, brutto, heutige €).
    public var bavAMonthly: Double
    /// Betriebsrente Fioneer (Monat, brutto, heutige €).
    public var fioneerMonthly: Double
    public var riesterAEffective: Double
    /// Riester-Teilkapital im Riester-Startjahr (brutto, voll zu versteuern).
    public var riesterACapital: Double
    public var ruerupAEffective: Double
    /// Direktversicherung A als Rente (Monat, brutto, heutige €).
    public var dv2AMonthly: Double
    /// Private Rente B und Riester-Rente B (Monat, brutto, heutige €).
    public var privateBMonthly: Double
    public var riesterBMonthly: Double
    public var riesterBCapital: Double
    public var privateBCapital: Double
    /// Kapitalauszahlungen bzw. Raten der Versorgungskonten je Jahr (brutto, heutige €).
    public var bavPayouts: [Int: Double]
    /// Feste Zahlungen je Jahr (heutige €, negativ = Ausgabe).
    public var extraFlows: [Int: Double]
    /// Erlös aus dem Immobilienverkauf in heutiger Kaufkraft (0 = kein Verkauf).
    public var propertyProceeds: Double
    /// Zusätzliche Wohnkosten pro Jahr ab dem Verkaufsjahr: Miete minus wegfallende Eigentümerkosten.
    public var propertyAnnualHousing: Double
    /// Bedarf bis zum Arbeitsende: Netto-Gehälter minus Sparrate.
    public var annualNeedWorkPhase: Double

    public init(inputs m: ModelInputs, scenario s: Scenario) {
        let w = s.workStopYear
        let start = m.startYear
        let adjusted = m.purchasingPowerAdjusted
        /// Feste Vertragswerte stehen in Excel schon in heutiger Kaufkraft, abgezinst mit der Excel-Inflation.
        /// Weicht die Inflation der Eingaben ab, wird die Abzinsung auf die neue Inflation umgestellt.
        func rescale(_ year: Int) -> Double {
            guard adjusted else { return 1 }
            return pow((1 + m.inflation) / (1 + s.inflation), Double(max(0, year - start)))
        }
        /// Wie `rescale`, wenn sich zusätzlich das Jahr der Zahlung ändert (in Excel auf `baseYear` abgezinst).
        func reprice(_ value: Double, from baseYear: Int, to year: Int) -> Double {
            guard adjusted else { return value }
            return value * pow(1 + m.inflation, Double(max(0, baseYear - start)))
                / pow(1 + s.inflation, Double(max(0, year - start)))
        }

        azkGrossTotal = m.azkBalance + m.azkSalaryBase * m.azkContributionRate
            * Double(max(0, w - m.azkContributionStartYear))
        azkAnnualGross = azkGrossTotal / Double(m.azkYears)
        azkReleaseAllowed = Double(w) >= Double(m.personA.birthYear) + m.azkReleaseMinAge

        let a = m.personA
        let b = m.personB
        pensionStartA = s.personA67 ? a.pensionStart67 : a.pensionStart63
        pensionStartB = s.personB67 ? b.pensionStart67 : b.pensionStart63

        // Person B: Entgeltpunkte bis zum Arbeitsende (im Arbeitsende-Jahr fließt kein Gehalt mehr)
        let monthsEarlyB = Double((b.pensionStart67 - b.pensionStart63) * 12)
        pointsB = b.points + b.pointsPerYear * Double(max(0, w - 1 - m.pointsBaseYear))
        accessFactorB = s.personB67 ? 1 : 1 - m.deductionPerMonth * monthsEarlyB
        statutoryB = pointsB * b.pensionValue * accessFactorB

        // Person A: Beschäftigungspunkte + Punkte aus der Freistellung des Zeitwertkontos
        let monthsEarlyA = Double((a.pensionStart67 - a.pensionStart63) * 12)
        let employmentPoints = a.points + a.pointsPerYear * Double(max(0, w - 1 - m.pointsBaseYear))
        let azkEarningsPerYear = min(azkAnnualGross, m.pensionCeiling)
        let releaseMonths = (azkReleaseAllowed ? 1.0 : 0.0) * Double(min(m.azkYears * 12,
            max(0, (pensionStartA - w) * 12 + a.pensionStartMonth - 1)))
        let azkPoints = (m.azkPointsEnabled ? 1.0 : 0.0) * releaseMonths / 12 * azkEarningsPerYear
            / max(1, m.averageEarnings)
        pointsA = employmentPoints + azkPoints
        accessFactorA = s.personA67 ? 1 : 1 - m.deductionPerMonth * monthsEarlyA
        statutoryA = pointsA * a.pensionValue * accessFactorA

        taxShareStatutoryA = min(1, 0.825 + 0.005 * Double(pensionStartA - 2023))
        taxShareStatutoryB = min(1, 0.825 + 0.005 * Double(pensionStartB - 2023))

        // Betriebsrente B: Interpolation zwischen Ist-Stand und Prognose, Abschlag bei vorgezogenem Bezug
        let span = m.bavBForecastYear - m.bavBBaseYear
        let interpolated = span == 0 ? m.bavBBase
            : m.bavBBase + (m.bavBForecast - m.bavBBase) * (Double(w) - m.bavBBaseYear) / span
        let bavFactor = s.personB67 ? 1 : 1 - min(m.bavMaxDeduction, m.deductionPerMonth * monthsEarlyB)
        // Nominaler Vertragswert zum Rentenbeginn → heutige Kaufkraft
        let bavDiscount = adjusted ? pow(1 + s.inflation, Double(max(0, pensionStartB - start))) : 1
        bavB = interpolated * bavFactor / bavDiscount

        // Betriebsrente A: in Excel auf den dort gewählten Rentenbeginn abgezinst
        let basePensionStartA = a.choose67 ? a.pensionStart67 : a.pensionStart63
        bavAMonthly = reprice(m.bavA.monthlyGross, from: basePensionStartA, to: pensionStartA)
        let fioneerYears = m.fioneer.contributionYears(workStop: w)
        fioneerMonthly = m.fioneer.active
            ? reprice(m.fioneer.baseMonthly + m.fioneer.growthMonthly * fioneerYears,
                      from: basePensionStartA, to: pensionStartA)
            : 0

        // Bereits in Excel abgezinste Vertragswerte (bei abweichender Inflation umgerechnet)
        dv2AMonthly = m.dv2A.monthlyGross * rescale(m.dv2A.startYear)
        privateBMonthly = m.privateB.monthlyGross * rescale(m.privateB.startYear)
        riesterBMonthly = m.riesterB.monthlyGross * rescale(m.riesterB.startYear)
        riesterBCapital = m.riesterBCapital * rescale(m.riesterB.startYear)
        privateBCapital = m.privateBCapital * rescale(m.privateBCapitalYear)
        var flows: [Int: Double] = [:]
        for (year, value) in m.extraFlows { flows[year] = value * rescale(year) }
        extraFlows = flows

        // Riester/Rürup: nach dem Arbeitsende beitragsfrei – die Rente wächst nur anteilig
        let yearsPaid = Double(max(0, w - start))
        let riesterFull = (m.riesterA.monthlyGross - m.riesterDeltaA * max(0, 1 - yearsPaid / m.riesterYearsA))
            * rescale(m.riesterA.startYear)
        riesterAEffective = riesterFull * m.riesterPensionShareA
        riesterACapital = m.riesterAnnuityFactorA > 0
            ? riesterFull / m.riesterAnnuityFactorA * 10_000 * m.riesterCapitalShareA : 0
        ruerupAEffective = (m.ruerupA.monthlyGross - m.ruerupDeltaA * max(0, 1 - yearsPaid / m.ruerupYearsA))
            * rescale(m.ruerupA.startYear)

        // Kapitalauszahlungen/Raten der Versorgungskonten (brutto)
        let plan = m.bavPayouts
        func installment(_ year: Int, start first: Int, count: Int, amount: Double) -> Double {
            guard count > 0, year >= first, year < first + count else { return 0 }
            // Mit Kaufkraft-Korrektur wird ab dem Startjahr des Modells abgezinst, sonst erst ab der ersten Rate
            let base = adjusted ? start : first
            return amount / Double(count) / pow(1 + s.inflation, Double(year - base))
        }
        var payouts: [Int: Double] = [:]
        for year in start..<(start + 60) {
            let sap = (plan.uavInstallments == 0 ? 0
                : installment(year, start: plan.sapStartYear, count: plan.uavInstallments,
                              amount: plan.sapUAVCapital * plan.sapFactor))
                + installment(year, start: plan.sapStartYear, count: plan.mavInstallments,
                              amount: plan.sapMAVCapital * plan.sapFactor)
            let uav = plan.uavInstallments == 0 ? 0
                : installment(year, start: plan.fioneerStartYear, count: plan.uavInstallments, amount: plan.fioneerFactor)
            let mav = installment(year, start: plan.fioneerStartYear, count: plan.mavInstallments, amount: plan.fioneerFactor)
            let fioneerCapital = m.fioneer.active
                ? uav * (plan.fioneerUAVBase + plan.fioneerUAVSlope * fioneerYears)
                    + mav * (plan.fioneerMAVBase + plan.fioneerMAVSlope * fioneerYears)
                : 0
            let total = sap + fioneerCapital
            if total != 0 { payouts[year] = total }
        }
        bavPayouts = payouts

        // Immobilie: Preis in heutiger Kaufkraft oder als Euro-Betrag zum Verkaufszeitpunkt
        if s.sellProperty {
            let discount = s.propertyPriceIsNominal
                ? pow(1 + s.inflation, Double(max(0, s.propertySaleYear - start))) : 1
            propertyProceeds = s.propertyPrice / discount
            propertyAnnualHousing = (s.propertyMonthlyRent - s.propertyMonthlyOwnerCosts) * 12
        } else {
            propertyProceeds = 0
            propertyAnnualHousing = 0
        }

        annualNeedWorkPhase = (a.monthlyNetSalary + b.monthlyNetSalary) * 12 - s.etfMonthly * 12
    }

    public func components(inputs m: ModelInputs) -> [PensionComponent] {
        let a = m.personA.name
        let b = m.personB.name
        return [
            PensionComponent(person: a, name: "Gesetzliche Rente", startYear: pensionStartA, monthlyGross: statutoryA,
                             taxableShare: taxShareStatutoryA, indexation: m.statutoryIndexation),
            PensionComponent(person: a, name: "Betriebsrente (Versorgungskonto)", startYear: pensionStartA,
                             monthlyGross: bavAMonthly, taxableShare: m.bavA.taxableShare, indexation: m.bavA.indexation),
            PensionComponent(person: a, name: "Betriebsrente (Fioneer)", startYear: pensionStartA,
                             monthlyGross: fioneerMonthly, taxableShare: m.bavA.taxableShare,
                             indexation: m.bavA.indexation),
            PensionComponent(person: a, name: "Riester", startYear: m.riesterA.startYear, monthlyGross: riesterAEffective,
                             taxableShare: m.riesterA.taxableShare, indexation: m.riesterA.indexation),
            PensionComponent(person: a, name: "Rürup / Basisrente", startYear: m.ruerupA.startYear,
                             monthlyGross: ruerupAEffective, taxableShare: m.ruerupA.taxableShare,
                             indexation: m.ruerupA.indexation),
            PensionComponent(person: a, name: "Direktversicherung (Rente)", startYear: m.dv2A.startYear,
                             monthlyGross: dv2AMonthly, taxableShare: m.dv2A.taxableShare, indexation: m.dv2A.indexation),
            PensionComponent(person: b, name: "Gesetzliche Rente", startYear: pensionStartB, monthlyGross: statutoryB,
                             taxableShare: taxShareStatutoryB, indexation: m.statutoryIndexation),
            PensionComponent(person: b, name: "Betriebsrente", startYear: pensionStartB, monthlyGross: bavB,
                             taxableShare: m.bavBTaxableShare, indexation: m.bavBIndexation),
            PensionComponent(person: b, name: "Private Rente", startYear: m.privateB.startYear,
                             monthlyGross: privateBMonthly, taxableShare: m.privateB.taxableShare,
                             indexation: m.privateB.indexation),
            PensionComponent(person: b, name: "Riester", startYear: m.riesterB.startYear,
                             monthlyGross: riesterBMonthly, taxableShare: m.riesterB.taxableShare,
                             indexation: m.riesterB.indexation)
        ].filter { $0.monthlyGross > 0 }
    }
}
