import XCTest
@testable import RetirementCore

final class TaxTariffTests: XCTestCase {
    func testNoTaxBelowBasicAllowance() throws {
        let tariff = try Fixtures.inputs().tariff
        XCTAssertEqual(tariff.splittingTax(2 * 12_348), 0)
    }

    func testTariffIsContinuousAtZoneBorders() throws {
        let tariff = try Fixtures.inputs().tariff
        for border in [tariff.zone1End, tariff.zone2End] {
            let below = tariff.splittingTax(2 * border - 0.02)
            let above = tariff.splittingTax(2 * border + 0.02)
            XCTAssertEqual(below, above, accuracy: 5, "Sprung an Zonengrenze \(border)")
        }
    }

    func testTaxIsMonotonic() throws {
        let tariff = try Fixtures.inputs().tariff
        var previous = -1.0
        for income in stride(from: 0.0, through: 700_000, by: 5_000) {
            let tax = tariff.splittingTax(income)
            XCTAssertGreaterThanOrEqual(tax, previous)
            previous = tax
        }
    }

    func testSolidaritySurchargeHasExemptionAndPhaseIn() throws {
        let soli = try Fixtures.inputs().solidarity
        XCTAssertEqual(soli.surcharge(on: 40_700), 0, "bis zur Freigrenze kein Soli")
        XCTAssertEqual(soli.surcharge(on: 45_000), 0.119 * 4_300, accuracy: 1e-9, "Milderungszone")
        XCTAssertEqual(soli.surcharge(on: 100_000), 5_500, accuracy: 1e-9, "voller Satz")
    }
}

final class SimulatorTests: XCTestCase {
    /// Die Rechnung beginnt am Datum des Depotstands: Vom Startjahr zählt nur der Rest (hier die Hälfte).
    func testFirstYearCountsOnlyTheRestOfTheYear() throws {
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
        let first = try XCTUnwrap(result.rows.first)
        // Erwerbsphase: Netto 4.500 €/Monat = 54.000 €; Sparrate 6.000 € → Bedarf 48.000 €
        XCTAssertEqual(first.totalIncome, 54_000, accuracy: 0.001)
        XCTAssertEqual(first.need, 48_000, accuracy: 0.001)
        XCTAssertEqual(first.yearFraction, 0.5)
        XCTAssertEqual(first.deposit, 3_000, accuracy: 0.001, "halbes Jahr Sparrate")
        XCTAssertEqual(first.withdrawal, 0)
        XCTAssertEqual(first.endCapital, (200_000 + 3_000) * pow(1.05 / 1.02, 0.5), accuracy: 0.001)
        XCTAssertEqual(result.rows[1].yearFraction, 1)
        XCTAssertEqual(result.rows[1].deposit, 6_000, accuracy: 0.001)
        XCTAssertEqual(result.rows.count, 2070 - 2026 + 1)

        // Depotstand vom 1. Januar: das ganze Jahr zählt
        let full = try Fixtures.inputs(overrides: ["StartAnteil": .number(1)])
        let fullYear = try XCTUnwrap(Simulator.run(full, scenario: full.baseScenario).rows.first)
        XCTAssertEqual(fullYear.deposit, 6_000, accuracy: 0.001)
        XCTAssertEqual(fullYear.endCapital, 206_000 * 1.05 / 1.02, accuracy: 0.001)
    }

    func testCostBasisIsDeflatedInRealTerms() throws {
        let m = try Fixtures.inputs()
        let rows = Simulator.run(m, scenario: m.baseScenario).rows
        XCTAssertEqual(rows[0].costBasis, 160_000, accuracy: 0.001)
        // Nach dem halben Startjahr wird der Einstand um ein halbes Jahr Inflation entwertet, danach um ein ganzes
        XCTAssertEqual(rows[1].costBasis, (160_000 + 3_000) / pow(1.02, 0.5), accuracy: 0.001)
        XCTAssertEqual(rows[2].costBasis, (rows[1].costBasis + 6_000) / 1.02, accuracy: 0.001)
    }

    func testWithdrawalIncludesCapitalGainsTax() throws {
        var m = try Fixtures.inputs()
        m.initialCostBasisRatio = 0.2
        var s = m.baseScenario
        s.workStopYear = 2027
        let result = Simulator.run(m, scenario: s)
        let row = try XCTUnwrap(result.rows.first { $0.withdrawal > 10_000 })
        XCTAssertGreaterThan(row.grossWithdrawal, row.withdrawal)
        let taxable = row.grossWithdrawal * row.gainRatio * (1 - m.partialExemption) - m.saverAllowance
        XCTAssertEqual(row.taxPaid, taxable * m.effectiveCapitalGainsTax, accuracy: 0.01)
        XCTAssertEqual(row.grossWithdrawal - row.taxPaid, row.withdrawal, accuracy: 0.01)
    }

    func testEarlierPensionHasDeduction() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.personA67 = false
        let early = DerivedValues(inputs: m, scenario: s)
        s.personA67 = true
        let regular = DerivedValues(inputs: m, scenario: s)
        XCTAssertEqual(early.accessFactorA, 1 - 0.003 * 48, accuracy: 1e-9)
        XCTAssertEqual(regular.accessFactorA, 1)
        XCTAssertLessThan(early.statutoryA, regular.statutoryA)
        XCTAssertEqual(early.pensionStartA, 2038)
        XCTAssertEqual(regular.pensionStartA, 2042)
        // Besteuerungsanteil der gesetzlichen Rente nach dem Jahr des Rentenbeginns
        XCTAssertEqual(early.taxShareStatutoryA, 0.9, accuracy: 1e-9)
        XCTAssertEqual(regular.taxShareStatutoryA, 0.92, accuracy: 1e-9)
    }

    /// Entgeltpunkte zählen ab dem Stand-Jahr bis zum letzten Gehaltsjahr – unabhängig vom Startjahr der Rechnung.
    func testPointsGrowUntilTheLastYearWithSalary() throws {
        let m = try Fixtures.inputs()
        let d = DerivedValues(inputs: m, scenario: m.baseScenario) // Arbeitsende 2035 → Punkte für 2026–2034
        XCTAssertEqual(d.pointsB, 25 + 0.8 * 9, accuracy: 1e-9)
        XCTAssertEqual(d.statutoryB, d.pointsB * 40, accuracy: 1e-9)
        let later = try Fixtures.inputs(overrides: ["PunkteStandJahr": .number(2026)])
        XCTAssertEqual(DerivedValues(inputs: later, scenario: later.baseScenario).pointsB, 25 + 0.8 * 8, accuracy: 1e-9)
    }

    func testAZKReleaseOnlyFromMinimumAge() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.workStopYear = 2031 // Alter 56 → Auszahlung auf einmal im letzten Gehaltsjahr
        let early = Simulator.run(m, scenario: s)
        XCTAssertFalse(early.derived.azkReleaseAllowed)
        XCTAssertEqual(early.row(2030)?.azkGross ?? 0, 10_000 + 60_000 * 0.1 * 4, accuracy: 0.001)
        XCTAssertEqual(early.rows.filter { $0.azkGross > 0 }.map(\.year), [2030])
        XCTAssertEqual(early.row(2030)?.socialContributions ?? 0, 34_000 * 0.02, accuracy: 0.001)

        s.workStopYear = 2035 // Alter 60 → Freistellung über 3 Jahre
        let late = Simulator.run(m, scenario: s)
        XCTAssertTrue(late.derived.azkReleaseAllowed)
        XCTAssertEqual(late.rows.filter { $0.azkGross > 0 }.map(\.year), [2035, 2036, 2037])
        XCTAssertEqual(late.row(2035)?.azkGross ?? 0, 58_000.0 / 3, accuracy: 0.001)
        // Renten- und Arbeitslosenversicherung auf das Freistellungsentgelt
        XCTAssertEqual(late.row(2035)?.socialContributions ?? 0, 58_000.0 / 3 * (0.093 + 0.013), accuracy: 0.001)
    }

    /// Wird das Zeitwertkonto auf einmal ausgezahlt, senkt die Fünftelregelung die Steuer.
    func testFifthRuleLowersTaxOnLumpSumPayout() throws {
        var m = try Fixtures.inputs(overrides: ["AZKCurrentBalance": .number(150_000)])
        var s = m.baseScenario
        s.workStopYear = 2031
        let with = try XCTUnwrap(Simulator.run(m, scenario: s).row(2030))
        m.azkLumpFifthRule = false
        let without = try XCTUnwrap(Simulator.run(m, scenario: s).row(2030))
        XCTAssertEqual(with.azkGross, 174_000, accuracy: 0.001)
        XCTAssertEqual(with.incomeTax, 63_540.60, accuracy: 0.01)
        XCTAssertEqual(without.incomeTax, 74_346.36, accuracy: 0.01)
    }

    /// Einnahmen nach Steuern = Brutto minus Einkommensteuer und Sozialabgaben; die Aufteilung auf die
    /// Quellen ergibt zusammen genau denselben Betrag.
    func testNetIncomeIsGrossMinusTaxes() throws {
        let m = try Fixtures.inputs(extraFlows: Fixtures.extraFlows)
        let result = Simulator.run(m, scenario: m.baseScenario)
        XCTAssertGreaterThan(result.totalIncomeTax, 0)
        for row in result.rows {
            let gross = row.salary + row.azkGross + row.pensionsAGross + row.pensionsBGross + row.oneOffPaymentsGross
            XCTAssertEqual(row.totalIncome, gross - row.incomeTax - row.socialContributions, accuracy: 0.01, "\(row.year)")
            let net = row.salary + row.azk + row.pensionsA + row.pensionsB + row.oneOffPayments
            XCTAssertEqual(row.totalIncome, net, accuracy: 0.01, "\(row.year)")
            XCTAssertGreaterThanOrEqual(row.incomeTax, 0)
            XCTAssertLessThanOrEqual(row.pensionsA, row.pensionsAGross + 1e-9)
        }
        // In Jahren mit Gehalt und ohne weitere Einkünfte fällt keine zusätzliche Steuer an
        XCTAssertEqual(result.row(2030)?.incomeTax ?? -1, 0)
    }

    /// Regression: Läuft das Depot leer, darf der Einstand nicht negativ werden – sonst entstehen ein
    /// Gewinnanteil über 100 %, negative Steuern und ein „Phantom-Anstieg“ des Depots.
    func testDepletedDepotStaysPlausible() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.workStopYear = 2028
        s.monthlyNeed = 8_000
        s.horizonYear = 0
        let result = Simulator.run(m, scenario: s)
        XCTAssertFalse(result.isFeasible)
        XCTAssertEqual(result.depletionYear, 2030)
        XCTAssertGreaterThan(result.totalShortfall, 0)
        for row in result.rows {
            XCTAssertGreaterThanOrEqual(row.costBasis, 0, "Einstand \(row.year)")
            XCTAssertGreaterThanOrEqual(row.gainRatio, 0, "Gewinnanteil \(row.year)")
            XCTAssertLessThanOrEqual(row.gainRatio, 1, "Gewinnanteil \(row.year)")
            XCTAssertGreaterThanOrEqual(row.taxPaid, -1e-9, "Steuer \(row.year)")
            XCTAssertGreaterThanOrEqual(row.endCapital, 0)
            XCTAssertLessThanOrEqual(row.grossWithdrawal, row.beginCapital + row.deposit + 0.01)
            XCTAssertLessThanOrEqual(row.shortfall, row.withdrawal + 0.01)
            // Ohne Einzahlung kann ein leeres Depot nicht wachsen
            if row.beginCapital == 0 && row.deposit == 0 {
                XCTAssertEqual(row.endCapital, 0, "Depot \(row.year)")
            }
        }
    }

    /// Renten beginnen im Monat des Rentenbeginns; die gesetzliche Rente wird ab heute angepasst.
    func testPensionsStartProRataAndFollowIndexation() throws {
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
        let d = result.derived
        let company = (d.bavAMonthly + d.fioneerMonthly) * 12
        XCTAssertEqual(result.row(2037)?.pensionsAGross ?? -1, 0)
        // Rentenbeginn 1. September 2038 → 4 von 12 Monaten; Rentenanpassung 1,5 % bei 2 % Inflation seit 2026
        let first = (d.statutoryA * 12 * pow(1.015 / 1.02, 12) + company) * 4 / 12
        XCTAssertEqual(result.row(2038)?.pensionsAGross ?? 0, first, accuracy: 0.001)
        let second = d.statutoryA * 12 * pow(1.015 / 1.02, 13) + company * (1.01 / 1.02)
        XCTAssertEqual(result.row(2039)?.pensionsAGross ?? 0, second, accuracy: 0.001)
    }

    /// Krankenversicherung zählt ab dem Arbeitsende zum Bedarf; der Zuschuss folgt der gesetzlichen Rente.
    func testHealthInsuranceIsPartOfNeedAfterWorkStop() throws {
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
        XCTAssertEqual(result.row(2034)?.healthInsurance ?? -1, 0, "bis zum Arbeitsende im Netto-Gehalt enthalten")
        let premiums = (500.0 + 450) * pow(1.01, 9) * 12
        let row2035 = try XCTUnwrap(result.row(2035))
        XCTAssertEqual(row2035.healthInsurance, premiums, accuracy: 0.001)
        XCTAssertEqual(row2035.need, 36_000 + premiums, accuracy: 0.001)
        // 2039 läuft die gesetzliche Rente von Person A das ganze Jahr: Zuschuss 7 % der Rente
        let row2039 = try XCTUnwrap(result.row(2039))
        let statutory = result.derived.statutoryA * 12 * pow(1.015 / 1.02, 13)
        XCTAssertEqual(row2039.healthInsurance, (500.0 + 450) * pow(1.01, 13) * 12 - 0.07 * statutory, accuracy: 0.001)
    }

    func testBAVCapitalPayoutsAndCompanyPension() throws {
        let m = try Fixtures.inputs(overrides: [
            "KKFlag": .number(0), "BAVUAVRaten": .number(1), "BAVMAVRaten": .number(1),
            "SAPBAVStart": .number(2040), "SAPBAVFaktor": .number(1),
            "AlexSAPUAVKapital": .number(10_000), "AlexSAPMAVKapital": .number(5_000),
            "FioneerAktiv": .number(1), "FioneerBasisMonat": .number(10), "FioneerZuwachsMonat": .number(1),
            "FioneerBeitragsjahreMax": .number(12), "FioneerStichjahr": .number(2025),
            "FioneerBAVStart": .number(2045), "FioneerBAVFaktor": .number(1),
            "FioneerKUBasis": .number(2_000), "FioneerKUSlope": .number(100),
            "FioneerKMBasis": .number(1_000), "FioneerKMSlope": .number(50)
        ])
        let result = Simulator.run(m, scenario: m.baseScenario) // Arbeitsende 2035 → 10 Beitragsjahre
        let d = result.derived
        // Kapital einmalig, vor Steuern: 10.000 + 5.000 im ersten Auszahlungsjahr
        XCTAssertEqual(d.bavPayouts[2040] ?? 0, 15_000, accuracy: 0.01)
        let uavCapital: Double = 2_000 + 100 * 10
        let mavCapital: Double = 1_000 + 50 * 10
        XCTAssertEqual(d.bavPayouts[2045] ?? 0, uavCapital + mavCapital, accuracy: 0.01)
        XCTAssertNil(d.bavPayouts[2041])
        XCTAssertEqual(d.fioneerMonthly, 10 + 1 * 10, accuracy: 1e-9)
        // 2040 kommt in der Fixture außerdem das Kapital der privaten Rentenversicherung von Person B
        XCTAssertEqual(result.row(2040)!.oneOffPaymentsGross, 15_000 + d.privateBCapital, accuracy: 0.01)
        XCTAssertLessThan(result.row(2040)!.oneOffPayments, result.row(2040)!.oneOffPaymentsGross, "Kapital wird versteuert")
    }

    func testCapitalPayoutIsDiscountedFromModelStart() throws {
        let m = try Fixtures.inputs(overrides: [
            "KKFlag": .number(1), "BAVUAVRaten": .number(1), "BAVMAVRaten": .number(1),
            "SAPBAVStart": .number(2040), "SAPBAVFaktor": .number(1), "FioneerAktiv": .number(0),
            "AlexSAPUAVKapital": .number(10_000), "AlexSAPMAVKapital": .number(5_000)
        ])
        let d = DerivedValues(inputs: m, scenario: m.baseScenario)
        XCTAssertEqual(d.bavPayouts[2040] ?? 0, 15_000 / pow(1.02, 14), accuracy: 0.01)
    }

    func testRiesterPartialCapital() throws {
        let m = try Fixtures.inputs(overrides: [
            "AlexRiesterRentenAnteil": .number(0.5), "AlexRiesterKapitalAnteil": .number(0.5),
            "AlexRiesterRentenfaktor": .number(40)
        ])
        let d = DerivedValues(inputs: m, scenario: m.baseScenario)
        let full = 100 - 40 * max(0, 1 - 9.0 / 15)
        XCTAssertEqual(d.riesterAEffective, full * 0.5, accuracy: 1e-9)
        XCTAssertEqual(d.riesterACapital, full / 40 * 10_000 * 0.5, accuracy: 1e-6)
    }

    /// Die Immobilie kann in jedem Jahr verkauft werden – auch vor dem Arbeitsende. Der Erlös fließt im
    /// Verkaufsjahr ins Depot, ab dann zählt die Miete abzüglich der wegfallenden Eigentümerkosten.
    func testPropertySaleAddsProceedsAndHousingCosts() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        XCTAssertFalse(s.sellProperty)
        XCTAssertEqual(s.propertySaleYear, 2040)
        let keep = Simulator.run(m, scenario: s)
        s.sellProperty = true
        let sell = Simulator.run(m, scenario: s)
        XCTAssertEqual(sell.derived.propertyProceeds, 300_000, accuracy: 0.001)
        XCTAssertEqual(sell.row(2040)!.oneOffPaymentsGross - keep.row(2040)!.oneOffPaymentsGross, 300_000, accuracy: 0.01)
        XCTAssertEqual(sell.row(2039)!.need, keep.row(2039)!.need, accuracy: 0.001, "vor dem Verkauf keine Miete")
        XCTAssertEqual(sell.row(2040)!.need - keep.row(2040)!.need, (900 - 200) * 12, accuracy: 0.01)
        XCTAssertGreaterThan(sell.row(2040)!.endCapital, keep.row(2040)!.endCapital + 290_000)

        // Verkauf vor dem Arbeitsende, Preis als Euro-Betrag zum Verkaufszeitpunkt (4 Jahre Inflation)
        s.propertySaleYear = 2030
        s.propertyPriceIsNominal = true
        let early = Simulator.run(m, scenario: s)
        XCTAssertEqual(early.derived.propertyProceeds, 300_000 / pow(1.02, 4), accuracy: 0.001)
        XCTAssertEqual(early.row(2030)!.oneOffPayments, 300_000 / pow(1.02, 4), accuracy: 0.01)
        XCTAssertEqual(early.row(2030)!.need - keep.row(2030)!.need, 8_400, accuracy: 0.01)
        XCTAssertEqual(early.row(2040)!.oneOffPaymentsGross, keep.row(2040)!.oneOffPaymentsGross, accuracy: 0.01)
    }

    func testInheritanceAndExtraPremiums() throws {
        let overrides: [String: CellValue] = [
            "ErbeAktiv": .number(1), "ErbeJahr": .number(2050), "ErbeNettoReal": .number(50_000)
        ]
        let m = try Fixtures.inputs(overrides: overrides, extraFlows: Fixtures.extraFlows)
        var s = m.baseScenario
        XCTAssertEqual(s.inheritanceAmount, 50_000)
        XCTAssertEqual(s.inheritanceYear, 2050)
        let with = Simulator.run(m, scenario: s)
        s.inheritanceAmount = 0
        let without = Simulator.run(m, scenario: s)
        XCTAssertEqual(with.row(2050)!.oneOffPayments - without.row(2050)!.oneOffPayments, 50_000, accuracy: 0.01)
        XCTAssertEqual(with.row(2049)!.oneOffPayments, without.row(2049)!.oneOffPayments, accuracy: 0.01)
        XCTAssertEqual(with.row(2050)!.totalIncome - without.row(2050)!.totalIncome, 50_000, accuracy: 0.01)
        // Versicherungs-Mehrbeitrag: eigene Ausgabe, die in der Erwerbsphase die Einzahlung ins Depot mindert
        XCTAssertEqual(with.row(2027)!.extraPremiums, 600, accuracy: 0.01)
        XCTAssertEqual(with.row(2027)!.spending, 48_600, accuracy: 0.01)
        XCTAssertEqual(with.row(2027)!.deposit, 5_400, accuracy: 0.01)
        XCTAssertEqual(with.row(2030)!.extraPremiums, 0, accuracy: 0.01)

        // Abgeschaltetes Erbe wird nicht übernommen; der hinterlegte Betrag bleibt als Vorschlag erhalten
        let off = try Fixtures.inputs(overrides: ["ErbeAktiv": .number(0), "ErbeNettoReal": .number(50_000)])
        XCTAssertEqual(off.baseScenario.inheritanceAmount, 0)
        XCTAssertEqual(off.inheritancePlanned, 50_000, accuracy: 0.001)
        let nominal = try Fixtures.inputs(overrides: ["ErbeBasis": .string("Euro zum Auszahlungszeitpunkt")])
        XCTAssertEqual(nominal.inheritancePlanned, 50_000 / pow(1.02, 24), accuracy: 0.001)
    }

    func testScenarioRoundTripsThroughJSON() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.sellProperty = true
        s.propertyPrice = 123_456
        let decoded = try JSONDecoder().decode(Scenario.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
        // Eingaben aus früheren App-Versionen passen nicht mehr und werden verworfen (Start wieder mit dem Excel-Stand)
        let old = #"{"workStopYear":2030,"nominalReturn":0.05,"inflation":0.02,"monthlyNeed":3000,"annualNeedWorkPhase":30000,"etfMonthly":500,"initialCapital":200000,"personA67":false,"personB67":true}"#
        XCTAssertNil(try? JSONDecoder().decode(Scenario.self, from: Data(old.utf8)))
    }

    func testHigherReturnNeverHurts() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.nominalReturn = 0.04
        let low = Simulator.run(m, scenario: s)
        s.nominalReturn = 0.07
        let high = Simulator.run(m, scenario: s)
        XCTAssertGreaterThan(high.endCapital, low.endCapital)
        for (better, worse) in zip(high.rows, low.rows) {
            XCTAssertGreaterThanOrEqual(better.endCapital, worse.endCapital - 1e-6)
        }
    }

    func testStressTestReducesCapital() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        let base = Simulator.run(m, scenario: s)
        s.stress = StressTest(startYear: 2036, duration: 3, crashReturn: -0.2)
        let crash = Simulator.run(m, scenario: s)
        XCTAssertEqual(crash.row(2036)?.nominalReturn, -0.2)
        XCTAssertEqual(crash.row(2039)?.nominalReturn, 0.05)
        XCTAssertLessThan(crash.capitalAtHorizon, base.capitalAtHorizon)
    }

    func testRetirementFinderFindsEarliestFeasibleYear() throws {
        let m = try Fixtures.inputs()
        let candidates = RetirementFinder.candidates(m, scenario: m.baseScenario)
        XCTAssertEqual(candidates.count, 25)
        let earliest = try XCTUnwrap(RetirementFinder.earliestFeasibleYear(m, scenario: m.baseScenario))
        XCTAssertEqual(earliest, 2035)
        XCTAssertTrue(candidates.filter { $0.year < earliest }.allSatisfy { !$0.feasible })
    }

    func testPensionChoiceComparisonCoversAllCombinations() throws {
        let m = try Fixtures.inputs()
        let outcomes = PensionChoiceComparison.outcomes(m, scenario: m.baseScenario)
        XCTAssertEqual(outcomes.count, 4)
        XCTAssertEqual(Set(outcomes.map(\.id)).count, 4)
        let current = try XCTUnwrap(outcomes.first { !$0.personA67 && $0.personB67 })
        XCTAssertEqual(current.maxMonthlyNeed, SustainableSpending.maxMonthlyNeed(m, scenario: m.baseScenario), accuracy: 0.01)
        XCTAssertGreaterThan(current.monthlyNetPensionAtFullRetirement, 0)
    }

    func testMonteCarloIsReproducibleAndOrdered() throws {
        let m = try Fixtures.inputs()
        let first = MonteCarlo.run(m, scenario: m.baseScenario, volatility: 0.15, runs: 200, seed: 7)
        let second = MonteCarlo.run(m, scenario: m.baseScenario, volatility: 0.15, runs: 200, seed: 7)
        XCTAssertEqual(first.successRate, second.successRate)
        XCTAssertEqual(first.medianEndCapital, second.medianEndCapital)
        for band in first.bands {
            XCTAssertLessThanOrEqual(band.p10, band.p50)
            XCTAssertLessThanOrEqual(band.p50, band.p90)
        }
    }

    func testZeroVolatilityMonteCarloMatchesDeterministicRun() throws {
        let m = try Fixtures.inputs()
        let deterministic = Simulator.run(m, scenario: m.baseScenario)
        let mc = MonteCarlo.run(m, scenario: m.baseScenario, volatility: 0, runs: 3)
        XCTAssertEqual(mc.bands.count, deterministic.rows.count)
        for (band, row) in zip(mc.bands, deterministic.rows) {
            XCTAssertEqual(band.p50, row.endCapital, accuracy: 0.01, "\(row.year)")
        }
    }

    func testMonteCarloUsesHorizon() throws {
        let m = try Fixtures.inputs(overrides: ["ZielJahr": .number(2050)])
        var s = m.baseScenario
        s.monthlyNeed = 4_500
        let toHorizon = MonteCarlo.run(m, scenario: s, volatility: 0.15, runs: 200)
        XCTAssertEqual(toHorizon.horizonYear, 2050)
        s.horizonYear = 0
        let toEnd = MonteCarlo.run(m, scenario: s, volatility: 0.15, runs: 200)
        XCTAssertEqual(toEnd.horizonYear, m.endYear)
        XCTAssertGreaterThanOrEqual(toHorizon.successRate, toEnd.successRate)
    }

    func testMissingParametersAreReported() {
        var parameters = Fixtures.parameters()
        parameters.removeValue(forKey: "LumpGross")
        let plan = PlanData(personA: "Alex", personB: "Kim", parameters: parameters, inputs: [], updatesLog: [],
                            excelRealCapital: [:], importedAt: Date())
        XCTAssertThrowsError(try ModelInputs(plan: plan)) { error in
            guard case PlanDataError.missingParameters(let names) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(names, ["LumpGross"])
        }
    }

    func testCoverageChartMatchesSimulation() throws {
        let m = try Fixtures.inputs(extraFlows: Fixtures.extraFlows)
        var s = m.baseScenario
        s.workStopYear = 2036 // das Depot reicht bis zum Modellende
        let result = Simulator.run(m, scenario: s)
        XCTAssertEqual(result.totalShortfall, 0)
        let chart = ChartFactory.coverage(result, personA: "Alex", personB: "Kim")
        XCTAssertEqual(chart.categories.count, result.rows.count)
        XCTAssertEqual(chart.series.filter { $0.kind == .bar }.count, 6)
        XCTAssertFalse(chart.hasSecondaryAxis, "eine Achse: der Depotstand hat sein eigenes Diagramm")
        XCTAssertFalse(chart.note.isEmpty)
        // Die gestapelten Quellen ergeben genau die Ausgaben des Jahres – nie mehr, nie negativ
        let bars = chart.series.filter { $0.kind == .bar }
        let line = try XCTUnwrap(chart.series.first { $0.kind == .line })
        for (index, row) in result.rows.enumerated() {
            let values = bars.compactMap { $0.value(at: index) }
            XCTAssertTrue(values.allSatisfy { $0 >= 0 }, "keine negativen Balken im Jahr \(row.year)")
            XCTAssertEqual(values.reduce(0, +), row.spending, accuracy: 0.01, "Jahr \(row.year)")
            XCTAssertEqual(line.value(at: index) ?? 0, row.spending, accuracy: 0.01)
        }
    }

    func testCoverageChartShowsUncoveredSpendingWhenDepotIsEmpty() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.monthlyNeed = 30_000
        let result = Simulator.run(m, scenario: s)
        XCTAssertGreaterThan(result.totalShortfall, 0)
        let chart = ChartFactory.coverage(result, personA: "Alex", personB: "Kim")
        let uncovered = try XCTUnwrap(chart.series.first { $0.id == "shortfall" })
        XCTAssertGreaterThan(uncovered.values.compactMap { $0 }.reduce(0, +), 0)
        for (index, row) in result.rows.enumerated() {
            let stacked = chart.series.filter { $0.kind == .bar }.compactMap { $0.value(at: index) }.reduce(0, +)
            XCTAssertEqual(stacked, row.spending, accuracy: 0.01)
        }
    }

    func testCapitalChartHasMilestones() throws {
        let m = try Fixtures.inputs(overrides: ["ErbeAktiv": .number(1), "ErbeJahr": .number(2050),
                                                "ErbeNettoReal": .number(50_000),
                                                "ImmobilienVerkaufJN": .number(1)])
        let result = Simulator.run(m, scenario: m.baseScenario)
        let chart = ChartFactory.capital(result)
        XCTAssertEqual(chart.series.count, 1, "nur das Depot in heutiger Kaufkraft")
        XCTAssertEqual(Array(chart.markers.map(\.label).prefix(3)), ["Arbeitsende", "Immobilienverkauf", "Erbe"])
        XCTAssertEqual(chart.markers.map(\.category), ["2035", "2040", "2050", "2065"])
        XCTAssertEqual(chart.markers.first?.value ?? 0, result.capitalAtWorkStop, accuracy: 0.01)
        XCTAssertEqual(chart.markers.last?.label, "Ziel: Alter 90")
        XCTAssertTrue(chart.markers.allSatisfy { chart.categories.contains($0.category) })
    }

    func testHorizonLimitsFeasibility() throws {
        let m = try Fixtures.inputs(overrides: ["ZielJahr": .number(2060)])
        XCTAssertEqual(m.horizonYear, 2060)
        XCTAssertEqual(m.baseScenario.horizonYear, 2060)

        var s = m.baseScenario
        s.monthlyNeed = 9_000
        s.horizonYear = 0 // bis zum Modellende
        let full = Simulator.run(m, scenario: s)
        XCTAssertEqual(full.horizonYear, m.endYear)
        let depletion = try XCTUnwrap(full.depletionYear)
        XCTAssertFalse(full.isFeasible)
        XCTAssertGreaterThan(depletion, m.startYear)

        s.horizonYear = depletion - 1
        let short = Simulator.run(m, scenario: s)
        XCTAssertEqual(short.horizonYear, depletion - 1)
        XCTAssertTrue(short.isFeasible, "bis zum Jahr vor dem Aufbrauchen reicht das Geld")
        XCTAssertNil(short.depletionYear)
        XCTAssertGreaterThanOrEqual(short.capitalAtHorizon, 0)

        // Ohne Angabe in der Datei gilt das Modellende
        var parameters = Fixtures.parameters()
        parameters.removeValue(forKey: "ZielJahr")
        let plan = PlanData(personA: "Alex", personB: "Kim", parameters: parameters, inputs: [], updatesLog: [],
                            excelRealCapital: [:], importedAt: Date())
        XCTAssertEqual(try ModelInputs(plan: plan).horizonYear, 2070)
    }

    func testSustainableSpendingIsTheFeasibilityLimit() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        let limit = SustainableSpending.maxMonthlyNeed(m, scenario: s)
        XCTAssertEqual(limit, 3_119.81, accuracy: 0.01)
        s.monthlyNeed = limit - 1
        XCTAssertTrue(Simulator.run(m, scenario: s).isFeasible)
        s.monthlyNeed = limit + 1
        XCTAssertFalse(Simulator.run(m, scenario: s).isFeasible)

        // Ein Erbe erhöht den möglichen Bedarf
        s.inheritanceAmount = 100_000
        s.inheritanceYear = 2030
        XCTAssertGreaterThan(SustainableSpending.maxMonthlyNeed(m, scenario: s), limit)
    }

    func testPurchasingPowerAdjustment() throws {
        let plain = try Fixtures.inputs(overrides: ["KKFlag": .number(0)])
        let adjusted = try Fixtures.inputs()
        XCTAssertFalse(plain.purchasingPowerAdjusted)
        XCTAssertTrue(adjusted.purchasingPowerAdjusted)

        // Betriebsrente B: nominaler Vertragswert zum Rentenbeginn (2043) → heutige Kaufkraft
        let base = adjusted.baseScenario
        let d = DerivedValues(inputs: adjusted, scenario: base)
        let nominal = DerivedValues(inputs: plain, scenario: plain.baseScenario).bavB
        XCTAssertEqual(d.bavB, nominal / pow(1.02, 17), accuracy: 1e-9)

        // Bereits in der Tabelle abgezinste Werte bleiben bei gleicher Inflation unverändert …
        XCTAssertEqual(d.riesterAEffective, DerivedValues(inputs: plain, scenario: plain.baseScenario).riesterAEffective,
                       accuracy: 1e-9)
        // … und werden bei anderer Inflation umgerechnet (Riester-Beginn 2041 = 15 Jahre)
        var higher = base
        higher.inflation = 0.03
        let d3 = DerivedValues(inputs: adjusted, scenario: higher)
        XCTAssertEqual(d3.riesterAEffective / d.riesterAEffective, pow(1.02 / 1.03, 15), accuracy: 1e-9)
        var plainHigher = plain.baseScenario
        plainHigher.inflation = 0.03
        XCTAssertEqual(DerivedValues(inputs: plain, scenario: plainHigher).riesterAEffective,
                       DerivedValues(inputs: plain, scenario: plain.baseScenario).riesterAEffective, accuracy: 1e-9)
    }

    func testValidationDetectsMatchAndDeviation() throws {
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
        var capital = Dictionary(uniqueKeysWithValues: result.rows.map { ($0.year, $0.endCapital) })
        let report = ValidationReport.compare(plan: Fixtures.plan(excelCapital: capital), inputs: m)
        XCTAssertTrue(report.matches)
        XCTAssertEqual(report.comparedYears, result.rows.count)

        capital[2030, default: 0] += 100
        let off = ValidationReport.compare(plan: Fixtures.plan(excelCapital: capital), inputs: m)
        XCTAssertFalse(off.matches)
        XCTAssertEqual(off.worstYear, 2030)
        XCTAssertEqual(off.maxAbsoluteDeviation, 100, accuracy: 0.001)
    }
}

final class XLSXTests: XCTestCase {
    func testCellAddressParsing() {
        XCTAssertEqual(CellAddress("C6")?.column, 3)
        XCTAssertEqual(CellAddress("AA10")?.column, 27)
        XCTAssertEqual(CellAddress(column: 28, row: 4).string, "AB4")
        XCTAssertNil(CellAddress("6C"))
    }

    func testCellReferenceParsing() {
        XCTAssertEqual(CellReference(formula: "Berechnung!$C$6"), CellReference(sheet: "Berechnung", address: "C6"))
        XCTAssertEqual(CellReference(formula: "'Updates-Log'!$B$5"), CellReference(sheet: "Updates-Log", address: "B5"))
        XCTAssertEqual(CellReference(formula: "'It''s'!A1"), CellReference(sheet: "It's", address: "A1"))
        XCTAssertNil(CellReference(formula: "Berechnung!$C$2:$C$5"))
    }

    func testPersonDetection() throws {
        let (a, b) = try PlanImporter.detectPersons(in: ["AlexAZKPoints_63", "AlexStatutory_63", "KimStatutory_63"])
        XCTAssertEqual(a, "Alex")
        XCTAssertEqual(b, "Kim")
    }

    func testImportsSyntheticWorkbook() throws {
        let data = try Fixtures.xlsx(parameters: Fixtures.parameters())
        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.sheetNames, ["Berechnung", "Updates-Log", "Simulation"])
        XCTAssertNil(workbook.definedNames["LocalOnly"])
        XCTAssertNil(workbook.definedNames["Range"])
        XCTAssertEqual(workbook.definedRanges["Range"]?.sheet, "Berechnung")
        XCTAssertEqual(try workbook.values(inRange: "Range")?.count, 4)
        XCTAssertNil(try workbook.values(inRange: "GibtEsNicht"))
        XCTAssertTrue(try PlanImporter.readYearSeries(workbook, years: "Range", values: "GibtEsNicht").isEmpty)

        let plan = try PlanImporter.load(workbook: workbook)
        XCTAssertEqual(plan.personA, "Alex")
        XCTAssertEqual(plan.personB, "Kim")
        XCTAssertEqual(plan.number("InitialCapital"), 200_000)
        XCTAssertEqual(plan.text("{B}PensionChoice"), "67 (ohne Abschlag)")
        // Depot je Jahresende: Spalte über die Kopfzeile gefunden (nicht die nominale Spalte daneben),
        // leere Zeilen nach dem Endjahr zählen nicht
        XCTAssertEqual(plan.excelRealCapital, [2026: 1000, 2027: 2000, 2028: 3000])

        XCTAssertEqual(plan.updatesLog.count, 2)
        XCTAssertEqual(plan.updatesLog.filter(\.isActive).map(\.value), [200_000])

        let inputs = try ModelInputs(plan: plan)
        XCTAssertEqual(inputs.workStopYear, 2035)
        XCTAssertEqual(inputs.startFraction, 0.5)
        XCTAssertTrue(inputs.personB.choose67)
        XCTAssertFalse(inputs.personA.choose67)
        XCTAssertTrue(inputs.azkLumpFifthRule)
        XCTAssertFalse(inputs.property.priceIsNominal)
    }

    func testAxisLabelsPreferRoundYears() {
        let years = ChartModel(id: "y", title: "", categories: (2026...2080).map { String($0) }, series: [])
        XCTAssertEqual(years.axisLabels(desired: 6), ["2030", "2040", "2050", "2060", "2070", "2080"])
        XCTAssertEqual(years.axisLabels(desired: 10).first, "2030")
        XCTAssertEqual(years.axisLabels(desired: 10).count, 11)

        let names = ChartModel(id: "n", title: "", categories: ["A", "B", "C"], series: [])
        XCTAssertEqual(names.axisLabels(desired: 6), ["A", "B", "C"])
        let many = ChartModel(id: "m", title: "", categories: (1...20).map { "K\($0)" }, series: [])
        XCTAssertEqual(many.axisLabels(desired: 6), ["K1", "K5", "K9", "K13", "K17"])
    }

    func testShareChartsAreDetected() {
        func chart(_ values: [Double?]) -> ChartModel {
            ChartModel(id: "s", title: "", categories: values.indices.map { String($0) },
                       series: [ChartSeries(id: "a", name: "Anteil", colorHex: "D15447", values: values)])
        }
        XCTAssertTrue(chart([0, 0.12, nil, 0.46]).showsShares, "Anteile zwischen 0 und 1 → Prozent")
        XCTAssertFalse(chart([0, 1, 1]).showsShares, "nur 0 und 1 sind keine Anteile")
        XCTAssertFalse(chart([0.5, 7600]).showsShares)
        XCTAssertFalse(chart([-0.2, 0.4]).showsShares)
        XCTAssertFalse(chart([nil]).showsShares)
    }

    func testCellRangeAndPathResolution() {
        let range = CellRange(formula: "'Dashboard-Daten'!$D$4:$D$6")
        XCTAssertEqual(range?.sheet, "Dashboard-Daten")
        XCTAssertEqual(range?.addresses.map(\.string), ["D4", "D5", "D6"])
        XCTAssertEqual(XLSXWorkbook.resolve(target: "../charts/chart1.xml", relativeTo: "xl/drawings"), "xl/charts/chart1.xml")
        XCTAssertEqual(XLSXWorkbook.resolve(target: "/xl/media/a.png", relativeTo: "xl/drawings"), "xl/media/a.png")
    }

    func testRejectsNonXLSX() {
        XCTAssertThrowsError(try XLSXWorkbook(data: Data("kein zip".utf8)))
    }
}
