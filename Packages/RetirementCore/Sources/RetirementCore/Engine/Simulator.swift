import Foundation

/// Eine Jahreszeile – entspricht einer Zeile im Blatt „Simulation (real)“ (alle Beträge in heutigen €).
public struct YearRow: Identifiable, Hashable, Sendable {
    public var id: Int { year }
    public let year: Int
    public let ageA: Int
    public let ageB: Int
    public let salary: Double
    public let azk: Double
    public let pensionsA: Double
    public let pensionsB: Double
    /// Saldo aller Einmalflüsse wie in Excel-Spalte „Lump“: Einmalzahlungen abzüglich Versicherungs-Mehrbeiträge.
    public let lumpSums: Double
    /// Nur die Einmalzahlungen (Kapitalauszahlungen, Erbe, Immobilienverkauf) – nie negativ.
    public let oneOffPayments: Double
    /// Versicherungs-Mehrbeiträge des Jahres (z. B. SIGNAL-Dynamik) als positive Ausgabe.
    public let extraPremiums: Double
    public let totalIncome: Double
    public let need: Double
    public let etfContribution: Double
    public let extraContribution: Double
    public let withdrawal: Double
    public let netFlow: Double
    public let beginCapital: Double
    public let endCapital: Double
    /// Endkapital ohne Untergrenze 0 (negativ = Deckungslücke).
    public let unclampedEndCapital: Double
    public let costBasis: Double
    public let gainRatio: Double
    public let grossWithdrawal: Double
    public let taxPaid: Double
    /// Teil des Bedarfs, der weder aus Einnahmen noch aus dem (leeren) Depot gedeckt werden kann.
    public let shortfall: Double
    public let nominalReturn: Double
    /// Umrechnungsfaktor heutige € → nominale € für Jahresflüsse (Inflation bis Jahresbeginn).
    public let nominalFlowFactor: Double
    /// Umrechnungsfaktor für Kapital zum Jahresende.
    public let nominalCapitalFactor: Double

    /// Alle Ausgaben des Jahres: Bedarf (inkl. Miete und PKV) plus Versicherungs-Mehrbeiträge.
    public var spending: Double { need + extraPremiums }
    /// Einnahmen ohne Abzug der Mehrbeiträge (diese stehen in `spending`).
    public var grossIncome: Double { totalIncome + extraPremiums }
    /// Teil der Ausgaben, der tatsächlich aus dem Depot bezahlt wird (ohne Steuer auf den Verkauf).
    public var depotFunding: Double { max(0, min(withdrawal - shortfall, spending - min(spending, grossIncome))) }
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
    /// Machbar, wenn das Kapital bis zum Planungshorizont nie negativ wird (wie im Blatt „RetirementFinder“).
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

    /// Niedrigster Kapitalstand zwischen Arbeitsende und dem Rentenbeginn beider.
    public var minimumBridgeCapital: Double {
        let end = max(derived.pensionStartA, derived.pensionStartB)
        return rows.filter { $0.year >= scenario.workStopYear && $0.year <= end }.map(\.endCapital).min() ?? 0
    }

    public var totalTaxPaid: Double { rows.map(\.taxPaid).reduce(0, +) }
    public var totalShortfall: Double { rows.map(\.shortfall).reduce(0, +) }
}

public enum Simulator {
    /// Rechnet ein Szenario Jahr für Jahr durch.
    /// - Parameter nominalReturns: optional abweichende nominale Rendite je Jahr (Monte Carlo); Index 0 = Startjahr.
    public static func run(_ m: ModelInputs, scenario s: Scenario, nominalReturns: [Double]? = nil) -> SimulationResult {
        let d = DerivedValues(inputs: m, scenario: s)
        let w = s.workStopYear
        let inflation = s.inflation
        let tax = m.effectiveCapitalGainsTax
        let exemption = m.partialExemption
        let annualNeed = s.monthlyNeed * 12

        func realFactor(_ indexation: Double, since start: Int, year: Int) -> Double {
            pow((1 + indexation) / (1 + inflation), Double(year - start))
        }

        var rows: [YearRow] = []
        rows.reserveCapacity(max(0, m.endYear - m.startYear + 1))
        var capital = s.initialCapital
        var costBasis = s.initialCapital * m.initialCostBasisRatio

        for year in m.startYear...m.endYear {
            let t = year - m.startYear

            let salary = year < w ? (m.personA.monthlyNetSalary + m.personB.monthlyNetSalary) * 12 : 0

            let azk: Double
            if d.azkReleaseAllowed {
                azk = (year >= w && year <= w + m.azkYears - 1) ? d.azkAnnualNet : 0
            } else {
                // „Störfall“: Auszahlung des gesamten Guthabens im letzten Gehaltsjahr
                azk = year == w - 1 ? d.azkGrossTotal * m.azkNetFactor : 0
            }

            var pensionsA = 0.0
            if year >= d.pensionStartA {
                pensionsA += (d.statutoryA * realFactor(m.statutoryIndexation, since: d.pensionStartA, year: year)
                    * d.netFactorStatutoryA
                    + (d.bavAMonthly + d.fioneerMonthly) * realFactor(m.bavA.indexation, since: d.pensionStartA, year: year)
                    * m.bavA.netFactor) * 12
            }
            if year >= m.riesterA.startYear {
                pensionsA += d.riesterAEffective * realFactor(m.riesterA.indexation, since: m.riesterA.startYear, year: year)
                    * m.riesterA.netFactor * 12
            }
            if year >= m.ruerupA.startYear {
                pensionsA += d.ruerupAEffective * realFactor(m.ruerupA.indexation, since: m.ruerupA.startYear, year: year)
                    * m.ruerupA.netFactor * 12
            }
            if year >= m.dv2A.startYear {
                pensionsA += d.dv2AMonthly * realFactor(m.dv2A.indexation, since: m.dv2A.startYear, year: year)
                    * m.dv2A.netFactor * 12
            }

            var pensionsB = 0.0
            if year >= d.pensionStartB {
                pensionsB += (d.statutoryB * realFactor(m.statutoryIndexation, since: d.pensionStartB, year: year)
                    * d.netFactorStatutoryB
                    + d.bavB * realFactor(m.bavBIndexation, since: d.pensionStartB, year: year) * m.bavBNetFactor) * 12
            }
            if year >= m.privateB.startYear {
                pensionsB += d.privateBMonthly * realFactor(m.privateB.indexation, since: m.privateB.startYear, year: year)
                    * m.privateB.netFactor * 12
            }
            if year >= m.riesterB.startYear {
                pensionsB += d.riesterBMonthly * realFactor(m.riesterB.indexation, since: m.riesterB.startYear, year: year)
                    * m.riesterB.netFactor * 12
            }

            let inheritance = (s.inheritanceAmount > 0 && year == s.inheritanceYear) ? s.inheritanceAmount : 0
            let lumps = (year == m.lumpYear ? d.lumpNet : 0) + (year == m.lumpBYear ? d.lumpBNet : 0)
                + (year == m.riesterA.startYear ? d.riesterLumpNet : 0) + (d.bavPayouts[year] ?? 0)
                + (year == w ? d.propertySaleValue : 0) + (d.extraFlows[year] ?? 0) + inheritance
            let income = salary + azk + pensionsA + pensionsB + lumps
            let extraPremiums = max(0, -(d.extraFlows[year] ?? 0))

            var need = year >= w ? annualNeed : s.annualNeedWorkPhase
            if year >= w {
                func pkv(_ p: ModelInputs.Person, subsidy: Double, pensionStart: Int) -> Double {
                    let relief = year >= p.pkvReliefStart
                        ? p.pkvRelief * realFactor(p.pkvReliefIndexation, since: m.startYear, year: year) : 0
                    let premium = max(0, p.pkvMonthly * pow(1 + m.pkvRealGrowth, Double(t)) - relief) * 12
                    return premium - (year >= pensionStart ? subsidy : 0)
                }
                need += pkv(m.personA, subsidy: d.pkvSubsidyA, pensionStart: d.pensionStartA)
                need += pkv(m.personB, subsidy: d.pkvSubsidyB, pensionStart: d.pensionStartB)
                need += d.propertyAnnualRent
            }

            let etf = year < w ? s.etfMonthly * 12 : 0
            let extra = max(0, income - need - etf)
            let withdrawal = max(0, need + etf - income)

            if t > 0 { costBasis /= (1 + inflation) } // Einstand ist nominal fix → real jedes Jahr weniger wert
            costBasis = max(0, costBasis)
            // Gewinnanteil kann real nur zwischen 0 % und 100 % liegen
            let gainRatio = capital > 0 ? min(1, max(0, (capital - costBasis) / capital)) : 0

            // Brutto-Verkauf, der nötig wäre, um die Netto-Entnahme samt Abgeltungsteuer zu decken (wie in Excel)
            let required: Double
            if withdrawal <= 0 {
                required = 0
            } else if withdrawal * gainRatio * (1 - exemption) <= m.saverAllowance {
                required = withdrawal
            } else {
                required = (withdrawal - m.saverAllowance * tax) / (1 - gainRatio * (1 - exemption) * tax)
            }
            // Mehr als im Depot liegt, kann nicht verkauft werden – der Rest ist eine Deckungslücke
            let available = max(0, capital + etf + extra)
            let grossWithdrawal = min(required, available)
            let taxPaid = grossWithdrawal < required
                ? max(0, grossWithdrawal * gainRatio * (1 - exemption) - m.saverAllowance) * tax
                : required - withdrawal
            let shortfall = max(0, withdrawal - (grossWithdrawal - taxPaid))

            let netFlow = etf + extra - grossWithdrawal
            var nominal = nominalReturns.map { t < $0.count ? $0[t] : s.nominalReturn } ?? s.nominalReturn
            if let stress = s.stress, stress.applies(to: year) { nominal = stress.crashReturn }
            let real = (1 + nominal) / (1 + inflation) - 1
            // Ohne Untergrenze: negativ = Deckungslücke (Kriterium „machbar“ wie im Blatt RetirementFinder)
            let unclamped = (capital + etf + extra - required) * (1 + real)
            let end = max(0, (capital + netFlow) * (1 + real))
            let endBasis = max(0, costBasis + etf + extra - grossWithdrawal * (1 - gainRatio))

            rows.append(YearRow(
                year: year, ageA: year - m.personA.birthYear, ageB: year - m.personB.birthYear,
                salary: salary, azk: azk, pensionsA: pensionsA, pensionsB: pensionsB, lumpSums: lumps,
                oneOffPayments: max(0, lumps + extraPremiums), extraPremiums: extraPremiums,
                totalIncome: income, need: need, etfContribution: etf, extraContribution: extra,
                withdrawal: withdrawal, netFlow: netFlow, beginCapital: capital, endCapital: end,
                unclampedEndCapital: unclamped, costBasis: costBasis, gainRatio: gainRatio,
                grossWithdrawal: grossWithdrawal, taxPaid: taxPaid, shortfall: shortfall, nominalReturn: nominal,
                nominalFlowFactor: pow(1 + inflation, Double(t)),
                nominalCapitalFactor: pow(1 + inflation, Double(t + 1))))

            capital = end
            costBasis = endBasis
        }
        return SimulationResult(scenario: s, derived: d, rows: rows)
    }
}
