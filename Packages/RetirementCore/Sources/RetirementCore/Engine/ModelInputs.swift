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
    public var zone4Rate: Double
    public var zone4Deduction: Double
    public var zone5Rate: Double
    public var zone5Deduction: Double

    public init(basicAllowance: Double, zone1End: Double, zone2End: Double, zone3End: Double, zone1A: Double,
                zone1B: Double, zone2A: Double, zone2B: Double, zone2Base: Double, zone4Rate: Double,
                zone4Deduction: Double, zone5Rate: Double, zone5Deduction: Double) {
        self.basicAllowance = basicAllowance
        self.zone1End = zone1End
        self.zone2End = zone2End
        self.zone3End = zone3End
        self.zone1A = zone1A
        self.zone1B = zone1B
        self.zone2A = zone2A
        self.zone2B = zone2B
        self.zone2Base = zone2Base
        self.zone4Rate = zone4Rate
        self.zone4Deduction = zone4Deduction
        self.zone5Rate = zone5Rate
        self.zone5Deduction = zone5Deduction
    }

    /// Einkommensteuer für ein zu versteuerndes Haushaltseinkommen (Splitting: 2 × Tarif(zvE/2)).
    public func splittingTax(_ householdIncome: Double) -> Double {
        let x = max(0, householdIncome) / 2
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
            tax = zone4Rate * x - zone4Deduction
        } else {
            tax = zone5Rate * x - zone5Deduction
        }
        return 2 * tax
    }
}

/// Solidaritätszuschlag mit Freigrenze und Milderungszone.
public struct SolidaritySurcharge: Sendable, Equatable {
    /// Zuschlagssatz (5,5 %).
    public var rate: Double
    /// Freigrenze für die Einkommensteuer bei Zusammenveranlagung – darunter fällt kein Soli an.
    public var exemption: Double
    /// Milderungszone: höchstens dieser Anteil des Betrags über der Freigrenze.
    public var phaseInRate: Double

    public init(rate: Double, exemption: Double, phaseInRate: Double) {
        self.rate = rate
        self.exemption = exemption
        self.phaseInRate = phaseInRate
    }

    public func surcharge(on incomeTax: Double) -> Double {
        max(0, min(rate * incomeTax, phaseInRate * (incomeTax - exemption)))
    }
}

/// Eine laufende Rente: Monatsbetrag brutto in heutigen €, Beginn (Jahr und Monat), Rentenanpassung und der
/// Anteil, der zu versteuern ist.
public struct PensionStream: Sendable, Equatable {
    public var monthlyGross: Double
    public var startYear: Int
    public var startMonth: Int
    public var indexation: Double
    public var taxableShare: Double

    public init(monthlyGross: Double, startYear: Int, startMonth: Int = 1, indexation: Double, taxableShare: Double) {
        self.monthlyGross = monthlyGross
        self.startYear = startYear
        self.startMonth = startMonth
        self.indexation = indexation
        self.taxableShare = taxableShare
    }
}

/// Auszahlung der betrieblichen Versorgungskonten als Kapital oder in Jahresraten
/// (entspricht der Hilfstabelle „Versorgungskonten“ im Blatt „Berechnung“).
public struct BAVPayoutPlan: Sendable, Equatable {
    public var uavInstallments: Int       // 0 = Rente statt Kapital, 1 = Kapital einmalig, sonst Anzahl Raten
    public var mavInstallments: Int
    /// Fünftelregelung für die Kapitalauszahlung (nur bei einmaliger Auszahlung).
    public var fifthRule: Bool
    public var sapStartYear: Int
    public var sapFactor: Double
    public var sapUAVCapital: Double
    public var sapMAVCapital: Double
    public var fioneerStartYear: Int
    public var fioneerFactor: Double
    public var fioneerUAVBase: Double
    public var fioneerUAVSlope: Double
    public var fioneerMAVBase: Double
    public var fioneerMAVSlope: Double

    public static let none = BAVPayoutPlan(uavInstallments: 0, mavInstallments: 0, fifthRule: false, sapStartYear: 0,
                                           sapFactor: 0, sapUAVCapital: 0, sapMAVCapital: 0, fioneerStartYear: 0,
                                           fioneerFactor: 0, fioneerUAVBase: 0, fioneerUAVSlope: 0,
                                           fioneerMAVBase: 0, fioneerMAVSlope: 0)
}

/// Betriebsrente aus dem Fioneer-Versorgungskonto (Basis + Zuwachs je Beitragsjahr bis zum Arbeitsende).
public struct FioneerAccount: Sendable, Equatable {
    public var active: Bool
    public var baseMonthly: Double
    public var growthMonthly: Double
    public var maxContributionYears: Double
    public var referenceYear: Double

    public static let none = FioneerAccount(active: false, baseMonthly: 0, growthMonthly: 0, maxContributionYears: 0,
                                            referenceYear: 0)

    /// Beitragsjahre bis zum Arbeitsende, gedeckelt auf die Hochrechnungsbasis.
    public func contributionYears(workStop: Int) -> Double {
        min(maxContributionYears, max(0, Double(workStop) - referenceYear))
    }
}

/// Verkauf der Immobilie: Jahr und Preis sind frei wählbar; danach fallen Miete an und Eigentümerkosten weg.
public struct PropertySale: Sendable, Equatable {
    public var sellByDefault: Bool
    public var saleYear: Int
    public var value: Double
    /// `true`: Der Preis ist ein Euro-Betrag zum Verkaufszeitpunkt; `false`: in heutiger Kaufkraft.
    public var priceIsNominal: Bool
    public var monthlyRent: Double
    public var monthlyOwnerCosts: Double

    public static let none = PropertySale(sellByDefault: false, saleYear: 0, value: 0, priceIsNominal: false,
                                          monthlyRent: 0, monthlyOwnerCosts: 0)
}

/// Alle Werte, die der Rechenkern braucht – einmalig aus der Excel-Datei aufgelöst.
/// Entspricht den Blättern „Eingaben“, „Updates-Log“ und den Teilen von „Berechnung“, die nicht von den
/// Stellgrößen der App (Arbeitsende, Rentenbeginn, Rendite, Inflation …) abhängen.
public struct ModelInputs: Sendable {
    /// Neuer PKV-Monatsbeitrag aus dem Updates-Log: gültig ab `year`, in Euro dieses Jahres (nominal).
    public struct PKVUpdate: Sendable, Equatable {
        public var year: Int
        public var monthly: Double

        public init(year: Int, monthly: Double) {
            self.year = year
            self.monthly = monthly
        }
    }

    public struct Person: Sendable {
        public var name: String
        public var birthYear: Int
        public var monthlyNetSalary: Double
        /// Entgeltpunkte zum Ende des Stand-Jahres (`pointsBaseYear`).
        public var points: Double
        public var pointsPerYear: Double
        public var pensionValue: Double
        public var pensionStart63: Int
        public var pensionStart67: Int
        public var pensionStartMonth: Int
        public var choose67: Bool
        /// PKV-Monatsbeitrag aus „Eingaben“ (Stand-Jahr `pkvBaseYear`), gilt bis zum ersten Updates-Log-Eintrag.
        public var pkvMonthly: Double
        /// Neue PKV-Beiträge aus dem Updates-Log (Parameter `PKV<Name>Monthly`), nach Datum aufsteigend.
        /// Ein Beitrag gilt ab dem Kalenderjahr seines Datums, in Euro dieses Jahres.
        public var pkvUpdates: [PKVUpdate] = []
        public var pkvRelief: Double
        public var pkvReliefStart: Int
        public var pkvReliefIndexation: Double
    }

    public var personA: Person
    public var personB: Person

    // Allgemein
    public var startYear: Int
    public var endYear: Int
    /// Anteil des Startjahres, der nach dem Datum des jüngsten Depotstands noch vor uns liegt (0…1).
    public var startFraction: Double
    public var workStopYear: Int
    public var nominalReturn: Double
    public var inflation: Double
    public var monthlyNeed: Double
    public var etfMonthly: Double
    public var initialCapital: Double
    public var initialCostBasisRatio: Double

    // Abgeltungsteuer auf Depotentnahmen
    public var effectiveCapitalGainsTax: Double
    public var partialExemption: Double
    public var saverAllowance: Double

    // Einkommensteuer
    public var tariff: IncomeTaxTariff
    public var solidarity: SolidaritySurcharge
    /// Pauschbeträge für Renteneinkünfte (Werbungskosten- und Sonderausgaben-Pauschbetrag).
    public var flatDeductions: Double
    public var employeeAllowance: Double
    public var pensionInsuranceRate: Double
    public var unemploymentInsuranceRate: Double
    /// Absetzbarer Anteil der PKV-Beiträge.
    public var pkvDeductibleShare: Double
    /// Bruttogehalt von Person B (Person A: `azkSalaryBase`) – nur für die Steuer in Jahren mit Gehalt.
    public var grossSalaryB: Double

    // Renten allgemein
    public var pointsBaseYear: Int
    public var deductionPerMonth: Double
    public var statutoryIndexation: Double
    public var pkvRealGrowth: Double
    public var pkvSubsidyRate: Double
    public var pkvBaseYear: Int

    // Zeitwertkonto (Person A)
    public var azkBalance: Double
    public var azkSalaryBase: Double
    public var azkContributionRate: Double
    public var azkContributionStartYear: Int
    public var azkYears: Int
    public var azkReleaseMinAge: Double
    public var azkPointsEnabled: Bool
    /// Auszahlung auf einmal (Arbeitsende vor dem Freistellungsalter): Fünftelregelung und Sozialabgaben-Satz.
    public var azkLumpFifthRule: Bool
    public var azkLumpSocialRate: Double
    public var pensionCeiling: Double
    public var averageEarnings: Double

    // Weitere Bausteine Person A
    public var bavA: PensionStream           // Betriebsrente aus dem Versorgungskonto (nur bei Auszahlungsform Rente)
    public var fioneer: FioneerAccount
    public var bavPayouts: BAVPayoutPlan
    public var riesterA: PensionStream       // Brutto = voller Wert bei Beitragszahlung bis Rentenbeginn
    public var riesterDeltaA: Double
    public var riesterYearsA: Double
    /// Anteil der Riester-Rente, der als Rente läuft (1 = volle Rente, 0,7 = Rente + 30 % Kapital).
    public var riesterPensionShareA: Double
    public var riesterCapitalShareA: Double
    public var riesterAnnuityFactorA: Double
    public var ruerupA: PensionStream
    public var ruerupDeltaA: Double
    public var ruerupYearsA: Double
    public var dv2A: PensionStream
    /// Kapitalzahlung der Direktversicherung: Jahr, Betrag und der davon zu versteuernde Teil.
    public var lumpYear: Int
    public var lumpGross: Double
    public var lumpTaxable: Double

    // Weitere Bausteine Person B
    public var bavBBase: Double
    public var bavBBaseYear: Double
    public var bavBForecast: Double
    public var bavBForecastYear: Double
    public var bavBIndexation: Double
    public var bavBTaxableShare: Double
    public var bavMaxDeduction: Double
    public var privateB: PensionStream
    public var riesterB: PensionStream
    /// Teilkapital aus dem Riester-Vertrag von Person B (im Startjahr der Rente, voll zu versteuern).
    public var riesterBCapital: Double
    /// Kapitalabfindung der privaten Rentenversicherung von Person B.
    public var privateBCapital: Double
    public var privateBCapitalYear: Int
    public var privateBCapitalTaxableShare: Double

    public var property: PropertySale
    /// Feste Vertragswerte stehen in Excel bereits in heutiger Kaufkraft (Schalter „KKFlag“).
    public var purchasingPowerAdjusted: Bool
    /// Feste Zahlungen je Jahr in heutigen € (negativ = Ausgabe), z. B. Mehrbeiträge einer Vertragsdynamik.
    public var extraFlows: [Int: Double]
    /// Erbe im Plan (netto, heutige €); 0 = keines.
    public var inheritanceAmount: Double
    /// In Excel hinterlegter Betrag des Erbes (netto, heutige €) – auch wenn es dort abgeschaltet ist.
    public var inheritancePlanned: Double
    public var inheritanceYear: Int
    /// Jahr, bis zu dem das Geld reichen soll (Planungshorizont, höchstens das Modell-Endjahr).
    public var horizonYear: Int

    public init(plan: PlanData) throws {
        var missing: [String] = []
        func n(_ template: String) -> Double {
            if let value = plan.number(template) { return value }
            missing.append(plan.key(template))
            return 0
        }
        func i(_ template: String) -> Int { Int(n(template).rounded()) }
        /// Bausteine, die nicht jede Tabelle enthält – fehlen sie, gelten neutrale Werte.
        func o(_ template: String, _ fallback: Double = 0) -> Double { plan.number(template) ?? fallback }
        func choice67(_ template: String) -> Bool {
            guard let text = plan.text(template) else { missing.append(plan.key(template)); return false }
            return text.hasPrefix("67")
        }
        /// Auswahlfeld „Ja“/„Nein“.
        func yes(_ template: String) -> Bool {
            guard let text = plan.text(template) else { missing.append(plan.key(template)); return false }
            return text.hasPrefix("Ja")
        }
        /// Auswahlfeld zur Preisbasis: „Euro zum …“ = Geldbetrag zum Zeitpunkt der Zahlung.
        func nominal(_ template: String) -> Bool { plan.text(template)?.hasPrefix("Euro") ?? false }
        /// PKV-Beiträge einer Person aus dem Updates-Log, nach Datum aufsteigend.
        func pkvLog(_ parameter: String) -> [PKVUpdate] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return plan.updatesLog
                .filter { $0.parameter == parameter }
                .sorted { $0.date < $1.date }
                .map { PKVUpdate(year: calendar.component(.year, from: $0.date), monthly: $0.value) }
        }
        func person(_ p: String) -> Person {
            Person(name: p == "{A}" ? plan.personA : plan.personB,
                   birthYear: i("\(p)BirthYear"),
                   monthlyNetSalary: n("Salary\(p)MonthlyNet"),
                   points: n("\(p)PersonalPoints2025"),
                   pointsPerYear: n("\(p)PointsPerYear"),
                   pensionValue: n("\(p)RentenwertAktuell"),
                   pensionStart63: i("PensionStart\(p)_63"),
                   pensionStart67: i("PensionStart\(p)_67"),
                   pensionStartMonth: i("\(p)RentenbeginnMonat"),
                   choose67: choice67("\(p)PensionChoice"),
                   // Seit 21.11.2026 zeigt „PKV…Monthly“ den neuesten Updates-Log-Eintrag; der Ausgangswert aus
                   // „Eingaben“ steht in „PKV…Startwert“. Ältere Dateien haben nur „PKV…Monthly“ (= Eingaben-Wert).
                   pkvMonthly: plan.number("PKV\(p)Startwert") ?? n("PKV\(p)Monthly"),
                   pkvUpdates: pkvLog(plan.key("PKV\(p)Monthly")),
                   pkvRelief: n("PKVEntlastung\(p)"),
                   pkvReliefStart: i("PKVEntlastung\(p)Start"),
                   pkvReliefIndexation: n("IdxPKVEntlastung\(p)"))
        }

        personA = person("{A}")
        personB = person("{B}")

        startYear = i("StartYear")
        endYear = i("EndYear")
        startFraction = min(1, max(0, o("StartAnteil", 1)))
        workStopYear = i("WorkStopYear")
        nominalReturn = n("NominalReturn")
        inflation = n("Inflation")
        monthlyNeed = n("MonthlyNeedToday")
        etfMonthly = n("ETFMonthly")
        initialCapital = n("InitialCapital")
        initialCostBasisRatio = n("InitialCostBasisRatio")

        effectiveCapitalGainsTax = n("EffTaxRate")
        partialExemption = n("Teilfreistellung")
        saverAllowance = n("SparerpauschbetragJahr")

        tariff = IncomeTaxTariff(basicAllowance: n("ESt_Grundfreibetrag"), zone1End: n("ESt_Zone1_Ende"),
                                 zone2End: n("ESt_Zone2_Ende"), zone3End: n("ESt_Zone3_Ende"),
                                 zone1A: n("ESt_Koeff_Z1a"), zone1B: n("ESt_Koeff_Z1b"),
                                 zone2A: n("ESt_Koeff_Z2a"), zone2B: n("ESt_Koeff_Z2b"),
                                 zone2Base: n("ESt_Sockel_Z2"), zone4Rate: n("ESt_Satz_Z4"),
                                 zone4Deduction: n("ESt_Abzug_Z4"), zone5Rate: n("ESt_Satz_Z5"),
                                 zone5Deduction: n("ESt_Abzug_Z5"))
        solidarity = SolidaritySurcharge(rate: n("SoliSurcharge"), exemption: n("SoliFreigrenze"),
                                         phaseInRate: n("SoliMilderung"))
        flatDeductions = n("Pauschbetraege")
        employeeAllowance = n("ArbeitnehmerPauschbetrag")
        pensionInsuranceRate = n("RVSatzAN")
        unemploymentInsuranceRate = n("ALVSatzAN")
        pkvDeductibleShare = n("PKVAbzugsAnteil")
        grossSalaryB = n("{B}BruttoGehalt")

        pointsBaseYear = i("PunkteStandJahr")
        deductionPerMonth = n("AbschlagProMonat")
        statutoryIndexation = n("IdxStatutory")
        pkvRealGrowth = n("PKVRealGrowth")
        pkvSubsidyRate = n("PKVZuschussSatz")
        pkvBaseYear = i("PKVStandJahr")

        azkBalance = n("AZKCurrentBalance")
        azkSalaryBase = n("AZKAnnualSalaryBase")
        azkContributionRate = n("AZKContributionRate")
        azkContributionStartYear = i("AZKContribStartYear")
        azkYears = max(1, i("AZKYears"))
        azkReleaseMinAge = n("AZKFreistellungAbAlter")
        azkPointsEnabled = n("AZKPointsSwitch") >= 0.5
        azkLumpFifthRule = yes("AZKStoerfallFuenftel")
        azkLumpSocialRate = n("AZKStoerfallSV")
        pensionCeiling = n("RV_BBG")
        averageEarnings = n("RV_Durchschnittsentgelt")

        // Beginn (Jahr, Monat) der Betriebsrente folgt der gesetzlichen Rente und wird je Szenario gesetzt
        bavA = PensionStream(monthlyGross: n("{A}BAVEmployee") + n("{A}BAVEmployer"), startYear: 0,
                             indexation: n("Idx{A}BAV"), taxableShare: n("TaxShare{A}BAV"))
        fioneer = FioneerAccount(active: o("FioneerAktiv") >= 0.5, baseMonthly: o("FioneerBasisMonat"),
                                 growthMonthly: o("FioneerZuwachsMonat"),
                                 maxContributionYears: o("FioneerBeitragsjahreMax"),
                                 referenceYear: o("FioneerStichjahr"))
        bavPayouts = BAVPayoutPlan(uavInstallments: Int(o("BAVUAVRaten").rounded()),
                                   mavInstallments: Int(o("BAVMAVRaten").rounded()),
                                   fifthRule: o("BAVFuenftelAktiv") >= 0.5,
                                   sapStartYear: Int(o("SAPBAVStart").rounded()), sapFactor: o("SAPBAVFaktor", 1),
                                   sapUAVCapital: o("{A}SAPUAVKapital"), sapMAVCapital: o("{A}SAPMAVKapital"),
                                   fioneerStartYear: Int(o("FioneerBAVStart").rounded()),
                                   fioneerFactor: o("FioneerBAVFaktor", 1),
                                   fioneerUAVBase: o("FioneerKUBasis"), fioneerUAVSlope: o("FioneerKUSlope"),
                                   fioneerMAVBase: o("FioneerKMBasis"), fioneerMAVSlope: o("FioneerKMSlope"))
        riesterA = PensionStream(monthlyGross: n("{A}Riester"), startYear: i("{A}RiesterStart"),
                                 startMonth: i("{A}RiesterMonat"), indexation: n("Idx{A}Riester"),
                                 taxableShare: n("TaxShare{A}Riester"))
        riesterDeltaA = n("{A}RiesterDelta")
        riesterYearsA = max(1, n("{A}RiesterJahre"))
        riesterPensionShareA = o("{A}RiesterRentenAnteil", 1)
        riesterCapitalShareA = o("{A}RiesterKapitalAnteil")
        riesterAnnuityFactorA = o("{A}RiesterRentenfaktor")
        ruerupA = PensionStream(monthlyGross: n("{A}Ruerup"), startYear: i("RuerupStart"),
                                startMonth: i("RuerupMonat"), indexation: n("Idx{A}Ruerup"),
                                taxableShare: n("TaxShare{A}Ruerup"))
        ruerupDeltaA = n("{A}RuerupDelta")
        ruerupYearsA = max(1, n("{A}RuerupJahre"))
        dv2A = PensionStream(monthlyGross: n("{A}DV2Eff"), startYear: i("DV2Start"), startMonth: i("DV2Monat"),
                             indexation: n("Idx{A}DV2"), taxableShare: n("TaxShare{A}DV2"))
        lumpYear = i("LumpYear")
        lumpGross = n("LumpGross")
        lumpTaxable = n("{A}DV_SteuerpflichtigerAnteil")

        bavBBase = n("{B}BAV_2025")
        bavBBaseYear = n("{B}BAV_2025_Jahr")
        bavBForecast = n("{B}BAV_2044_Prognose")
        bavBForecastYear = n("{B}BAV_2044_Jahr")
        bavBIndexation = n("Idx{B}BAV")
        bavBTaxableShare = n("TaxShare{B}BAV")
        bavMaxDeduction = n("VBLAbschlagMax")
        privateB = PensionStream(monthlyGross: n("{B}Private"), startYear: i("{B}PrivateStart"),
                                 startMonth: i("SignalMonat"), indexation: n("Idx{B}Private"),
                                 taxableShare: n("TaxShare{B}Private"))
        riesterB = PensionStream(monthlyGross: n("{B}Riester"), startYear: i("{B}LumpYear"),
                                 startMonth: i("VBLdynMonat"), indexation: n("Idx{B}Riester"),
                                 taxableShare: n("TaxShare{B}Riester"))
        riesterBCapital = o("VBLdynKapital")
        privateBCapital = o("SignalKapitalReal")
        privateBCapitalYear = Int(o("SignalRegulaerJahr").rounded())
        privateBCapitalTaxableShare = o("SignalKapitalSteuerAnteil")

        property = PropertySale(sellByDefault: o("ImmobilienVerkaufJN") >= 0.5,
                                saleYear: Int(o("ImmobilienVerkaufJahr", Double(workStopYear)).rounded()),
                                value: o("ImmobilienWert"), priceIsNominal: nominal("ImmobilienPreisBasis"),
                                monthlyRent: o("ImmobilienMieteMonatlich"),
                                monthlyOwnerCosts: o("ImmobilienEigentuemerkosten"))
        purchasingPowerAdjusted = o("KKFlag") >= 0.5
        extraFlows = plan.extraFlows

        inheritanceYear = Int(o("ErbeJahr").rounded())
        var planned = o("ErbeBetrag") * o("ErbeNetFactor", 1)
        if nominal("ErbeBasis") {
            planned /= pow(1 + inflation, Double(max(0, inheritanceYear - startYear)))
        }
        inheritancePlanned = max(0, planned)
        inheritanceAmount = o("ErbeAktiv") >= 0.5 ? max(0, o("ErbeNettoReal")) : 0
        let horizon = Int(o("ZielJahr", Double(endYear)).rounded())
        horizonYear = min(max(horizon, startYear), max(startYear, endYear))

        if !missing.isEmpty { throw PlanDataError.missingParameters(missing.sorted()) }
        if endYear < startYear { throw PlanDataError.missingParameters(["EndYear"]) }
    }

    /// Der Plan, wie er in der Excel-Datei steht – Startwerte für die Eingaben der App.
    public var baseScenario: Scenario {
        Scenario(workStopYear: workStopYear, nominalReturn: nominalReturn, inflation: inflation,
                 monthlyNeed: monthlyNeed, etfMonthly: etfMonthly, initialCapital: initialCapital,
                 personA67: personA.choose67, personB67: personB.choose67,
                 sellProperty: property.sellByDefault, propertySaleYear: property.saleYear,
                 propertyPrice: property.value, propertyPriceIsNominal: property.priceIsNominal,
                 propertyMonthlyRent: property.monthlyRent, propertyMonthlyOwnerCosts: property.monthlyOwnerCosts,
                 inheritanceAmount: inheritanceAmount, inheritanceYear: inheritanceYear, horizonYear: horizonYear)
    }
}
