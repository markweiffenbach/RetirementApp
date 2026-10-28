import Foundation

/// Einkommensteuertarif nach §32a EStG (Grundtabelle), angewandt im Splittingverfahren.
public struct IncomeTaxTariff: Sendable, Equatable {
    public var basicAllowance: Double
    public var zone1End: Double
    public var zone2End: Double
    public var zone3End: Double
    public var zone1A: Double
    public var zone1B: Double
    public var zone2A: Double
    public var zone2B: Double
    public var zone2Base: Double
    public var zone4Deduction: Double
    public var zone5Deduction: Double

    public init(basicAllowance: Double, zone1End: Double, zone2End: Double, zone3End: Double, zone1A: Double,
                zone1B: Double, zone2A: Double, zone2B: Double, zone2Base: Double, zone4Deduction: Double,
                zone5Deduction: Double) {
        self.basicAllowance = basicAllowance
        self.zone1End = zone1End
        self.zone2End = zone2End
        self.zone3End = zone3End
        self.zone1A = zone1A
        self.zone1B = zone1B
        self.zone2A = zone2A
        self.zone2B = zone2B
        self.zone2Base = zone2Base
        self.zone4Deduction = zone4Deduction
        self.zone5Deduction = zone5Deduction
    }

    /// Einkommensteuer für ein zu versteuerndes Haushaltseinkommen (Splitting: 2 × Tarif(zvE/2)).
    public func splittingTax(_ householdIncome: Double) -> Double {
        let x = householdIncome / 2
        let tax: Double
        if x <= basicAllowance {
            tax = 0
        } else if x <= zone1End {
            let y = (x - basicAllowance) / 10_000
            tax = (zone1A * y + zone1B) * y
        } else if x <= zone2End {
            let z = (x - zone1End) / 10_000
            tax = (zone2A * z + zone2B) * z + zone2Base
        } else if x <= zone3End {
            tax = 0.42 * x - zone4Deduction
        } else {
            tax = 0.45 * x - zone5Deduction
        }
        return 2 * tax
    }
}

/// Eine laufende Rente (Monatsbetrag in heutigen €, brutto) mit Beginn, Dynamik und Netto-Faktor.
public struct PensionStream: Sendable, Equatable {
    public var monthlyGross: Double
    public var startYear: Int
    public var indexation: Double
    public var netFactor: Double

    public init(monthlyGross: Double, startYear: Int, indexation: Double, netFactor: Double) {
        self.monthlyGross = monthlyGross
        self.startYear = startYear
        self.indexation = indexation
        self.netFactor = netFactor
    }
}

/// Alle Werte, die der Rechenkern braucht – einmalig aus der Excel-Datei aufgelöst.
/// Entspricht den Blättern „Eingaben“, „Updates-Log“ und den nicht szenarioabhängigen Teilen von „Assumptions“.
public struct ModelInputs: Sendable {
    public struct Person: Sendable {
        public var name: String
        public var birthYear: Int
        public var monthlyNetSalary: Double
        public var points2025: Double
        public var pointsPerYear: Double
        public var pensionValue: Double
        public var pensionStart63: Int
        public var pensionStart67: Int
        public var choose67: Bool
        public var pkvMonthly: Double
        public var pkvRelief: Double
        public var pkvReliefStart: Int
        public var pkvReliefIndexation: Double
    }

    public var personA: Person
    public var personB: Person

    // Allgemein
    public var startYear: Int
    public var endYear: Int
    public var workStopYear: Int
    public var nominalReturn: Double
    public var inflation: Double
    public var monthlyNeed: Double
    public var annualNeedWorkPhase: Double
    public var etfMonthly: Double
    public var initialCapital: Double
    public var initialCostBasisRatio: Double

    // Kapitalertragsteuer
    public var effectiveCapitalGainsTax: Double
    public var partialExemption: Double
    public var saverAllowance: Double
    public var solidarity: Double

    // Renten allgemein
    public var retireeTaxRate: Double
    public var deductionPerMonth: Double
    public var statutoryIndexation: Double
    public var pkvRealGrowth: Double
    public var pkvSubsidyRate: Double

    // Zeitwertkonto (Person A)
    public var azkBalance: Double
    public var azkSalaryBase: Double
    public var azkContributionRate: Double
    public var azkContributionStartYear: Int
    public var azkYears: Int
    public var azkNetFactor: Double
    public var azkReleaseMinAge: Double
    public var azkPointsEnabled: Bool
    public var pensionCeiling: Double
    public var averageEarnings: Double
    public var pensionStartMonthA: Int

    // Weitere Bausteine Person A
    public var bavA: PensionStream           // Arbeitnehmer- + Arbeitgeberanteil
    public var riesterA: PensionStream       // Brutto = voller Wert bei Beitragszahlung bis Rentenbeginn
    public var riesterDeltaA: Double
    public var riesterYearsA: Double
    public var ruerupA: PensionStream
    public var ruerupDeltaA: Double
    public var ruerupYearsA: Double
    public var dv2A: PensionStream
    public var lumpYear: Int
    public var lumpGross: Double
    public var lumpTaxableShare: Double

    // Weitere Bausteine Person B
    public var bavB2025: Double
    public var bavB2025Year: Double
    public var bavBForecast: Double
    public var bavBForecastYear: Double
    public var bavBIndexation: Double
    public var bavBNetFactor: Double
    public var bavMaxDeduction: Double
    public var privateB: PensionStream
    public var riesterB: PensionStream
    public var lumpBYear: Int
    public var lumpBNet: Double

    public var tariff: IncomeTaxTariff

    public init(plan: PlanData) throws {
        var missing: [String] = []
        func n(_ template: String) -> Double {
            if let value = plan.number(template) { return value }
            missing.append(plan.key(template))
            return 0
        }
        func i(_ template: String) -> Int { Int(n(template).rounded()) }
        func choice67(_ template: String) -> Bool {
            guard let text = plan.text(template) else { missing.append(plan.key(template)); return false }
            return text.hasPrefix("67")
        }
        func person(_ p: String) -> Person {
            Person(name: p == "{A}" ? plan.personA : plan.personB,
                   birthYear: i("\(p)BirthYear"),
                   monthlyNetSalary: n("Salary\(p)MonthlyNet"),
                   points2025: n("\(p)PersonalPoints2025"),
                   pointsPerYear: n("\(p)PointsPerYear"),
                   pensionValue: n("\(p)RentenwertAktuell"),
                   pensionStart63: i("PensionStart\(p)_63"),
                   pensionStart67: i("PensionStart\(p)_67"),
                   choose67: choice67("\(p)PensionChoice"),
                   pkvMonthly: n("PKV\(p)Monthly"),
                   pkvRelief: n("PKVEntlastung\(p)"),
                   pkvReliefStart: i("PKVEntlastung\(p)Start"),
                   pkvReliefIndexation: n("IdxPKVEntlastung\(p)"))
        }

        personA = person("{A}")
        personB = person("{B}")

        startYear = i("StartYear")
        endYear = i("EndYear")
        workStopYear = i("WorkStopYear")
        nominalReturn = n("NominalReturn")
        inflation = n("Inflation")
        monthlyNeed = n("MonthlyNeedToday")
        annualNeedWorkPhase = n("AnnualNeedWorkPhase")
        etfMonthly = n("ETFMonthly")
        initialCapital = n("InitialCapital")
        initialCostBasisRatio = n("InitialCostBasisRatio")

        effectiveCapitalGainsTax = n("EffTaxRate")
        partialExemption = n("Teilfreistellung")
        saverAllowance = n("SparerpauschbetragJahr")
        solidarity = n("SoliSurcharge")

        retireeTaxRate = n("RetireeTaxRate")
        deductionPerMonth = n("AbschlagProMonat")
        statutoryIndexation = n("IdxStatutory")
        pkvRealGrowth = n("PKVRealGrowth")
        pkvSubsidyRate = n("PKVZuschussSatz")

        azkBalance = n("AZKCurrentBalance")
        azkSalaryBase = n("AZKAnnualSalaryBase")
        azkContributionRate = n("AZKContributionRate")
        azkContributionStartYear = i("AZKContribStartYear")
        azkYears = max(1, i("AZKYears"))
        azkNetFactor = n("AZKNetFactor")
        azkReleaseMinAge = n("AZKFreistellungAbAlter")
        azkPointsEnabled = n("AZKPointsSwitch") >= 0.5
        pensionCeiling = n("RV_BBG")
        averageEarnings = n("RV_Durchschnittsentgelt")
        pensionStartMonthA = i("{A}RentenbeginnMonat")

        bavA = PensionStream(monthlyGross: n("{A}BAVEmployee") + n("{A}BAVEmployer"), startYear: 0,
                             indexation: n("Idx{A}BAV"), netFactor: n("NetFactor{A}BAV"))
        riesterA = PensionStream(monthlyGross: n("{A}Riester"), startYear: i("{A}RiesterStart"),
                                 indexation: n("Idx{A}Riester"), netFactor: n("NetFactor{A}Riester"))
        riesterDeltaA = n("{A}RiesterDelta")
        riesterYearsA = max(1, n("{A}RiesterJahre"))
        ruerupA = PensionStream(monthlyGross: n("{A}Ruerup"), startYear: i("RuerupStart"),
                                indexation: n("Idx{A}Ruerup"), netFactor: n("NetFactor{A}Ruerup"))
        ruerupDeltaA = n("{A}RuerupDelta")
        ruerupYearsA = max(1, n("{A}RuerupJahre"))
        dv2A = PensionStream(monthlyGross: n("{A}DV2"), startYear: i("DV2Start"),
                             indexation: n("Idx{A}DV2"), netFactor: n("NetFactor{A}DV2"))
        lumpYear = i("LumpYear")
        lumpGross = n("LumpGross")
        lumpTaxableShare = n("{A}DV_SteuerpflichtigerAnteil")

        bavB2025 = n("{B}BAV_2025")
        bavB2025Year = n("{B}BAV_2025_Jahr")
        bavBForecast = n("{B}BAV_2044_Prognose")
        bavBForecastYear = n("{B}BAV_2044_Jahr")
        bavBIndexation = n("Idx{B}BAV")
        bavBNetFactor = n("NetFactor{B}BAV")
        bavMaxDeduction = n("VBLAbschlagMax")
        privateB = PensionStream(monthlyGross: n("{B}Private"), startYear: i("{B}PrivateStart"),
                                 indexation: n("Idx{B}Private"), netFactor: n("NetFactor{B}Private"))
        lumpBYear = i("{B}LumpYear")
        riesterB = PensionStream(monthlyGross: n("{B}Riester"), startYear: lumpBYear,
                                 indexation: n("Idx{B}Riester"), netFactor: n("NetFactor{B}Riester"))
        lumpBNet = n("{B}LumpNet")

        tariff = IncomeTaxTariff(basicAllowance: n("ESt_Grundfreibetrag"), zone1End: n("ESt_Zone1_Ende"),
                                 zone2End: n("ESt_Zone2_Ende"), zone3End: n("ESt_Zone3_Ende"),
                                 zone1A: n("ESt_Koeff_Z1a"), zone1B: n("ESt_Koeff_Z1b"),
                                 zone2A: n("ESt_Koeff_Z2a"), zone2B: n("ESt_Koeff_Z2b"),
                                 zone2Base: n("ESt_Sockel_Z2"), zone4Deduction: n("ESt_Abzug_Z4"),
                                 zone5Deduction: n("ESt_Abzug_Z5"))

        if !missing.isEmpty { throw PlanDataError.missingParameters(missing.sorted()) }
        if endYear < startYear { throw PlanDataError.missingParameters(["EndYear"]) }
    }

    /// Das in Excel aktuell eingestellte Szenario.
    public var baseScenario: Scenario {
        Scenario(workStopYear: workStopYear, nominalReturn: nominalReturn, inflation: inflation,
                 monthlyNeed: monthlyNeed, annualNeedWorkPhase: annualNeedWorkPhase, etfMonthly: etfMonthly,
                 initialCapital: initialCapital, personA67: personA.choose67, personB67: personB.choose67)
    }
}
