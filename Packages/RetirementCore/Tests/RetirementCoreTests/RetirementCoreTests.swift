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
}

final class SimulatorTests: XCTestCase {
    func testFirstYearMatchesHandCalculation() throws {
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
        let first = try XCTUnwrap(result.rows.first)
        // Erwerbsphase: Netto 4.500 €/Monat = 54.000 €; Bedarf 30.000 €; Sparrate 6.000 € → Überschuss 18.000 €
        XCTAssertEqual(first.totalIncome, 54_000, accuracy: 0.001)
        XCTAssertEqual(first.extraContribution, 18_000, accuracy: 0.001)
        XCTAssertEqual(first.withdrawal, 0)
        let real = 1.05 / 1.02 - 1
        XCTAssertEqual(first.endCapital, (200_000 + 6_000 + 18_000) * (1 + real), accuracy: 0.001)
        XCTAssertEqual(result.rows.count, 2070 - 2026 + 1)
    }

    func testCostBasisIsDeflatedInRealTerms() throws {
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
        let first = result.rows[0]
        let second = result.rows[1]
        let expectedFirstEndBasis = 200_000 * 0.8 + first.etfContribution + first.extraContribution
        XCTAssertEqual(second.costBasis, expectedFirstEndBasis / 1.02, accuracy: 0.001)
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
    }

    func testAZKReleaseOnlyFromMinimumAge() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.workStopYear = 2030 // Alter 55 → Störfall: Einmalzahlung im letzten Gehaltsjahr
        let early = Simulator.run(m, scenario: s)
        XCTAssertFalse(early.derived.azkReleaseAllowed)
        XCTAssertGreaterThan(early.row(2029)?.azk ?? 0, 0)
        XCTAssertEqual(early.row(2030)?.azk ?? -1, 0)

        s.workStopYear = 2034 // Alter 59 → monatliche Freistellung über 3 Jahre
        let late = Simulator.run(m, scenario: s)
        XCTAssertTrue(late.derived.azkReleaseAllowed)
        XCTAssertEqual(late.rows.filter { $0.azk > 0 }.map(\.year), [2034, 2035, 2036])
    }

    /// Regression: Läuft das Depot leer, darf der Einstand nicht negativ werden – sonst entstehen ein
    /// Gewinnanteil über 100 %, negative Steuern und ein „Phantom-Anstieg“ des Depots.
    func testDepletedDepotStaysPlausible() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.workStopYear = 2027
        s.monthlyNeed = 6_000
        s.initialCapital = 150_000
        let result = Simulator.run(m, scenario: s)
        XCTAssertFalse(result.isFeasible)
        XCTAssertGreaterThan(result.totalShortfall, 0)
        for row in result.rows {
            XCTAssertGreaterThanOrEqual(row.costBasis, 0, "Einstand \(row.year)")
            XCTAssertLessThanOrEqual(row.gainRatio, 1, "Gewinnanteil \(row.year)")
            XCTAssertGreaterThanOrEqual(row.taxPaid, 0, "Steuer \(row.year)")
            XCTAssertLessThanOrEqual(row.grossWithdrawal, row.beginCapital + row.etfContribution + row.extraContribution + 0.01)
            // Ohne Überschuss und ohne Rendite auf leerem Depot kann das Kapital nicht wachsen
            if row.beginCapital == 0 && row.extraContribution == 0 && row.etfContribution == 0 {
                XCTAssertEqual(row.endCapital, 0, "Depot \(row.year)")
            }
        }
    }

    func testBAVCapitalPayoutsAndCompanyPension() throws {
        let m = try Fixtures.inputs(overrides: [
            "BAVUAVRaten": .number(1), "BAVMAVRaten": .number(1), "BAVKapNetFactor": .number(0.6),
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
        // Kapital einmalig: (10.000 + 5.000) × 0,6 im ersten Auszahlungsjahr
        XCTAssertEqual(d.bavPayouts[2040] ?? 0, 9_000, accuracy: 0.01)
        let uavCapital: Double = 2_000 + 100 * 10
        let mavCapital: Double = 1_000 + 50 * 10
        XCTAssertEqual(d.bavPayouts[2045] ?? 0, (uavCapital + mavCapital) * 0.6, accuracy: 0.01)
        XCTAssertNil(d.bavPayouts[2041])
        XCTAssertEqual(d.fioneerMonthly, 10 + 1 * 10, accuracy: 1e-9)
        XCTAssertEqual(result.row(2040)!.lumpSums, 9_000, accuracy: 0.01)
    }

    func testRiesterPartialCapital() throws {
        let m = try Fixtures.inputs(overrides: [
            "AlexRiesterRentenAnteil": .number(0.5), "AlexRiesterKapitalAnteil": .number(0.5),
            "AlexRiesterRentenfaktor": .number(40), "AlexRiesterLumpNetFactor": .number(0.8)
        ])
        let d = DerivedValues(inputs: m, scenario: m.baseScenario)
        let full = 100 - 40 * max(0, 1 - 9.0 / 15)
        XCTAssertEqual(d.riesterAEffective, full * 0.5, accuracy: 1e-9)
        XCTAssertEqual(d.riesterLumpNet, full / 40 * 10_000 * 0.5 * 0.8, accuracy: 1e-6)
    }

    func testPropertySaleAddsProceedsAndRent() throws {
        let m = try Fixtures.inputs(overrides: [
            "ImmobilienVerkaufJN": .number(0), "ImmobilienWert": .number(100_000),
            "ImmobilienMieteJaehrlich": .number(6_000)
        ])
        var s = m.baseScenario
        XCTAssertFalse(s.sellProperty)
        let keep = Simulator.run(m, scenario: s)
        s.sellProperty = true
        let sell = Simulator.run(m, scenario: s)
        XCTAssertEqual(sell.row(2035)!.lumpSums - keep.row(2035)!.lumpSums, 100_000, accuracy: 0.01)
        XCTAssertEqual(sell.row(2040)!.need - keep.row(2040)!.need, 6_000, accuracy: 0.01)
        XCTAssertEqual(sell.row(2030)!.need, keep.row(2030)!.need, "vor dem Arbeitsende keine Miete")
    }

    func testOldSavedScenariosStillDecode() throws {
        let json = #"{"workStopYear":2030,"nominalReturn":0.05,"inflation":0.02,"monthlyNeed":3000,"annualNeedWorkPhase":30000,"etfMonthly":500,"initialCapital":200000,"personA67":false,"personB67":true}"#
        let scenario = try JSONDecoder().decode(Scenario.self, from: Data(json.utf8))
        XCTAssertFalse(scenario.sellProperty)
        XCTAssertNil(scenario.stress)
        XCTAssertTrue(scenario.personB67)
    }

    func testHigherReturnNeverHurts() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        s.nominalReturn = 0.03
        let low = Simulator.run(m, scenario: s)
        s.nominalReturn = 0.07
        let high = Simulator.run(m, scenario: s)
        XCTAssertGreaterThan(high.endCapital, low.endCapital)
    }

    func testStressTestReducesCapital() throws {
        let m = try Fixtures.inputs()
        var s = m.baseScenario
        let base = Simulator.run(m, scenario: s)
        s.stress = StressTest(startYear: 2035, duration: 3, crashReturn: -0.2)
        let crash = Simulator.run(m, scenario: s)
        XCTAssertEqual(crash.row(2035)?.nominalReturn, -0.2)
        XCTAssertEqual(crash.row(2038)?.nominalReturn, 0.05)
        XCTAssertLessThan(crash.endCapital, base.endCapital)
    }

    func testRetirementFinderFindsEarliestFeasibleYear() throws {
        let m = try Fixtures.inputs()
        let candidates = RetirementFinder.candidates(m, scenario: m.baseScenario)
        XCTAssertEqual(candidates.count, 25)
        if let earliest = RetirementFinder.earliestFeasibleYear(m, scenario: m.baseScenario) {
            XCTAssertTrue(candidates.filter { $0.year < earliest }.allSatisfy { !$0.feasible })
        }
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
        XCTAssertEqual(mc.medianEndCapital, deterministic.endCapital, accuracy: 0.01)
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
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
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
                                                "ErbeNettoReal": .number(50_000)])
        let result = Simulator.run(m, scenario: m.baseScenario)
        let chart = ChartFactory.capital(result)
        XCTAssertEqual(chart.series.count, 1, "nur das Depot in heutiger Kaufkraft")
        XCTAssertEqual(Array(chart.markers.map(\.label).prefix(2)), ["Arbeitsende", "Erbe"])
        XCTAssertEqual(chart.markers.first?.category, String(result.scenario.workStopYear))
        XCTAssertEqual(chart.markers.first?.value ?? 0, result.capitalAtWorkStop, accuracy: 0.01)
        XCTAssertTrue(chart.markers.last?.label.hasPrefix("Ziel: Alter") ?? false)
        XCTAssertTrue(chart.markers.allSatisfy { chart.categories.contains($0.category) })
    }

    func testInheritanceAndExtraFlowsEnterLumpSums() throws {
        let overrides: [String: CellValue] = [
            "ErbeAktiv": .number(1), "ErbeJahr": .number(2050), "ErbeNettoReal": .number(50_000)
        ]
        let plan = PlanData(personA: Fixtures.personA, personB: Fixtures.personB,
                            parameters: Fixtures.parameters(overrides: overrides), inputs: [], updatesLog: [],
                            excelRealCapital: [:], extraFlows: [2030: -1_000],
                            importedAt: Date(timeIntervalSince1970: 0))
        let m = try ModelInputs(plan: plan)
        var s = m.baseScenario
        XCTAssertEqual(s.inheritanceAmount, 50_000)
        XCTAssertEqual(s.inheritanceYear, 2050)
        let with = Simulator.run(m, scenario: s)
        s.inheritanceAmount = 0
        let without = Simulator.run(m, scenario: s)
        XCTAssertEqual(with.row(2050)!.lumpSums - without.row(2050)!.lumpSums, 50_000, accuracy: 0.01)
        XCTAssertEqual(with.row(2049)!.lumpSums, without.row(2049)!.lumpSums, accuracy: 0.01)
        XCTAssertEqual(with.row(2030)!.lumpSums, -1_000, accuracy: 0.01, "Mehrbeitrag als Abzug")
        // Für die Anzeige getrennt: Einmalzahlungen nie negativ, Mehrbeitrag als Ausgabe
        XCTAssertEqual(with.row(2030)!.oneOffPayments, 0, accuracy: 0.01)
        XCTAssertEqual(with.row(2030)!.extraPremiums, 1_000, accuracy: 0.01)
        XCTAssertEqual(with.row(2030)!.spending, with.row(2030)!.need + 1_000, accuracy: 0.01)
        XCTAssertEqual(with.row(2030)!.grossIncome, without.row(2030)!.grossIncome, accuracy: 0.01)
        XCTAssertEqual(with.row(2050)!.oneOffPayments - without.row(2050)!.oneOffPayments, 50_000, accuracy: 0.01)
        XCTAssertEqual(with.row(2050)!.extraPremiums, 0, accuracy: 0.01)
        XCTAssertEqual(with.row(2050)!.totalIncome - without.row(2050)!.totalIncome, 50_000, accuracy: 0.01)

        // Abgeschaltetes Erbe wird nicht übernommen
        let off = try Fixtures.inputs(overrides: ["ErbeAktiv": .number(0), "ErbeNettoReal": .number(50_000)])
        XCTAssertEqual(off.baseScenario.inheritanceAmount, 0)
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
        XCTAssertEqual(try Fixtures.inputs().horizonYear, 2070)
    }

    func testSustainableSpendingIsTheFeasibilityLimit() throws {
        let m = try Fixtures.inputs(overrides: ["ZielJahr": .number(2065)])
        var s = m.baseScenario
        let limit = SustainableSpending.maxMonthlyNeed(m, scenario: s)
        XCTAssertGreaterThan(limit, 0)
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
        let plain = try Fixtures.inputs()
        let adjusted = try Fixtures.inputs(overrides: ["KKFlag": .number(1)])
        XCTAssertFalse(plain.purchasingPowerAdjusted)
        XCTAssertTrue(adjusted.purchasingPowerAdjusted)

        // Betriebsrente B: nominaler Vertragswert zum Rentenbeginn (2043) → heutige Kaufkraft
        let base = adjusted.baseScenario
        let d = DerivedValues(inputs: adjusted, scenario: base)
        let nominal = DerivedValues(inputs: plain, scenario: plain.baseScenario).bavB
        XCTAssertEqual(d.bavB, nominal / pow(1.02, 17), accuracy: 1e-9)

        // Bereits in Excel abgezinste Werte bleiben bei gleicher Inflation unverändert …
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

    func testCapitalPayoutIsDiscountedFromModelStart() throws {
        let m = try Fixtures.inputs(overrides: [
            "KKFlag": .number(1), "BAVUAVRaten": .number(1), "BAVMAVRaten": .number(1),
            "BAVKapNetFactor": .number(0.6), "SAPBAVStart": .number(2040), "SAPBAVFaktor": .number(1),
            "AlexSAPUAVKapital": .number(10_000), "AlexSAPMAVKapital": .number(5_000)
        ])
        let d = DerivedValues(inputs: m, scenario: m.baseScenario)
        XCTAssertEqual(d.bavPayouts[2040] ?? 0, 9_000 / pow(1.02, 14), accuracy: 0.01)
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

    func testValidationDetectsMatch() throws {
        let m = try Fixtures.inputs()
        let result = Simulator.run(m, scenario: m.baseScenario)
        let capital = Dictionary(uniqueKeysWithValues: result.rows.map { ($0.year, $0.endCapital) })
        let report = ValidationReport.compare(plan: Fixtures.plan(excelCapital: capital), inputs: m)
        XCTAssertTrue(report.matches)
        XCTAssertEqual(report.comparedYears, result.rows.count)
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
        XCTAssertEqual(CellReference(formula: "Assumptions!$C$6"), CellReference(sheet: "Assumptions", address: "C6"))
        XCTAssertEqual(CellReference(formula: "'Updates-Log'!$B$5"), CellReference(sheet: "Updates-Log", address: "B5"))
        XCTAssertEqual(CellReference(formula: "'It''s'!A1"), CellReference(sheet: "It's", address: "A1"))
        XCTAssertNil(CellReference(formula: "Assumptions!$C$2:$C$5"))
    }

    func testPersonDetection() throws {
        let (a, b) = try PlanImporter.detectPersons(in: ["AlexAZKPoints_63", "AlexStatutory_63", "KimStatutory_63"])
        XCTAssertEqual(a, "Alex")
        XCTAssertEqual(b, "Kim")
    }

    func testImportsSyntheticWorkbook() throws {
        let data = try Fixtures.xlsx(parameters: Fixtures.parameters())
        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.sheetNames, ["Assumptions", "Updates-Log", "Simulation (real)"])
        XCTAssertNil(workbook.definedNames["LocalOnly"])
        XCTAssertNil(workbook.definedNames["Range"])
        XCTAssertEqual(workbook.definedRanges["Range"]?.sheet, "Assumptions")
        XCTAssertEqual(try workbook.values(inRange: "Range")?.count, 4)
        XCTAssertNil(try workbook.values(inRange: "GibtEsNicht"))
        XCTAssertTrue(try PlanImporter.readYearSeries(workbook, years: "Range", values: "GibtEsNicht").isEmpty)

        let plan = try PlanImporter.load(workbook: workbook)
        XCTAssertEqual(plan.personA, "Alex")
        XCTAssertEqual(plan.personB, "Kim")
        XCTAssertEqual(plan.number("InitialCapital"), 200_000)
        XCTAssertEqual(plan.text("{B}PensionChoice"), "67 (ohne Abschlag)")
        XCTAssertEqual(plan.excelRealCapital[2027], 2000)

        XCTAssertEqual(plan.updatesLog.count, 2)
        XCTAssertEqual(plan.updatesLog.filter(\.isActive).map(\.value), [200_000])

        let inputs = try ModelInputs(plan: plan)
        XCTAssertEqual(inputs.workStopYear, 2035)
        XCTAssertTrue(inputs.personB.choose67)
        XCTAssertFalse(inputs.personA.choose67)
    }

    func testReadsChartsFromWorkbook() throws {
        let plan = try PlanImporter.load(data: Fixtures.xlsx(parameters: Fixtures.parameters()))
        XCTAssertEqual(plan.charts.map(\.title), ["Depot je Szenario", "Wie wird der Bedarf gedeckt?"])

        let combo = plan.charts[1]
        XCTAssertEqual(combo.sheet, "Simulation (real)")
        XCTAssertEqual(combo.xAxisTitle, "Jahr")
        XCTAssertEqual(combo.yAxisTitle, "€ pro Jahr")
        XCTAssertTrue(combo.stackedBars)
        // Kategorien ohne Werte am Ende (Zeilen 5–6) werden entfernt
        XCTAssertEqual(combo.categories, ["2026", "2027", "2028"])
        XCTAssertEqual(combo.series.count, 2)

        let bar = combo.series[0]
        XCTAssertEqual(bar.name, "Depot real")
        XCTAssertEqual(bar.kind, .bar)
        XCTAssertEqual(bar.colorHex, "7F8EA5")
        XCTAssertFalse(bar.secondaryAxis)
        XCTAssertEqual(bar.values, [1000, 2000, 3000])

        let line = combo.series[1]
        XCTAssertEqual(line.name, "Depot")
        XCTAssertEqual(line.kind, .line)
        XCTAssertEqual(line.dash, .dashed)
        XCTAssertEqual(line.lineWidth, 2.25, accuracy: 0.001)
        XCTAssertTrue(line.secondaryAxis)

        // Reihe ohne Linie, nur mit Punkten = Meilensteine; Beschriftung aus der Spalte rechts daneben,
        // Fehlerwerte (#N/A) zählen als „kein Punkt“
        XCTAssertEqual(combo.markers, [ChartMarker(category: "2027", label: "Arbeitsende", value: 2000)])
        // Erläuterung aus dem benannten Bereich; beim Titelvergleich zählen Schreibweise und Leerraum nicht
        XCTAssertEqual(combo.note, "Jede Säule = Ausgaben eines Jahres.")
        XCTAssertFalse(combo.horizontalBars)

        let categories = plan.charts[0]
        XCTAssertFalse(categories.stackedBars)
        XCTAssertEqual(categories.categories, ["Szenario A", "", "", "", "", "Szenario B"])
        XCTAssertEqual(categories.series[0].values.compactMap { $0 }, [5, 7])
        XCTAssertNotEqual(categories.series[0].name, categories.series[1].name, "doppelte Namen werden eindeutig gemacht")
        // Liegende Balken: Titel der Wert-Achse unten; Reihen ohne Namen bleiben aus der Legende
        XCTAssertTrue(categories.horizontalBars)
        XCTAssertEqual(categories.yAxisTitle, "Δ €/Monat")
        XCTAssertEqual(categories.note, "")
        XCTAssertEqual(categories.series.map(\.hasName), [true, true, false])
        XCTAssertEqual(categories.legendSeries.count, 2)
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

        XCTAssertEqual(ChartModel.titleKey("  Wie  wird\tder Bedarf GEDECKT? "), "wie wird der bedarf gedeckt?")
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
