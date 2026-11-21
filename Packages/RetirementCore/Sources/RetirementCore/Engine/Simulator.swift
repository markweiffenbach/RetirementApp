import Foundation

/// Eine Jahreszeile – entspricht einer Zeile im Blatt „Simulation“ (alle Beträge in heutigen €).
public struct YearRow: Identifiable, Hashable, Sendable {
    public var id: Int { year }
    public let year: Int
    public let ageA: Int
    public let ageB: Int
    /// Netto-Gehälter (nur bis zum Arbeitsende).
    public let salary: Double
    /// Zeitwertkonto nach Steuern und Sozialabgaben.
    public let azk: Double
    /// Renten nach Steuern.
    public let pensionsA: Double
    public let pensionsB: Double
    /// Einmalzahlungen nach Steuern: Kapitalauszahlungen, Erbe, Immobilienverkauf.
    public let oneOffPayments: Double
    /// Dieselben Größen vor Steuern.
    public let azkGross: Double
    public let pensionsAGross: Double
    public let pensionsBGross: Double
    public let oneOffPaymentsGross: Double
    /// Zusätzliche Einkommensteuer inkl. Soli auf Zeitwertkonto, Renten und Kapitalauszahlungen (nach Tarif).
    public let incomeTax: Double
    /// Sozialabgaben auf das Zeitwertkonto.
    public let socialContributions: Double
    /// Einnahmen netto: Gehalt, Zeitwertkonto, Renten und Einmalzahlungen.
    public let totalIncome: Double
    /// Bedarf des Jahres inkl. PKV und – nach einem Immobilienverkauf – Wohnkosten.
    public let need: Double
    /// PKV-Beiträge abzüglich Zuschuss der Rentenversicherung (nur ab Arbeitsende Teil des Bedarfs).
    public let healthInsurance: Double
    /// Versicherungs-Mehrbeiträge des Jahres (z. B. SIGNAL-Dynamik).
    public let extraPremiums: Double
    /// Was über die Ausgaben hinaus hereinkommt, fließt ins Depot.
    public let deposit: Double
    /// Was fehlt, wird dem Depot entnommen (netto, ohne Abgeltungsteuer).
    public let withdrawal: Double
    public let beginCapital: Double
    public let endCapital: Double
    /// Endkapital ohne Untergrenze 0 (negativ = Deckungslücke).
    public let unclampedEndCapital: Double
    public let costBasis: Double
    public let gainRatio: Double
    /// Verkauf aus dem Depot inkl. Abgeltungsteuer.
    public let grossWithdrawal: Double
    /// Abgeltungsteuer inkl. Soli auf den Gewinnanteil der Entnahme.
    public let taxPaid: Double
    /// Teil der Ausgaben, der weder aus Einnahmen noch aus dem (leeren) Depot gedeckt werden kann.
    public let shortfall: Double
    public let nominalReturn: Double
    /// Anteil des Jahres, der zählt: im Startjahr nur der Rest ab dem Datum des Depotstands, sonst 1.
    public let yearFraction: Double
    /// Umrechnungsfaktor heutige € → nominale € für Jahresflüsse (Inflation bis Jahresbeginn).
    public let nominalFlowFactor: Double
    /// Umrechnungsfaktor für Kapital zum Jahresende.
    public let nominalCapitalFactor: Double

    /// Alle Ausgaben des Jahres: Bedarf (inkl. PKV und Wohnkosten) plus Versicherungs-Mehrbeiträge.
    public var spending: Double { need + extraPremiums }
}

public struct SimulationResult: Sendable {
    public let scenario: Scenario
    public let derived: DerivedValues
    public let rows: [YearRow]

    /// Jahr, bis zu dem das Geld reichen soll (Planungshorizont; höchstens das Modell-Endjahr).
    public var horizonYear: Int {
        let last = rows.last?.year ?? scenario.horizonYear
        return scenario.horizonYear > 0 ? min(scenario.horizonYear, last) : last
    }

    /// Niedrigster Kapitalstand ohne Untergrenze bis zum Planungshorizont.
    public var minUnclampedCapital: Double {
        let horizon = horizonYear
        return rows.filter { $0.year <= horizon }.map(\.unclampedEndCapital).min() ?? 0
    }
    /// Machbar, wenn das Kapital bis zum Planungshorizont nie negativ wird.
    public var isFeasible: Bool { minUnclampedCapital >= 0 }
    public var depletionYear: Int? {
        let horizon = horizonYear
        return rows.first { $0.year <= horizon && $0.unclampedEndCapital < 0 }?.year
    }
    /// Depot am Ende des Planungshorizonts (heutige €).
    public var capitalAtHorizon: Double { row(horizonYear)?.endCapital ?? 0 }

    public func row(_ year: Int) -> YearRow? { rows.first { $0.year == year } }

    public var capitalAtWorkStop: Double { row(scenario.workStopYear)?.endCapital ?? 0 }
    public var endCapital: Double { rows.last?.endCapital ?? 0 }

    /// Niedrigster Depotstand ab dem Arbeitsende bis zum Planungshorizont (wie im Dashboard der Tabelle).
    public var minimumCapitalAfterWorkStop: Double {
        let horizon = horizonYear
        return rows.filter { $0.year >= scenario.workStopYear && $0.year <= horizon }.map(\.endCapital).min() ?? 0
    }

    /// Niedrigster Kapitalstand zwischen Arbeitsende und dem Rentenbeginn beider.
    public var minimumBridgeCapital: Double {
        let end = max(derived.pensionStartA, derived.pensionStartB)
        return rows.filter { $0.year >= scenario.workStopYear && $0.year <= end }.map(\.endCapital).min() ?? 0
    }

    /// Abgeltungsteuer auf Depotentnahmen über alle Jahre.
    public var totalTaxPaid: Double { rows.map(\.taxPaid).reduce(0, +) }
    /// Einkommensteuer und Soli auf Zeitwertkonto, Renten und Kapitalauszahlungen über alle Jahre.
    public var totalIncomeTax: Double { rows.map(\.incomeTax).reduce(0, +) }
    public var totalShortfall: Double { rows.map(\.shortfall).reduce(0, +) }
}

public enum Simulator {
    /// Rechnet die Eingaben Jahr für Jahr durch – derselbe Rechenweg wie das Blatt „Simulation“.
    /// - Parameter nominalReturns: optional abweichende nominale Jahresrendite je Jahr (Monte Carlo); Index 0 = Startjahr.
    public static func run(_ m: ModelInputs, scenario s: Scenario, nominalReturns: [Double]? = nil) -> SimulationResult {
        let d = DerivedValues(inputs: m, scenario: s)
        let w = s.workStopYear
        let start = m.startYear
        let inflation = s.inflation
        let capitalGainsTax = m.effectiveCapitalGainsTax
        let exemption = m.partialExemption
        let a = m.personA
        let b = m.personB

        func realFactor(_ indexation: Double, since first: Int, year: Int) -> Double {
            pow((1 + indexation) / (1 + inflation), Double(year - first))
        }
        /// Jahresbetrag einer Rente: im Startjahr anteilig ab dem Monat des Rentenbeginns.
        func annual(_ monthly: Double, start first: Int, month: Int, indexation: Double, since: Int, year: Int) -> Double {
            guard year >= first else { return 0 }
            let share = year == first ? Double(13 - month) / 12 : 1
            return monthly * 12 * realFactor(indexation, since: since, year: year) * share
        }

        var rows: [YearRow] = []
        rows.reserveCapacity(max(0, m.endYear - start + 1))
        var capital = s.initialCapital
        var costBasis = s.initialCapital * m.initialCostBasisRatio
        var previousFraction = 1.0

        for year in start...m.endYear {
            let t = year - start
            let fraction = t == 0 ? m.startFraction : 1
            let working = year < w

            let salary = working ? (a.monthlyNetSalary + b.monthlyNetSalary) * 12 : 0

            // Zeitwertkonto: Freistellung in gleichen Jahresbeträgen oder – vor dem Freistellungsalter –
            // Auszahlung des ganzen Guthabens im letzten Gehaltsjahr
            let releasing = d.azkReleaseAllowed && year >= w && year <= w + m.azkYears - 1
            let lumpOut = !d.azkReleaseAllowed && year == w - 1
            let azkGross = releasing ? d.azkAnnualGross : (lumpOut ? d.azkGrossTotal : 0)

            // Renten brutto
            let startA = d.pensionStartA
            let startB = d.pensionStartB
            let statutoryA = annual(d.statutoryA, start: startA, month: a.pensionStartMonth,
                                    indexation: m.statutoryIndexation, since: start, year: year)
            let companyA = annual(d.bavAMonthly + d.fioneerMonthly, start: startA, month: a.pensionStartMonth,
                                  indexation: m.bavA.indexation, since: startA, year: year)
            let riesterA = annual(d.riesterAEffective, start: m.riesterA.startYear, month: m.riesterA.startMonth,
                                  indexation: m.riesterA.indexation, since: m.riesterA.startYear, year: year)
            let ruerupA = annual(d.ruerupAEffective, start: m.ruerupA.startYear, month: m.ruerupA.startMonth,
                                 indexation: m.ruerupA.indexation, since: m.ruerupA.startYear, year: year)
            let dv2A = annual(d.dv2AMonthly, start: m.dv2A.startYear, month: m.dv2A.startMonth,
                              indexation: m.dv2A.indexation, since: m.dv2A.startYear, year: year)
            let statutoryB = annual(d.statutoryB, start: startB, month: b.pensionStartMonth,
                                    indexation: m.statutoryIndexation, since: start, year: year)
            let companyB = annual(d.bavB, start: startB, month: b.pensionStartMonth,
                                  indexation: m.bavBIndexation, since: startB, year: year)
            let riesterB = annual(d.riesterBMonthly, start: m.riesterB.startYear, month: m.riesterB.startMonth,
                                  indexation: m.riesterB.indexation, since: m.riesterB.startYear, year: year)
            let privateB = annual(d.privateBMonthly, start: m.privateB.startYear, month: m.privateB.startMonth,
                                  indexation: m.privateB.indexation, since: m.privateB.startYear, year: year)
            let grossA = statutoryA + companyA + riesterA + ruerupA + dv2A
            let grossB = statutoryB + companyB + riesterB + privateB
            let taxableA = statutoryA * d.taxShareStatutoryA + companyA * m.bavA.taxableShare
                + riesterA * m.riesterA.taxableShare + ruerupA * m.ruerupA.taxableShare + dv2A * m.dv2A.taxableShare
            let taxableB = statutoryB * d.taxShareStatutoryB + companyB * m.bavBTaxableShare
                + riesterB * m.riesterB.taxableShare + privateB * m.privateB.taxableShare

            // Einmalzahlungen brutto
            let bavCapital = d.bavPayouts[year] ?? 0
            let policy = year == m.lumpYear ? m.lumpGross : 0
            let partialCapital = (year == m.riesterA.startYear ? d.riesterACapital : 0)
                + (year == m.riesterB.startYear ? d.riesterBCapital : 0)
            let privateCapital = year == m.privateBCapitalYear ? d.privateBCapital : 0
            let inheritance = (s.inheritanceAmount > 0 && year == s.inheritanceYear) ? s.inheritanceAmount : 0
            let proceeds = year == s.propertySaleYear ? d.propertyProceeds : 0
            let lumps = bavCapital + policy + partialCapital + privateCapital + inheritance + proceeds

            // Krankenversicherung: Beitrag und Zuschuss der Rentenversicherung (folgt der gesetzlichen Rente).
            // Es gilt der jüngste Updates-Log-Eintrag aus diesem oder einem früheren Jahr, sonst der Wert aus
            // „Eingaben“. Der Beitrag (Euro seines Stand-Jahres) wird in heutige Kaufkraft umgerechnet und ab
            // dort mit der realen PKV-Steigerung fortgeschrieben – wie Blatt „Simulation“, Spalten „PKV …“.
            func premium(_ p: ModelInputs.Person) -> Double {
                let (monthly, baseYear) = p.pkvUpdates.last(where: { $0.year <= year }).map { ($0.monthly, $0.year) }
                    ?? (p.pkvMonthly, m.pkvBaseYear)
                let current = monthly * pow(1 + inflation, Double(start - baseYear))
                    * pow(1 + m.pkvRealGrowth, Double(year - baseYear))
                let relief = year >= p.pkvReliefStart
                    ? p.pkvRelief * realFactor(p.pkvReliefIndexation, since: start, year: year) : 0
                return max(0, current - relief) * 12
            }
            let premiumA = premium(a)
            let premiumB = premium(b)
            let premiums = premiumA + premiumB
            let subsidy = min(premiumA, m.pkvSubsidyRate * statutoryA) + min(premiumB, m.pkvSubsidyRate * statutoryB)

            // Einkommensteuer nach Tarif: Steuer auf alles zusammen minus Steuer auf die Gehälter allein
            let fifthAzk = (lumpOut && m.azkLumpFifthRule) ? azkGross : 0
            let fifthBav = m.bavPayouts.fifthRule ? bavCapital * m.bavA.taxableShare : 0
            let taxableLumps = bavCapital * m.bavA.taxableShare - fifthBav + (year == m.lumpYear ? m.lumpTaxable : 0)
                + partialCapital + privateCapital * m.privateBCapitalTaxableShare
            let regular = azkGross - fifthAzk + taxableA + taxableB + taxableLumps
            let fifth = fifthAzk + fifthBav
            let pkvDeduction = max(0, m.pkvDeductibleShare * premiums * (working ? 0.5 : 1) - (working ? 0 : subsidy))
            let releaseDeduction = (d.azkReleaseAllowed && azkGross > 0)
                ? m.employeeAllowance + m.pensionInsuranceRate * min(azkGross, m.pensionCeiling) : 0
            let deductions = pkvDeduction + m.flatDeductions + releaseDeduction
            var salaryBase = 0.0
            if working {
                let grossSalaryA = m.azkSalaryBase
                    * (1 - (year >= m.azkContributionStartYear ? m.azkContributionRate : 0))
                salaryBase = grossSalaryA + m.grossSalaryB - 2 * m.employeeAllowance
                    - m.pensionInsuranceRate * (min(grossSalaryA, m.pensionCeiling) + min(m.grossSalaryB, m.pensionCeiling))
            }
            let rawIncome = salaryBase + regular - deductions
            let taxRegular = m.tariff.splittingTax(max(0, rawIncome))
            let incomeTaxTotal: Double
            if fifth > 0 {
                // Fünftelregelung: Steuer auf ein Fünftel der Einmalzahlung, mal fünf
                incomeTaxTotal = rawIncome >= 0
                    ? taxRegular + 5 * (m.tariff.splittingTax(rawIncome + fifth / 5) - taxRegular)
                    : 5 * m.tariff.splittingTax(max(0, rawIncome + fifth) / 5)
            } else {
                incomeTaxTotal = taxRegular
            }
            let taxAll = incomeTaxTotal + m.solidarity.surcharge(on: incomeTaxTotal)
            let taxSalary = m.tariff.splittingTax(max(0, salaryBase - deductions))
            let taxSalaryAll = taxSalary + m.solidarity.surcharge(on: taxSalary)
            let incomeTax = max(0, taxAll - taxSalaryAll)
            let social = d.azkReleaseAllowed
                ? (m.pensionInsuranceRate + m.unemploymentInsuranceRate) * min(azkGross, m.pensionCeiling)
                : m.azkLumpSocialRate * azkGross

            // Steuer den Quellen zuordnen (nur für die Anzeige)
            let taxOnFifth = fifth > 0
                ? min(incomeTax, (incomeTaxTotal - taxRegular) * (incomeTaxTotal > 0 ? taxAll / incomeTaxTotal : 1)) : 0
            let rateRegular = regular > 0 ? (incomeTax - taxOnFifth) / regular : 0
            let rateFifth = fifth > 0 ? taxOnFifth / fifth : 0
            let azkNet = azkGross - social - rateRegular * (azkGross - fifthAzk) - rateFifth * fifthAzk
            let pensionsA = grossA - rateRegular * taxableA
            let pensionsB = grossB - rateRegular * taxableB
            let oneOff = lumps - rateRegular * taxableLumps - rateFifth * fifthBav
            let income = salary + azkGross + grossA + grossB + lumps - incomeTax - social

            // Ausgaben: bis zum Arbeitsende Netto-Gehälter minus Sparrate, danach Bedarf plus PKV
            let extraPremiums = max(0, -(d.extraFlows[year] ?? 0))
            let healthInsurance = working ? 0 : premiums - subsidy
            let need = (working ? d.annualNeedWorkPhase : s.monthlyNeed * 12 + healthInsurance)
                + (year >= s.propertySaleYear ? d.propertyAnnualHousing : 0)
            let spending = need + extraPremiums

            // Saldo: Einmalzahlungen zählen voll, alles Laufende im Startjahr nur anteilig
            let net = fraction * (income - oneOff - spending) + oneOff
            let deposit = max(0, net)
            let withdrawal = max(0, -net)

            // Der Einstand ist nominal fix → real wird er jedes Jahr weniger wert
            if t > 0 { costBasis /= pow(1 + inflation, previousFraction) }
            costBasis = max(0, costBasis)
            // Gewinnanteil kann nur zwischen 0 % und 100 % liegen
            let gainRatio = capital > 0 ? min(1, max(0, (capital - costBasis) / capital)) : 0

            // Brutto-Verkauf, der nötig ist, um die Netto-Entnahme samt Abgeltungsteuer zu decken
            let required: Double
            if withdrawal <= 0 {
                required = 0
            } else if withdrawal * gainRatio * (1 - exemption) <= m.saverAllowance {
                required = withdrawal
            } else {
                required = (withdrawal - m.saverAllowance * capitalGainsTax)
                    / (1 - gainRatio * (1 - exemption) * capitalGainsTax)
            }
            // Mehr als im Depot liegt, kann nicht verkauft werden – der Rest ist eine Deckungslücke
            let available = max(0, capital + deposit)
            let grossWithdrawal = min(required, available)
            let taxPaid = grossWithdrawal < required
                ? max(0, grossWithdrawal * gainRatio * (1 - exemption) - m.saverAllowance) * capitalGainsTax
                : required - withdrawal
            let shortfall = max(0, withdrawal - (grossWithdrawal - taxPaid))

            var nominal = nominalReturns.map { t < $0.count ? $0[t] : s.nominalReturn } ?? s.nominalReturn
            if let stress = s.stress, stress.applies(to: year) { nominal = stress.crashReturn }
            let growth = pow((1 + nominal) / (1 + inflation), fraction)
            // Ohne Untergrenze: negativ = Deckungslücke (Kriterium „machbar“)
            let unclamped = (capital + deposit - required) * growth
            let end = max(0, (capital + deposit - grossWithdrawal) * growth)
            let endBasis = max(0, costBasis + deposit - grossWithdrawal * (1 - gainRatio))

            rows.append(YearRow(
                year: year, ageA: year - a.birthYear, ageB: year - b.birthYear,
                salary: salary, azk: azkNet, pensionsA: pensionsA, pensionsB: pensionsB, oneOffPayments: oneOff,
                azkGross: azkGross, pensionsAGross: grossA, pensionsBGross: grossB, oneOffPaymentsGross: lumps,
                incomeTax: incomeTax, socialContributions: social, totalIncome: income, need: need,
                healthInsurance: healthInsurance, extraPremiums: extraPremiums, deposit: deposit,
                withdrawal: withdrawal, beginCapital: capital, endCapital: end, unclampedEndCapital: unclamped,
                costBasis: costBasis, gainRatio: gainRatio, grossWithdrawal: grossWithdrawal, taxPaid: taxPaid,
                shortfall: shortfall, nominalReturn: nominal, yearFraction: fraction,
                nominalFlowFactor: pow(1 + inflation, Double(t)),
                nominalCapitalFactor: pow(1 + inflation, Double(t) + m.startFraction)))

            capital = end
            costBasis = endBasis
            previousFraction = fraction
        }
        return SimulationResult(scenario: s, derived: d, rows: rows)
    }
}
